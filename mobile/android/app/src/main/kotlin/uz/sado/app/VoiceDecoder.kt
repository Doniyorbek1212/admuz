package uz.sado.app

import android.media.MediaCodec
import android.media.MediaFormat
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Turns an OGG/Opus voice note into 16 kHz mono PCM16 (little endian) for on-device speech recognition.
 * Pages are split here because MediaExtractor reads Ogg only from Android 10; the platform Opus decoder does the rest.
 * The file comes from other users: every length is bounds-checked and the output is capped.
 */
object VoiceDecoder {
    private const val MAX_FILE_BYTES = 16 * 1024 * 1024
    private const val MAX_PACKET_BYTES = 64 * 1024
    private const val OUT_RATE = 16000
    private const val MAX_OUT_SAMPLES = OUT_RATE * 60 * 15
    private const val TIMEOUT_US = 10_000L
    private const val MAX_IDLE_POLLS = 300

    fun decode(path: String): ByteArray {
        val file = File(path)
        require(file.length() in 1..MAX_FILE_BYTES) { "unexpected voice file size" }
        val packets = oggPackets(file.readBytes())
        val head = packets.firstOrNull()
        require(packets.size >= 2 && head != null && head.size >= 19 && String(head, 0, 8, Charsets.US_ASCII) == "OpusHead") { "not an Opus stream" }
        val channels = head[9].toInt() and 0xff
        require(channels in 1..2) { "unsupported channel count" }
        val preSkip = (head[10].toInt() and 0xff) or ((head[11].toInt() and 0xff) shl 8)
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, 48000, channels).apply {
            setByteBuffer("csd-0", ByteBuffer.wrap(head))
            setByteBuffer("csd-1", longLe(preSkip * 1_000_000_000L / 48000))
            setByteBuffer("csd-2", longLe(80_000_000L))
        }
        val out = Downsampler()
        val codec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
        try {
            codec.configure(format, null, null, 0)
            codec.start()
            val info = MediaCodec.BufferInfo()
            var next = 2 // packet 1 is OpusTags
            var pts = 0L
            var inputDone = false
            var rate = 48000
            var outChannels = channels
            var idle = 0
            while (!out.full && idle < MAX_IDLE_POLLS) {
                if (!inputDone) {
                    val index = codec.dequeueInputBuffer(TIMEOUT_US)
                    if (index >= 0) {
                        val buffer = codec.getInputBuffer(index) ?: error("no input buffer")
                        val packet = packets.getOrNull(next++)
                        if (packet != null && packet.size <= buffer.capacity()) {
                            buffer.clear()
                            buffer.put(packet)
                            codec.queueInputBuffer(index, 0, packet.size, pts, 0)
                            pts += 20_000 // only has to grow; the decoder takes durations from the packets
                        } else {
                            codec.queueInputBuffer(index, 0, 0, pts, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        }
                    }
                }
                val outIndex = codec.dequeueOutputBuffer(info, TIMEOUT_US)
                if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    rate = codec.outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    outChannels = codec.outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                } else if (outIndex >= 0) {
                    idle = 0
                    val buffer = codec.getOutputBuffer(outIndex) ?: error("no output buffer")
                    buffer.position(info.offset)
                    buffer.limit(info.offset + info.size)
                    out.add(buffer.order(ByteOrder.nativeOrder()).asShortBuffer(), outChannels, rate)
                    codec.releaseOutputBuffer(outIndex, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                } else if (inputDone) {
                    idle++
                }
            }
        } finally {
            try {
                codec.stop()
            } catch (_: IllegalStateException) {
            }
            codec.release()
        }
        return out.bytes()
    }

    /** Packets of the first logical stream; continued packets are joined across pages. */
    private fun oggPackets(data: ByteArray): List<ByteArray> {
        val packets = ArrayList<ByteArray>()
        val current = ByteArrayOutputStream()
        var serial: Int? = null
        var offset = 0
        while (offset + 27 <= data.size) {
            require(data[offset] == 'O'.code.toByte() && data[offset + 1] == 'g'.code.toByte() &&
                data[offset + 2] == 'g'.code.toByte() && data[offset + 3] == 'S'.code.toByte()) { "bad Ogg page" }
            val pageSerial = ByteBuffer.wrap(data, offset + 14, 4).order(ByteOrder.LITTLE_ENDIAN).int
            if (serial == null) serial = pageSerial
            val segments = data[offset + 26].toInt() and 0xff
            var body = offset + 27 + segments
            require(body <= data.size) { "truncated Ogg page" }
            for (i in 0 until segments) {
                val length = data[offset + 27 + i].toInt() and 0xff
                require(body + length <= data.size) { "truncated Ogg segment" }
                if (pageSerial == serial) {
                    current.write(data, body, length)
                    require(current.size() <= MAX_PACKET_BYTES) { "Opus packet too large" }
                    if (length < 255) {
                        packets.add(current.toByteArray())
                        current.reset()
                    }
                }
                body += length
            }
            offset = body
        }
        return packets
    }

    private fun longLe(value: Long): ByteBuffer =
        ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(value).apply { flip() }

    /** Mixes to mono and averages each run of input samples into one 16 kHz sample (integer steps, no drift). */
    private class Downsampler {
        private val out = ByteArrayOutputStream()
        private var samples = 0
        private var sum = 0L
        private var count = 0
        private var phase = 0
        val full get() = samples >= MAX_OUT_SAMPLES

        fun add(pcm: java.nio.ShortBuffer, channels: Int, rate: Int) {
            while (pcm.remaining() >= channels && !full) {
                var mono = 0
                repeat(channels) { mono += pcm.get() }
                sum += mono / channels
                count++
                phase += OUT_RATE
                if (phase >= rate) {
                    phase -= rate
                    val value = (sum / count).toInt()
                    out.write(value and 0xff)
                    out.write((value shr 8) and 0xff)
                    samples++
                    sum = 0
                    count = 0
                }
            }
        }

        fun bytes(): ByteArray = out.toByteArray()
    }
}
