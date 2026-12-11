import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'config.dart';

/// On-device Uzbek speech-to-text: sherpa-onnx with the Vosk streaming Zipformer2 model (Apache-2.0).
/// Audio never leaves the phone. The model is fetched once over HTTPS from our server and every file
/// must match the SHA-256 pinned below before it is moved into the app's private storage.
class OfflineSpeech {
  OfflineSpeech._();

  static const _version = 'uz-v1';
  static const _files = <String, (int, String)>{
    'encoder.int8.onnx': (25254895, '2ead62238f0c247633e5d761b364e8fc7ba007cd193e8f95d185204816ffde74'),
    'decoder.onnx': (2093080, '69f1c6f02bd496f19b4e1d8ac66c6bb69133e99fbf1b500b5f9aec8d3d8eb976'),
    'joiner.onnx': (1026462, '23f7b72b0817f73bcf401d7280962d1919c82f32318d6dcd7d0cec88e14f8357'),
    'tokens.txt': (3957, '5f5cff3eeadbf4b53c2f84487ff51ece78763dffae6213ee11d5509ab9efb064'),
  };
  static const _channel = MethodChannel('uz.sado.app/video');

  /// Live dictation runs wherever sherpa-onnx ships; voice notes also need the Opus decoder (VoiceDecoder.kt).
  static bool get supported => Platform.isAndroid || Platform.isIOS;
  static bool get canTranscribeFiles => Platform.isAndroid;
  static int get downloadBytes => _files.values.fold(0, (sum, file) => sum + file.$1);

  static Future<Directory> _dir() async => Directory('${(await getApplicationSupportDirectory()).path}/speech/$_version');

  static Future<bool> isReady() async {
    final dir = await _dir();
    for (final MapEntry(key: name, value: (size, _)) in _files.entries) {
      final file = File('${dir.path}/$name');
      if (!await file.exists() || await file.length() != size) return false;
    }
    return true;
  }

  static Future<void>? _downloading;

  /// Downloads the missing model files; throws when one cannot be fetched or fails its checksum.
  static Future<void> download({void Function(int received, int total)? onProgress, CancelToken? cancel}) =>
      _downloading ??= _download(onProgress, cancel).whenComplete(() => _downloading = null);

  static Future<void> _download(void Function(int, int)? onProgress, CancelToken? cancel) async {
    final dir = await _dir();
    await dir.create(recursive: true);
    final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 20), receiveTimeout: const Duration(seconds: 60)));
    var done = 0;
    try {
      for (final MapEntry(key: name, value: (size, hash)) in _files.entries) {
        final target = File('${dir.path}/$name');
        if (await target.exists() && await target.length() == size) {
          done += size;
          continue;
        }
        final part = File('${target.path}.part');
        await dio.download('${AppConfig.apiUrl}/speech/$_version/$name', part.path, cancelToken: cancel,
            onReceiveProgress: (received, _) => onProgress?.call(done + received, downloadBytes));
        final digest = await sha256.bind(part.openRead()).first;
        if (await part.length() != size || digest.toString() != hash) {
          await part.delete();
          throw const FormatException('speech model checksum mismatch');
        }
        await part.rename(target.path);
        done += size;
      }
    } finally {
      dio.close();
    }
  }

  /// Starts a recognizer in a background isolate, so decoding never blocks the UI.
  static Future<SpeechSession> start() async {
    final dir = (await _dir()).path;
    final inbox = ReceivePort();
    final isolate = await Isolate.spawn(_worker, (inbox.sendPort, dir));
    return SpeechSession._(isolate, inbox);
  }

  /// Transcribes a downloaded OGG/Opus voice note (Android only, see [canTranscribeFiles]).
  static Future<String> transcribeFile(String path) async {
    final pcm = await _channel.invokeMethod<Uint8List>('decodeVoice', {'path': path});
    if (pcm == null || pcm.isEmpty) return '';
    final session = await start();
    session.addPcm16(pcm);
    return session.finish();
  }
}

/// One recognition: feed 16 kHz mono PCM16 with [addPcm16], watch [partial], then [finish] or [cancel].
class SpeechSession {
  SpeechSession._(this._isolate, ReceivePort inbox) : _inbox = inbox {
    inbox.listen((message) {
      switch (message) {
        case final SendPort port:
          _worker.complete(port);
        case final String text:
          partial.value = text;
        case ('done', final String text):
          _close();
          if (!_result.isCompleted) _result.complete(text);
        case ('error', final String error):
          _close();
          if (!_result.isCompleted) _result.completeError(StateError(error));
      }
    });
  }

  final Isolate _isolate;
  final ReceivePort _inbox;
  final _worker = Completer<SendPort>();
  final _result = Completer<String>();
  final partial = ValueNotifier<String>('');

  void addPcm16(Uint8List bytes) {
    if (bytes.isEmpty || _result.isCompleted) return;
    final data = TransferableTypedData.fromList([bytes]);
    unawaited(_worker.future.then((port) => port.send(data)));
  }

  Future<String> finish() {
    unawaited(_worker.future.then((port) => port.send(null)));
    return _result.future;
  }

  void cancel() {
    _close();
    if (!_result.isCompleted) _result.complete('');
  }

  void _close() {
    _isolate.kill(priority: Isolate.immediate);
    _inbox.close();
  }
}

const _sampleRate = 16000;
// Voice notes can run long; past this the rest is ignored instead of holding the whole recording in memory.
const _maxSamples = _sampleRate * 60 * 15;

void _worker((SendPort, String) args) {
  final (out, dir) = args;
  final sherpa.OnlineRecognizer recognizer;
  try {
    sherpa.initBindings();
    recognizer = sherpa.OnlineRecognizer(sherpa.OnlineRecognizerConfig(
      model: sherpa.OnlineModelConfig(
        transducer: sherpa.OnlineTransducerModelConfig(encoder: '$dir/encoder.int8.onnx', decoder: '$dir/decoder.onnx', joiner: '$dir/joiner.onnx'),
        tokens: '$dir/tokens.txt',
        numThreads: 2,
        debug: false,
      ),
      rule2MinTrailingSilence: 1.0,
    ));
  } on Object catch (error) {
    out.send(('error', '$error'));
    return;
  }
  final stream = recognizer.createStream();
  final sentences = <String>[];
  var fed = 0;
  int? oddByte;

  String text() => [...sentences, recognizer.getResult(stream).text.trim()].where((s) => s.isNotEmpty).map(_capitalize).join('. ');

  void accept(Float32List samples) {
    for (var at = 0; at < samples.length; at += 1600) {
      stream.acceptWaveform(samples: Float32List.sublistView(samples, at, (at + 1600).clamp(0, samples.length)), sampleRate: _sampleRate);
      while (recognizer.isReady(stream)) {
        recognizer.decode(stream);
      }
      if (recognizer.isEndpoint(stream)) {
        final sentence = recognizer.getResult(stream).text.trim();
        if (sentence.isNotEmpty) sentences.add(sentence);
        recognizer.reset(stream);
      }
    }
  }

  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  inbox.listen((message) {
    if (message is TransferableTypedData) {
      if (fed >= _maxSamples) return;
      var bytes = message.materialize().asUint8List();
      if (oddByte != null) bytes = Uint8List.fromList([oddByte!, ...bytes]);
      oddByte = bytes.length.isOdd ? bytes.last : null;
      final samples = pcm16ToFloat(bytes);
      fed += samples.length;
      accept(samples);
      out.send(text());
      return;
    }
    // Trailing silence lets the model emit the last words before the stream is closed.
    accept(Float32List(_sampleRate));
    stream.inputFinished();
    while (recognizer.isReady(stream)) {
      recognizer.decode(stream);
    }
    final result = text();
    stream.free();
    recognizer.free();
    inbox.close();
    out.send(('done', result));
  });
}

String _capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Little-endian PCM16 to floats in [-1, 1); a trailing odd byte is dropped.
@visibleForTesting
Float32List pcm16ToFloat(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final samples = Float32List(bytes.length ~/ 2);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = data.getInt16(i * 2, Endian.little) / 32768;
  }
  return samples;
}
