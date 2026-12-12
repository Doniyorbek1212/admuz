import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tdlib_ex/td_api.dart' as td;
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';

import '../../core/formatters.dart';
import '../../core/theme.dart' show brandGold;
import '../../core/tdlib/td_client.dart';
import '../../core/video_focus.dart';
import '../../l10n/strings.dart';
import '../../state/actions.dart';
import '../../state/providers.dart';
import '../../state/settings.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart';
import 'story_actions.dart';
import 'story_extras.dart';
import '../chat/link_router.dart' show openLink;
import '../chat/message_content.dart';
import '../../state/td_stream_server.dart';

bool _hasUnread(td.ChatActiveStories stories) => stories.stories.any((s) => s.storyId > stories.maxReadStoryId);

/// Telegram's story ring: a gradient while there are unseen stories, a hairline after.
BoxDecoration _ringDecoration(BuildContext context, bool unread) {
  final primary = Theme.of(context).colorScheme.primary;
  return BoxDecoration(
    shape: BoxShape.circle,
    gradient: unread ? SweepGradient(colors: [primary, const Color(0xFF34C3A8), const Color(0xFF7CD957), primary]) : null,
    color: unread ? null : Theme.of(context).dividerColor,
  );
}

/// Whether the full stories row is open above the chat list; otherwise the app bar shows [StoriesStack].
class StoriesExpandedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool expanded) {
    if (state != expanded) state = expanded;
  }
}

final storiesExpandedProvider = NotifierProvider<StoriesExpandedNotifier, bool>(StoriesExpandedNotifier.new);

/// Collapsed stories as in Telegram/aka: up to three overlapping avatars beside the title; tap opens the row.
class StoriesStack extends ConsumerWidget {
  const StoriesStack({super.key});

  static const _size = 34.0;
  static const _step = 20.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(storyFeedProvider);
    if (feed.isEmpty || ref.watch(storiesExpandedProvider)) return const SizedBox.shrink();
    final shown = feed.take(3).toList();
    final theme = Theme.of(context);
    final gap = theme.appBarTheme.backgroundColor ?? theme.colorScheme.surface;
    return GestureDetector(
      onTap: () => ref.read(storiesExpandedProvider.notifier).set(true),
      child: Padding(
        padding: const EdgeInsets.only(right: 10),
        child: SizedBox(
          width: _size + _step * (shown.length - 1),
          height: _size,
          child: Stack(
            children: [
              // Painted last to first so the first chat ends up on top, as in Telegram.
              for (var i = shown.length - 1; i >= 0; i--)
                Positioned(
                  left: _step * i,
                  child: Container(
                    width: _size,
                    height: _size,
                    padding: const EdgeInsets.all(1.6),
                    decoration: _ringDecoration(context, _hasUnread(shown[i])),
                    child: Container(
                      padding: const EdgeInsets.all(1.4),
                      decoration: BoxDecoration(shape: BoxShape.circle, color: gap),
                      child: ChatAvatar(chatId: shown[i].chatId, size: _size - 6, showOnline: false),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Horizontal row of chats with active stories (shown above the main chat list).
class StoriesBar extends ConsumerWidget {
  const StoriesBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(storyFeedProvider);
    // Nothing to show until someone has an active story; posting lives in the drawer.
    if (feed.isEmpty) return const SizedBox.shrink();
    final account = ref.watch(accountProvider);
    final hasOwn = feed.any((e) => e.chatId == account.myId);
    return Container(
      height: 104,
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: brandGold, width: 1.2))),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
        itemCount: feed.length + (hasOwn ? 0 : 1),
        itemBuilder: (context, rawIndex) {
          if (!hasOwn && rawIndex == 0) return const _AddStoryTile();
          final index = rawIndex - (hasOwn ? 0 : 1);
          final entry = feed[index];
          final chat = account.chats[entry.chatId];
          final unread = _hasUnread(entry);
          final isMe = entry.chatId == account.myId;
          return _StoryAvatar(
            chatId: entry.chatId,
            label: isMe ? context.t('my_story') : (chat?.title ?? ''),
            unread: unread,
            onTap: () => Navigator.of(context).push(PageRouteBuilder<void>(
              opaque: true,
              pageBuilder: (_, _, _) => StoryViewer(feed: feed, initialIndex: index),
              transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
            )),
            onLongPress: isMe ? () => postStoryFlow(context, ref) : null,
          );
        },
      ),
    );
  }
}

/// Avatar with Telegram's story ring: a gradient while there are unseen stories, a hairline after.
class _StoryAvatar extends StatelessWidget {
  const _StoryAvatar({required this.chatId, required this.label, required this.unread, required this.onTap, this.onLongPress, this.badge});

  final int chatId;
  final String label;
  final bool unread;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
      child: SizedBox(
        width: 70,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 62,
                  height: 62,
                  padding: EdgeInsets.all(unread ? 2.4 : 1.2),
                  decoration: _ringDecoration(context, unread),
                  child: Container(
                    padding: const EdgeInsets.all(2.2),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: surface),
                    child: ChatAvatar(chatId: chatId, size: 52, showOnline: false),
                  ),
                ),
                if (badge != null) Positioned(right: 0, bottom: 0, child: badge!),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: unread ? FontWeight.w600 : FontWeight.w400,
                color: unread ? null : Theme.of(context).hintColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-screen story player: tap right/left for next/previous, hold to pause, swipe down to close.
class StoryViewer extends ConsumerStatefulWidget {
  const StoryViewer({super.key, required this.feed, required this.initialIndex});

  final List<td.ChatActiveStories> feed;
  final int initialIndex;

  @override
  ConsumerState<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends ConsumerState<StoryViewer> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TelegramAccount _account = ref.read(accountProvider);
  late int _chatIndex = widget.initialIndex;
  int _storyIndex = 0;
  td.Story? _story;
  String? _error;
  VideoPlayerController? _video;
  // Music attached to the story; loops while the story is on screen.
  AudioPlayer? _music;
  late final AnimationController _progress = AnimationController(vsync: this)..addStatusListener(_onProgressStatus);
  int? _openedChatId;
  int? _openedStoryId;
  final _reply = TextEditingController();
  final _replyFocus = FocusNode();
  // Holding hides the header and reply bar, like Telegram; the sound choice lasts for the whole viewer.
  bool _holding = false;
  bool _muted = false;
  // Pauses that must all end before playback resumes (holding, a menu, the keyboard, the app in background).
  bool _backgrounded = false;

  static const _photoDuration = Duration(seconds: 6);
  // Next story's first megabyte is fetched ahead so it starts without a spinner.
  static const _preloadBytes = 1 << 20;

  td.ChatActiveStories get _entry => widget.feed[_chatIndex];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _replyFocus.addListener(() => _replyFocus.hasFocus ? _pause() : _resume());
    _storyIndex = _firstUnread(_entry);
    unawaited(_load());
  }

  /// Telegram opens a chat at its first unseen story.
  static int _firstUnread(td.ChatActiveStories entry) {
    final index = entry.stories.indexWhere((s) => s.storyId > entry.maxReadStoryId);
    return index < 0 ? 0 : index;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final background = state != AppLifecycleState.resumed;
    if (background == _backgrounded) return;
    _backgrounded = background;
    background ? _pause() : _resume();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _closeCurrent();
    _reply.dispose();
    _replyFocus.dispose();
    _progress.dispose();
    VideoFocus.detach(_video);
    unawaited(_video?.dispose());
    unawaited(_music?.dispose());
    super.dispose();
  }

  Future<void> _startMusic(td.Story story) async {
    final music = story.music;
    if (music == null) return;
    final path = await _account.downloadFile(music.audio.id, priority: 24);
    if (!mounted || path == null || _story?.id != story.id) return;
    final player = AudioPlayer();
    try {
      await player.setFilePath(path);
      await player.setLoopMode(LoopMode.one);
    } on Object catch (error) {
      debugPrint('story music failed: $error');
      await player.dispose();
      return;
    }
    if (!mounted || _story?.id != story.id) {
      await player.dispose();
      return;
    }
    _music = player;
    if (_progress.isAnimating) unawaited(player.play());
  }

  void _onProgressStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _next();
  }

  void _closeCurrent() {
    final chatId = _openedChatId;
    final storyId = _openedStoryId;
    if (chatId != null && storyId != null) {
      unawaited(_account.send<td.Ok>(td.CloseStory(storyPosterChatId: chatId, storyId: storyId)).catchError((Object _) => const td.Ok()));
    }
    _openedChatId = null;
    _openedStoryId = null;
  }

  Future<void> _load() async {
    _closeCurrent();
    _progress.stop();
    final oldVideo = _video;
    final oldMusic = _music;
    _music = null;
    setState(() {
      _story = null;
      _error = null;
      _video = null;
    });
    VideoFocus.detach(oldVideo);
    unawaited(oldVideo?.dispose());
    unawaited(oldMusic?.dispose());
    final info = _entry.stories[_storyIndex];
    final chatId = _entry.chatId;
    try {
      final story = await _account.send<td.Story>(td.GetStory(storyPosterChatId: chatId, storyId: info.storyId, onlyLocal: false));
      if (!mounted || chatId != _entry.chatId || info.storyId != _entry.stories[_storyIndex].storyId) return;
      // openStory marks the story as viewed; ghost mode keeps views private.
      if (!ref.read(settingsProvider).ghostMode) {
        unawaited(_account.send<td.Ok>(td.OpenStory(storyPosterChatId: chatId, storyId: story.id)).catchError((Object _) => const td.Ok()));
        _openedChatId = chatId;
        _openedStoryId = story.id;
      }
      setState(() => _story = story);
      unawaited(_startMusic(story));
      await _start(story);
      unawaited(_preloadNext());
    } on TdException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _start(td.Story story) async {
    switch (story.content) {
      case td.StoryContentVideo(:final video):
        final controller = await _openVideo(story, video.video);
        if (controller == null) return;
        if (!mounted || _story?.id != story.id) {
          await controller.dispose();
          return;
        }
        VideoFocus.attach(controller);
        await controller.setVolume(_muted ? 0 : 1);
        // The bar follows the player, so buffering stalls it instead of skipping the end of the story.
        controller.addListener(() => _followVideo(controller));
        setState(() => _video = controller);
        if (!_paused) await controller.play();
      case td.StoryContentPhoto(:final photo):
        final size = bestPhotoSize(photo, target: 1280);
        if (size != null) await _account.downloadFile(size.photo.id, priority: 32);
        if (!mounted || _story?.id != story.id) return;
        _progress.duration = _photoDuration;
        _progress.forward(from: 0);
      default:
        _progress.duration = _photoDuration;
        _progress.forward(from: 0);
    }
  }

  /// Streams the story while it downloads (TdStreamServer); falls back to the whole file.
  Future<VideoPlayerController?> _openVideo(td.Story story, td.File file) async {
    Future<VideoPlayerController?> open(VideoPlayerController controller) async {
      try {
        await controller.initialize();
        return controller;
      } on Object catch (error) {
        debugPrint('story video failed: $error');
        await controller.dispose();
        return null;
      }
    }

    if (!file.local.isDownloadingCompleted) {
      final streamed = await open(VideoPlayerController.networkUrl(await TdStreamServer.instance.urlFor(_account, file.id)));
      if (streamed != null) return streamed;
    }
    final path = await _account.downloadFile(file.id, priority: 32);
    if (!mounted || path == null || _story?.id != story.id) return null;
    final controller = await open(VideoPlayerController.file(File(path)));
    if (controller == null && mounted) setState(() => _error = 'VIDEO_FAILED');
    return controller;
  }

  void _followVideo(VideoPlayerController controller) {
    if (_video != controller) return;
    final value = controller.value;
    final total = value.duration.inMilliseconds;
    if (total <= 0) return;
    // Below 1: reaching the upper bound would also fire _onProgressStatus and skip a story.
    _progress.value = (value.position.inMilliseconds / total).clamp(0.0, 0.999);
    if (value.isCompleted || value.position.inMilliseconds >= total - 80 && !value.isPlaying && !_paused) _next();
  }

  bool get _paused => _holding || _backgrounded || _replyFocus.hasFocus;

  /// Fetches the next story's media ahead at low priority (a photo whole, a video's first megabyte).
  Future<void> _preloadNext() async {
    final (chat, story) = _storyIndex + 1 < _entry.stories.length
        ? (_chatIndex, _storyIndex + 1)
        : (_chatIndex + 1 < widget.feed.length ? (_chatIndex + 1, _firstUnread(widget.feed[_chatIndex + 1])) : (-1, -1));
    if (chat < 0) return;
    final entry = widget.feed[chat];
    try {
      final next = await _account.send<td.Story>(td.GetStory(storyPosterChatId: entry.chatId, storyId: entry.stories[story].storyId, onlyLocal: false));
      final file = switch (next.content) {
        td.StoryContentPhoto(:final photo) => bestPhotoSize(photo, target: 1280)?.photo,
        td.StoryContentVideo(:final video) => video.video,
        _ => null,
      };
      if (file == null || file.local.isDownloadingCompleted) return;
      final limit = next.content is td.StoryContentVideo ? _preloadBytes : 0;
      await _account.send<td.File>(td.DownloadFile(fileId: file.id, priority: 1, offset: 0, limit: limit, synchronous: false));
    } on TdException catch (error) {
      debugPrint('story preload skipped: $error');
    }
  }

  void _nextChat() {
    if (_chatIndex + 1 >= widget.feed.length) {
      Navigator.of(context).maybePop();
      return;
    }
    _chatIndex++;
    _storyIndex = _firstUnread(_entry);
    unawaited(_load());
  }

  void _previousChat() {
    if (_chatIndex == 0) return;
    _chatIndex--;
    _storyIndex = _firstUnread(_entry);
    unawaited(_load());
  }

  void _next() {
    if (_storyIndex + 1 < _entry.stories.length) {
      _storyIndex++;
    } else if (_chatIndex + 1 < widget.feed.length) {
      _chatIndex++;
      _storyIndex = _firstUnread(_entry);
    } else {
      Navigator.of(context).maybePop();
      return;
    }
    unawaited(_load());
  }

  void _previous() {
    if (_storyIndex > 0) {
      _storyIndex--;
    } else if (_chatIndex > 0) {
      _chatIndex--;
      _storyIndex = widget.feed[_chatIndex].stories.length - 1;
    } else {
      if (_video == null && _story != null) _progress.forward(from: 0);
      unawaited(_video?.seekTo(Duration.zero));
      return;
    }
    unawaited(_load());
  }

  Future<void> _sendReply(td.Story story) async {
    final text = _reply.text.trim();
    if (text.isEmpty) return;
    _reply.clear();
    _replyFocus.unfocus();
    final sent = await guard(context, () => _account.replyToStory(story.posterChatId, story.id, text));
    if (sent != null && mounted) showToast(context, context.t('story_reply_sent'));
  }

  Future<void> _toggleLike(td.Story story) async {
    final liked = story.chosenReactionType != null;
    await guard(context, () => _account.reactToStory(story.posterChatId, story.id, liked ? null : '❤'));
    if (!mounted) return;
    final updated = await _account.send<td.Story>(td.GetStory(storyPosterChatId: story.posterChatId, storyId: story.id, onlyLocal: true)).catchError((Object _) => story);
    if (mounted && _story?.id == updated.id) setState(() => _story = updated);
  }

  void _pause() {
    _progress.stop();
    unawaited(_video?.pause());
    unawaited(_music?.pause());
  }

  void _resume() {
    if (_story == null || _paused) return;
    // Video stories move the bar from the player's position (_followVideo).
    if (_video == null) _progress.forward();
    unawaited(_video?.play());
    unawaited(_music?.play());
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    unawaited(_video?.setVolume(_muted ? 0 : 1));
    unawaited(_music?.setVolume(_muted ? 0 : 1));
  }

  Widget _content() {
    final story = _story;
    if (_error != null) {
      return Center(child: Text(errorTextFromCode(context, _error!), style: const TextStyle(color: Colors.white70)));
    }
    if (story == null) return const Center(child: CircularProgressIndicator(color: Colors.white));
    switch (story.content) {
      case td.StoryContentPhoto(:final photo):
        final size = bestPhotoSize(photo, target: 1280);
        if (size == null) return const SizedBox.shrink();
        return TdImage(file: size.photo, minithumbnail: photo.minithumbnail, fit: BoxFit.contain);
      case td.StoryContentVideo(:final video):
        final controller = _video;
        if (controller == null) {
          final thumb = video.thumbnail;
          return Stack(
            alignment: Alignment.center,
            fit: StackFit.expand,
            children: [
              if (thumb != null && thumb.format is! td.ThumbnailFormatMpeg4)
                TdImage(file: thumb.file, minithumbnail: video.minithumbnail, fit: BoxFit.contain),
              const Center(child: CircularProgressIndicator(color: Colors.white)),
            ],
          );
        }
        return Center(child: AspectRatio(aspectRatio: controller.value.aspectRatio, child: VideoPlayer(controller)));
      case td.StoryContentLive(:final groupCallId):
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.sensors_rounded, color: Colors.redAccent, size: 64),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(context.t('live_join')),
              onPressed: () {
                _pause();
                joinLiveStory(context, _account, story.posterChatId, groupCallId);
              },
            ),
          ]),
        );
      default:
        return Center(child: Text(context.t('story_unsupported'), style: const TextStyle(color: Colors.white70)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = _entry;
    final chat = _account.chats[entry.chatId];
    final story = _story;
    final s = context.s;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTapUp: (details) {
          final width = MediaQuery.sizeOf(context).width;
          if (details.globalPosition.dx < width / 3) {
            _previous();
          } else {
            _next();
          }
        },
        onLongPressStart: (_) {
          setState(() => _holding = true);
          _pause();
        },
        onLongPressEnd: (_) {
          setState(() => _holding = false);
          _resume();
        },
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) > 300) Navigator.of(context).maybePop();
        },
        // Swipe sideways to the next or previous person, as in Telegram.
        onHorizontalDragEnd: (details) {
          final velocity = details.primaryVelocity ?? 0;
          if (velocity < -300) _nextChat();
          if (velocity > 300) _previousChat();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            _content(),
            if (!_holding)
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: Row(
                      children: [
                        for (var i = 0; i < entry.stories.length; i++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              child: AnimatedBuilder(
                                animation: _progress,
                                builder: (context, _) => LinearProgressIndicator(
                                  value: i < _storyIndex ? 1 : (i == _storyIndex ? _progress.value : 0),
                                  minHeight: 2.5,
                                  color: Colors.white,
                                  backgroundColor: Colors.white30,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  ListTile(
                    leading: ChatAvatar(chatId: entry.chatId, size: 38, showOnline: false),
                    title: Text(chat?.title ?? '', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    subtitle: story == null
                        ? null
                        : Text(
                            [
                              formatChatTime(story.date, s.locale),
                              if (story.music case final music?) '♪ ${[music.performer, music.title].where((t) => t.isNotEmpty).join(' – ')}',
                            ].join('  ·  '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                          ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (story != null && (story.content is td.StoryContentVideo || story.music != null))
                          IconButton(
                            tooltip: s.t(_muted ? 'unmute' : 'mute'),
                            icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white),
                            onPressed: _toggleMute,
                          ),
                        if (story != null)
                          IconButton(
                            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                            onPressed: () async {
                              _pause();
                              final deleted = await showStoryMenu(context, _account, story);
                              if (!mounted) return;
                              if (deleted) {
                                _next();
                              } else {
                                _resume();
                              }
                            },
                          ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, color: Colors.white),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  // Place stickers: tap to see other public stories from the same place.
                  if (story != null)
                    Wrap(spacing: 6, children: [
                      for (final area in story.areas)
                        if (area.type case td.StoryAreaTypeLink(:final url))
                          ActionChip(
                            avatar: const Icon(Icons.link_rounded, size: 16),
                            label: Text(Uri.tryParse(url)?.host ?? url, maxLines: 1, overflow: TextOverflow.ellipsis),
                            onPressed: () async {
                              _pause();
                              await openLink(context, url);
                              if (mounted) _resume();
                            },
                          ),
                      for (final area in story.areas)
                        if (switch (area.type) { td.StoryAreaTypeVenue() || td.StoryAreaTypeLocation(address: _?) => true, _ => false })
                          ActionChip(
                            avatar: const Icon(Icons.place_rounded, size: 16),
                            label: Text(switch (area.type) {
                              td.StoryAreaTypeVenue(:final venue) => venue.title,
                              td.StoryAreaTypeLocation(:final address?) => address.city.isNotEmpty ? address.city : address.street,
                              _ => '',
                            }),
                            onPressed: () {
                              _pause();
                              openStoriesForArea(context, area.type);
                            },
                          ),
                    ]),
                  if (story != null && story.caption.text.isNotEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black87]),
                      ),
                      child: FormattedTextView(text: story.caption, style: const TextStyle(color: Colors.white, fontSize: 15)),
                    ),
                  if (story != null && story.canBeReplied && story.posterChatId != _account.myId)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 8, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _reply,
                              focusNode: _replyFocus,
                              style: const TextStyle(color: Colors.white),
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _sendReply(story),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: s.t('story_reply_hint'),
                                hintStyle: const TextStyle(color: Colors.white60),
                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: const BorderSide(color: Colors.white38)),
                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: const BorderSide(color: Colors.white)),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: Icon(
                              story.chosenReactionType != null ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                              color: story.chosenReactionType != null ? Colors.redAccent : Colors.white,
                            ),
                            onPressed: () => _toggleLike(story),
                            onLongPress: () async {
                              _pause();
                              final emoji = await pickStoryReaction(context, _account);
                              if (emoji != null && context.mounted) await guard(context, () => _account.reactToStory(story.posterChatId, story.id, emoji));
                              if (mounted) _resume();
                            },
                          ),
                        ],
                      ),
                    ),
                  if (story?.interactionInfo case final td.StoryInteractionInfo interaction when story!.canGetInteractions)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: TextButton(
                        onPressed: () async {
                          _pause();
                          await showStoryViewers(context, _account, story);
                          if (mounted) _resume();
                        },
                        child: StoryStats(interaction: interaction, color: Colors.white70, size: 18),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddStoryTile extends ConsumerWidget {
  const _AddStoryTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider);
    final primary = Theme.of(context).colorScheme.primary;
    return _StoryAvatar(
      chatId: account.myId,
      label: context.t('add_story'),
      unread: false,
      onTap: () => postStoryFlow(context, ref),
      badge: Container(
        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2)),
        child: CircleAvatar(radius: 10, backgroundColor: primary, child: const Icon(Icons.add_rounded, size: 15, color: Colors.white)),
      ),
    );
  }
}

/// Picks a photo/video, asks for caption, audience and duration, and posts it to the user's stories.
Future<void> postStoryFlow(BuildContext context, WidgetRef ref) async {
  final account = ref.read(accountProvider);
  final s = context.s;
  final kind = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.add_photo_alternate_outlined), title: Text(s.t('story_new')), onTap: () => Navigator.pop(context, 'story')),
        ListTile(leading: const Icon(Icons.sensors_rounded, color: Colors.redAccent), title: Text(s.t('live_start')), onTap: () => Navigator.pop(context, 'live')),
      ]),
    ),
  );
  if (kind == null || !context.mounted) return;
  // Channels and groups where the user may post stories are offered next to their own profile.
  final posterId = await pickStoryPoster(context, account);
  if (posterId == null || !context.mounted) return;
  if (kind == 'live') return startLiveStory(context, account, posterId);
  final check = await guard(context, () => account.canPostStory(chatId: posterId));
  if (check == null || !context.mounted) return;
  if (check is! td.CanPostStoryResultOk) {
    showToast(context, s.t(check is td.CanPostStoryResultPremiumNeeded ? 'story_premium_needed' : 'story_limit'));
    return;
  }
  final picked = await ImagePicker().pickMedia(imageQuality: 92);
  if (picked == null || !context.mounted) return;
  final lower = picked.path.toLowerCase();
  final isVideo = lower.endsWith('.mp4') || lower.endsWith('.mov') || lower.endsWith('.webm') || lower.endsWith('.mkv');
  final options = await showDialog<(String, bool, int, td.InputAudio?)>(context: context, builder: (_) => const _StoryOptionsDialog());
  if (options == null || !context.mounted) return;
  final story = await guard(
    context,
    () => account.postStory(
      picked.path,
      isVideo: isVideo,
      caption: options.$1,
      contactsOnly: options.$2,
      activeSeconds: options.$3,
      chatId: posterId,
      music: options.$4,
    ),
  );
  if (story != null && context.mounted) showToast(context, s.t('story_posting'));
}

class _StoryOptionsDialog extends StatefulWidget {
  const _StoryOptionsDialog();

  @override
  State<_StoryOptionsDialog> createState() => _StoryOptionsDialogState();
}

class _StoryOptionsDialogState extends State<_StoryOptionsDialog> {
  final _caption = TextEditingController();
  bool _contactsOnly = false;
  int _hours = 24;
  td.InputAudio? _music;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return AlertDialog(
      title: Text(s.t('add_story')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: _caption, maxLines: 3, minLines: 1, decoration: InputDecoration(labelText: s.t('caption'))),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(s.t('story_everyone'))),
                ButtonSegment(value: true, label: Text(s.t('story_contacts'))),
              ],
              selected: {_contactsOnly},
              onSelectionChanged: (v) => setState(() => _contactsOnly = v.first),
            ),
            const SizedBox(height: 8),
            // 6/12/48 h periods are Premium-only on Telegram; 24 h is always allowed.
            DropdownButtonFormField<int>(
              initialValue: _hours,
              decoration: InputDecoration(labelText: s.t('story_duration')),
              items: [for (final h in const [6, 12, 24, 48]) DropdownMenuItem(value: h, child: Text('$h h'))],
              onChanged: (v) => setState(() => _hours = v ?? 24),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.music_note_outlined),
              title: Text(_music?.title ?? s.t('story_music_add')),
              trailing: _music == null ? null : IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _music = null)),
              onTap: () async {
                final music = await pickStoryMusic(context);
                if (music != null && mounted) setState(() => _music = music);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s.t('cancel'))),
        TextButton(onPressed: () => Navigator.pop(context, (_caption.text.trim(), _contactsOnly, _hours * 3600, _music)), child: Text(s.t('publish'))),
      ],
    );
  }
}
