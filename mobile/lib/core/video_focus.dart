import 'dart:async';

import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../state/playback.dart';

/// Videos watched with sound: the screen stays on while any of them plays (nobody touches the phone while
/// watching), and starting one pauses the shared voice / music player so two sounds never play over each other.
/// Muted loops (GIFs, stickers, previews) are ignored.
class VideoFocus {
  VideoFocus._();

  static final Set<VideoPlayerController> _playing = {};
  static final Map<VideoPlayerController, void Function()> _listeners = {};

  static void attach(VideoPlayerController controller) {
    if (_listeners.containsKey(controller)) return;
    void listener() => _update(controller, controller.value.isPlaying && controller.value.volume > 0);
    _listeners[controller] = listener;
    controller.addListener(listener);
    listener();
  }

  /// Call before disposing [controller]: a disposed controller no longer reports that it stopped.
  static void detach(VideoPlayerController? controller) {
    if (controller == null) return;
    final listener = _listeners.remove(controller);
    if (listener != null) controller.removeListener(listener);
    _update(controller, false);
  }

  static void _update(VideoPlayerController controller, bool audible) {
    final changed = audible ? _playing.add(controller) : _playing.remove(controller);
    if (!changed) return;
    if (audible && Playback.instance.isPlaying) unawaited(Playback.instance.player.pause());
    unawaited(_playing.isEmpty ? WakelockPlus.disable() : WakelockPlus.enable());
  }
}
