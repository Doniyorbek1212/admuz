package uz.sado.app

import android.app.Application
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Runs the Flutter engine with the process instead of the activity. Closing the UI no longer stops
 * Dart, so TDLib stays connected and keeps posting message notifications while [KeepAliveService]
 * holds the process; after a reboot or a kill the service brings the engine back without any UI.
 */
class MainApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        val engine = FlutterEngine(this)
        MethodChannel(engine.dartExecutor.binaryMessenger, KeepAliveService.CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setEnabled" -> {
                    KeepAliveService.setEnabled(this, call.arguments as? Boolean ?: true)
                    result.success(null)
                }
                // Power saving mode turns on below a chosen battery level.
                "batteryLevel" -> result.success(
                    getSystemService(BatteryManager::class.java)?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY),
                )
                // TDLib picks the auto-download preset and splits data usage by this.
                "networkType" -> result.success(networkType())
                else -> result.notImplemented()
            }
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, VideoNoteTranscoder.CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "cropSquare" -> {
                    val inputs = call.argument<List<String>>("inputs").orEmpty()
                    val output = call.argument<String>("output")
                    val size = call.argument<Int>("size") ?: 480
                    if (inputs.isEmpty() || output == null) {
                        result.error("bad_args", "inputs and output are required", null)
                    } else {
                        VideoNoteTranscoder.cropSquare(this, inputs, output, size, result)
                    }
                }
                // On-device speech-to-text: OGG/Opus voice note -> 16 kHz PCM16, off the main thread.
                "decodeVoice" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("bad_args", "path is required", null)
                    } else {
                        Thread {
                            val pcm = runCatching { VoiceDecoder.decode(path) }
                            Handler(Looper.getMainLooper()).post {
                                pcm.fold({ result.success(it) }, { result.error("decode_failed", it.message, null) })
                            }
                        }.start()
                    }
                }
                else -> result.notImplemented()
            }
        }
        val music = MethodChannel(engine.dartExecutor.binaryMessenger, MusicService.CHANNEL)
        MusicService.channel = music
        music.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    MusicService.update(this, call.arguments as? Map<*, *> ?: emptyMap<String, Any>())
                    result.success(null)
                }
                "stop" -> {
                    MusicService.stop(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
        if (KeepAliveService.isEnabled(this)) KeepAliveService.start(this)
    }

    /** "wifi", "mobile", "roaming", "none" or "other" for the active network. */
    private fun networkType(): String {
        val connectivity = getSystemService(ConnectivityManager::class.java) ?: return "other"
        val capabilities = connectivity.getNetworkCapabilities(connectivity.activeNetwork) ?: return "none"
        return when {
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "wifi"
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ->
                if (capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING)) "mobile" else "roaming"
            else -> "other"
        }
    }

    companion object {
        const val ENGINE_ID = "main"
    }
}
