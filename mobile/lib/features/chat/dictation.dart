import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../core/formatters.dart';
import '../../core/offline_speech.dart';
import '../../l10n/strings.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart';

/// recognizeSpeechInFile takes OGG/Opus files up to 1 MB; at 24 kbit/s two minutes stay well under it.
const _maxDictation = Duration(minutes: 2);
const _maxFileBytes = 1024 * 1024;

/// Voice typing: records, shows partial text, returns the final text. Premium accounts use Telegram's
/// recognition; everyone else gets the on-device model (Telegram refuses them with PREMIUM_ACCOUNT_REQUIRED).
Future<String?> dictate(BuildContext context, TelegramAccount account) async {
  final recorder = AudioRecorder();
  try {
    if (!await recorder.hasPermission()) {
      if (context.mounted) showToast(context, context.t('mic_permission'));
      return null;
    }
    final offline = account.me?.isPremium != true && OfflineSpeech.supported;
    if (!await recorder.isEncoderSupported(offline ? AudioEncoder.pcm16bits : AudioEncoder.opus)) {
      if (context.mounted) showToast(context, context.t('dictation_unsupported'));
      return null;
    }
    if (!context.mounted || (offline && !await ensureSpeechModel(context))) return null;
    if (!context.mounted) return null;
    return await showModalBottomSheet<String>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => _DictationSheet(account: account, recorder: recorder, offline: offline),
    );
  } finally {
    unawaited(recorder.dispose());
  }
}

class _DictationSheet extends StatefulWidget {
  const _DictationSheet({required this.account, required this.recorder, required this.offline});

  final TelegramAccount account;
  final AudioRecorder recorder;
  final bool offline;

  @override
  State<_DictationSheet> createState() => _DictationSheetState();
}

class _DictationSheetState extends State<_DictationSheet> {
  final _recognitionId = Random().nextInt(1 << 31) + 1;
  final _started = DateTime.now();
  Timer? _ticker;
  String? _path;
  bool _recognizing = false;
  SpeechSession? _session;
  StreamSubscription<Uint8List>? _pcm;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    if (widget.offline) return _startOffline();
    final dir = (await getTemporaryDirectory()).path;
    final path = '$dir/dictation_$_recognitionId.ogg';
    await widget.recorder.start(
      const RecordConfig(encoder: AudioEncoder.opus, numChannels: 1, sampleRate: 48000, bitRate: 24000),
      path: path,
    );
    _path = path;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (DateTime.now().difference(_started) >= _maxDictation) unawaited(_finish());
      if (mounted) setState(() {});
    });
  }

  Future<void> _startOffline() async {
    final session = await OfflineSpeech.start();
    if (!mounted) return session.cancel();
    final pcm = await widget.recorder.startStream(const RecordConfig(encoder: AudioEncoder.pcm16bits, numChannels: 1, sampleRate: 16000));
    if (!mounted) return session.cancel();
    _pcm = pcm.listen(session.addPcm16);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (DateTime.now().difference(_started) >= _maxDictation) unawaited(_finish());
      if (mounted) setState(() {});
    });
    setState(() => _session = session);
  }

  Future<void> _finish() async {
    if (_recognizing) return;
    _ticker?.cancel();
    setState(() => _recognizing = true);
    if (widget.offline) {
      await widget.recorder.stop();
      await _pcm?.cancel();
      final text = await _session?.finish().catchError((Object _) => '');
      if (mounted) Navigator.pop(context, text == null || text.isEmpty ? null : text);
      return;
    }
    final path = await widget.recorder.stop() ?? _path;
    if (path == null || !mounted) return;
    final file = File(path);
    try {
      final size = await file.length();
      if (!mounted) return;
      if (size > _maxFileBytes) {
        showToast(context, context.t('dictation_too_long'));
        Navigator.pop(context);
        return;
      }
      final result = await guard(
        context,
        () => widget.account.send<td.Text>(td.RecognizeSpeechInFile(audioFile: td.InputFileLocal(path: path), recognitionId: _recognitionId)),
      );
      if (mounted) Navigator.pop(context, result?.text);
    } finally {
      unawaited(file.delete().then((_) {}, onError: (Object _) {}));
    }
  }

  Future<void> _cancel() async {
    _ticker?.cancel();
    _session?.cancel();
    final path = await widget.recorder.stop() ?? _path;
    if (path != null) unawaited(File(path).delete().then((_) {}, onError: (Object _) {}));
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    unawaited(_pcm?.cancel());
    _session?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final theme = Theme.of(context);
    final elapsed = DateTime.now().difference(_started);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(_recognizing ? Icons.graphic_eq_rounded : Icons.mic_rounded, size: 48, color: theme.colorScheme.primary),
          const SizedBox(height: 8),
          Text(_recognizing ? s.t('dictation_recognizing') : formatDuration(elapsed), style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          if (widget.offline)
            ValueListenableBuilder<String>(
              valueListenable: _session?.partial ?? ValueNotifier(''),
              builder: (context, partial, _) =>
                  Text(partial.isEmpty ? s.t('dictation_hint') : partial, textAlign: TextAlign.center, style: TextStyle(color: theme.hintColor)),
            )
          else
            ValueListenableBuilder<(int, String)?>(
              valueListenable: widget.account.speechPartial,
              builder: (context, partial, _) {
                final text = partial != null && partial.$1 == _recognitionId ? partial.$2 : s.t('dictation_hint');
                return Text(text, textAlign: TextAlign.center, style: TextStyle(color: theme.hintColor));
              },
            ),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: _recognizing ? null : _cancel, child: Text(s.t('cancel')))),
            const SizedBox(width: 12),
            Expanded(child: FilledButton(onPressed: _recognizing ? null : _finish, child: Text(s.t('done')))),
          ]),
        ]),
      ),
    );
  }
}

/// Makes sure the on-device speech model is on the phone: asks once, then downloads it with progress.
Future<bool> ensureSpeechModel(BuildContext context) async {
  if (await OfflineSpeech.isReady()) return true;
  if (!context.mounted) return false;
  return await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => const _SpeechModelDialog()) ?? false;
}

class _SpeechModelDialog extends StatefulWidget {
  const _SpeechModelDialog();

  @override
  State<_SpeechModelDialog> createState() => _SpeechModelDialogState();
}

class _SpeechModelDialogState extends State<_SpeechModelDialog> {
  CancelToken? _cancel;
  double? _progress;

  Future<void> _download() async {
    final cancel = _cancel = CancelToken();
    setState(() => _progress = 0);
    try {
      await OfflineSpeech.download(cancel: cancel, onProgress: (received, total) {
        if (mounted) setState(() => _progress = received / total);
      });
      if (mounted) Navigator.pop(context, true);
    } on Exception catch (error) {
      if (!mounted) return;
      if (!(error is DioException && CancelToken.isCancel(error))) showToast(context, context.t('speech_model_failed'));
      setState(() {
        _progress = null;
        _cancel = null;
      });
    }
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final progress = _progress;
    return AlertDialog(
      title: Text(s.t('speech_model_title')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s.t('speech_model_body', {'mb': '${(OfflineSpeech.downloadBytes / (1024 * 1024)).ceil()}'})),
        if (progress != null) ...[
          const SizedBox(height: 16),
          LinearProgressIndicator(value: progress),
          const SizedBox(height: 4),
          Text('${(progress * 100).round()}%', style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(s.t('cancel'))),
        if (progress == null) FilledButton(onPressed: _download, child: Text(s.t('speech_model_download'))),
      ],
    );
  }
}
