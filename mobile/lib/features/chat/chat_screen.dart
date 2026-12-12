import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../core/formatters.dart';
import '../../core/link_safety.dart';
import '../../core/tdlib/td_client.dart';
import '../../core/theme.dart';
import '../../l10n/strings.dart';
import '../../state/actions.dart';
import '../../state/chat_history.dart';
import '../../state/providers.dart';
import '../../state/settings.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart';
import '../../widgets/message_context_menu.dart';
import '../../widgets/playback_bar.dart';
import '../../widgets/swipe_to_reply.dart';
import '../gifts/gift_widgets.dart' show playArrivedGift;
import '../gifts/uzaro_badge.dart' show NameBadges;
import '../home/home_screen.dart';
import '../profile/profile_media.dart' show isProfileAudio, toggleProfileAudio;
import 'sticker_extras.dart';
import '../profile/chat_info_screen.dart';
import '../settings/wallpaper.dart';
import 'bot_keyboard.dart';
import '../calls/video_chat_screen.dart';
import 'call_options.dart';
import '../settings/business_extras.dart' show BusinessBotBar;
import 'chat_action_bar.dart';
import 'chat_search_screen.dart';
import 'composer.dart';
import 'forward_picker.dart';
import 'link_router.dart';
import 'marked_messages_screen.dart';
import 'album_editor.dart';
import 'saved_collections.dart';
import 'saved_topics_screen.dart';
import 'media_calendar.dart';
import 'media_gallery.dart';
import 'media_viewers.dart';
import 'message_bubble.dart';
import 'message_content.dart';
import '../calls/conference_calls.dart' show PendingBotMessageBar;
import 'message_tools.dart';
import 'party_mode.dart';
import 'screen_effects.dart';
import 'message_extras.dart';
import 'scheduled_screen.dart';
import 'sponsored_bubble.dart';

/// Height of the floating header row (52px gold-framed pills plus their margins), below the status bar.
const _floatingBarHeight = 62.0;

/// Message menu entry: icon, label, action value (suffix ':destructive' paints it red).
typedef _MenuEntry = (IconData, String, String);

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({
    super.key,
    required this.chatId,
    this.initialMessageId,
    this.topicId,
    this.topicName,
    this.threadId,
    this.threadRoots = const [],
    this.debugHistory,
  });

  final int chatId;
  final int? initialMessageId;

  /// Forum topic to show instead of the whole chat.
  final int? topicId;
  final String? topicName;

  /// Comment thread of a channel post (in its discussion group) and the post copies shown on top.
  final int? threadId;
  final List<td.Message> threadRoots;

  /// Pre-filled history for screenshot tests; skips loading from TDLib.
  @visibleForTesting
  final ChatHistory? debugHistory;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  late final TelegramAccount _account = ref.read(accountProvider);
  late final ChatHistory _history;
  final _scroll = ScrollController();
  final _itemKeys = <int, GlobalKey>{};
  static const _maxJumpPages = 60;
  final Set<int> _selected = {};
  td.Message? _replyTo;
  td.Message? _editing;
  td.Message? _pinned;
  int? _highlighted;
  bool _showScrollDown = false;
  bool _replyKeyboardHidden = false;
  int? _seenMarkupId;
  final _composerKey = GlobalKey<ComposerState>();
  final _effectsKey = GlobalKey<ScreenEffectsOverlayState>();
  Color _partyTint = partyTints.first;
  late final OpenChatNotifier _openChat = ref.read(openChatProvider.notifier);

  /// Where the last click/tap landed: desktop context menus open there.
  Offset _lastPointer = Offset.zero;

  @override
  void initState() {
    super.initState();
    openChatFromContent = (context, chatId, {messageId}) => openChat(context, chatId, messageId: messageId);
    final topicId = widget.topicId;
    if (topicId != null) _account.activeTopics[widget.chatId] = topicId;
    if (widget.threadId case final threadId?) _account.activeThreads[widget.chatId] = threadId;
    _history = widget.debugHistory ??
        ChatHistory(
          _account,
          widget.chatId,
          ghostMode: ref.read(settingsProvider).ghostMode,
          topicId: topicId,
          threadId: widget.threadId,
          threadRoots: widget.threadRoots,
        );
    _history
      ..addListener(_onHistory)
      ..onLiveMessage = ((message) {
        // Channel posts are announcements, not a conversation: a "rahmat" in one should not rain hearts.
        final chat = _account.chats[widget.chatId];
        if (chat != null && _account.isChannel(chat)) return;
        final party = chat != null && _partyOn(chat);
        switch (message.content) {
          case td.MessageText(:final text):
            _playEffect(partyToggleOf(message) == true ? ScreenEffect.confetti : effectForText(text.text));
          // A lone emoji is sent as an animated one, not as text.
          case td.MessageAnimatedEmoji(:final emoji):
            _playEffect(effectForText(emoji) ?? (party ? partyEffectForEmoji(emoji) : null));
        }
        if (partyToggleOf(message) != null && mounted) setState(() {});
      })
      ..onInteractionChanged = ((before, after) => _playEffect(effectForNewReaction(before, after)));
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openChat.set(widget.chatId));
    if (widget.debugHistory == null) {
      unawaited(_load());
      // A premium gift this person sent that this device has not shown yet plays over the chat, after the page slides in.
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (mounted) unawaited(playArrivedGift(context, ref, widget.chatId));
      });
    }
  }

  Future<void> _load() async {
    await _history.loadInitial();
    if (widget.initialMessageId != null) await _jumpTo(widget.initialMessageId!);
    await _refreshPinned();
    await _loadReplyMarkup();
  }

  Future<void> _loadReplyMarkup() async {
    final chat = _account.chats[widget.chatId];
    if (chat == null || chat.replyMarkupMessageId == 0 || _account.replyMarkupMessages.containsKey(chat.id)) return;
    try {
      td.Message message;
      try {
        message = await _account.send<td.Message>(td.GetMessageLocally(chatId: chat.id, messageId: chat.replyMarkupMessageId));
      } on TdException {
        message = await _account.send<td.Message>(td.GetMessage(chatId: chat.id, messageId: chat.replyMarkupMessageId));
      }
      _account.replyMarkupMessages[chat.id] = message;
      if (mounted) setState(() {});
    } on TdException catch (error) {
      debugPrint('reply markup unavailable: $error');
    }
  }

  void _insertText(String text) => _composerKey.currentState?.setText(text);

  Future<void> _sendKeyboardText(td.Chat chat, td.Message markupMessage, String text) async {
    // In groups the answer replies to the keyboard message so the bot knows which keyboard was used.
    final replyId = _account.isGroup(chat) ? markupMessage.id : null;
    await guard(context, () => _account.sendText(chat.id, text, replyToId: replyId));
    unawaited(_scrollToBottom());
  }

  /// Private chats always; groups and channels need pin rights (the server has the final say).
  bool _canUnpinAll(td.Chat chat) => _account.privateUser(chat) != null || _account.isAdmin(chat) || chat.permissions.canPinMessages;

  Future<void> _refreshPinned() async {
    final pinned = await _account.pinnedMessage(widget.chatId);
    if (mounted) setState(() => _pinned = pinned);
  }

  /// Party mode (party_mode.dart) runs in groups while the newest party message is a recent start.
  bool _partyOn(td.Chat chat) => _account.isGroup(chat) && !_account.isChannel(chat) && isPartyActive(_history.messages, DateTime.now());

  void _playEffect(ScreenEffect? effect) {
    if (effect == null || ref.read(powerSavingProvider)) return;
    _effectsKey.currentState?.play(effect);
  }

  void _onHistory() {
    if (!mounted) return;
    setState(() {});
  }

  void _onScroll() {
    final position = _scroll.position;
    if (position.extentAfter < 600) unawaited(_history.loadOlder());
    if (position.pixels < 200 && _history.hasNewer) unawaited(_history.loadNewer());
    final show = position.pixels > 600 || _history.hasNewer;
    if (show != _showScrollDown) setState(() => _showScrollDown = show);
  }

  @override
  void dispose() {
    if (widget.topicId != null && _account.activeTopics[widget.chatId] == widget.topicId) {
      _account.activeTopics.remove(widget.chatId);
    }
    if (widget.threadId != null && _account.activeThreads[widget.chatId] == widget.threadId) {
      _account.activeThreads.remove(widget.chatId);
    }
    _openChat.close(widget.chatId);
    _history
      ..removeListener(_onHistory)
      ..dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _jumpTo(int messageId) async {
    final found = await _history.jumpTo(messageId);
    if (!mounted) return;
    if (!found) {
      showToast(context, context.t('message_not_found'));
      return;
    }
    setState(() => _highlighted = messageId);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await _scrollUntilBuilt(messageId);
    Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _highlighted = null);
    });
  }

  /// Bubbles differ wildly in height, so an off-screen message has no known offset: page toward it
  /// until the lazy list builds it, then centre it.
  Future<void> _scrollUntilBuilt(int messageId) async {
    final messages = _history.messages;
    var index = _history.indexOf(messageId);
    if (index < 0) return;
    // Only the newest message of an album is built; the others collapse into its grid.
    final albumId = messages[index].mediaAlbumId;
    while (albumId != 0 && index > 0 && messages[index - 1].mediaAlbumId == albumId) {
      index--;
    }
    final targetId = messages[index].id;
    for (var step = 0; step < _maxJumpPages && mounted && _scroll.hasClients; step++) {
      final target = _itemKeys[targetId]?.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(target, alignment: 0.5, duration: const Duration(milliseconds: 300));
        return;
      }
      // Reversed list: older messages (higher index) sit at larger offsets.
      final built = [for (var i = 0; i < messages.length; i++) if (_itemKeys[messages[i].id]?.currentContext != null) i];
      final towardOlder = built.isEmpty || index > built.last;
      final position = _scroll.position;
      final page = position.viewportDimension * 0.9 * (towardOlder ? 1 : -1);
      final next = (position.pixels + page).clamp(position.minScrollExtent, position.maxScrollExtent);
      if (next == position.pixels) return;
      _scroll.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  Future<void> _scrollToBottom() async {
    if (_history.hasNewer) await _history.jumpToLatest();
    if (_scroll.hasClients) await _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  void _toggleSelected(td.Message message) {
    setState(() {
      if (!_selected.remove(message.id)) _selected.add(message.id);
    });
  }

  List<td.Message> get _selectedMessages => _history.messages.where((m) => _selected.contains(m.id)).toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  // ------------------------------------------------------------------ message actions

  Future<void> _showMessageMenu(td.Message message) async {
    if (isServiceMessage(message)) return;
    HapticFeedback.selectionClick();
    final s = context.s;
    final chat = _account.chats[widget.chatId];
    if (chat == null) return;
    // A kept copy of a deleted message: Telegram no longer knows it, so only local actions apply.
    final deleted = _account.archive.isDeleted(message.chatId, message.id);
    final hasVersions = _account.archive.versionsOf(message.chatId, message.id).isNotEmpty;
    final marked = ref.read(markedMessagesProvider.notifier).isMarked(message.chatId, message.id);
    td.MessageProperties? props;
    var onProfile = false;
    if (message.content case td.MessageAudio(:final audio) when !deleted) onProfile = await isProfileAudio(_account, audio.audio.id);
    List<String> reactions = const ['👍', '❤', '🔥', '🥰', '👏', '😁', '🤔', '😢', '🎉', '🙏'];
    if (!deleted) {
      try {
        props = await _account.send<td.MessageProperties>(td.GetMessageProperties(chatId: message.chatId, messageId: message.id));
        final available = await _account.send<td.AvailableReactions>(
          td.GetMessageAvailableReactions(chatId: message.chatId, messageId: message.id, rowSize: 8),
        );
        final emojis = [...available.topReactions, ...available.popularReactions]
            .where((r) => !r.needsPremium)
            .map((r) => r.type)
            .whereType<td.ReactionTypeEmoji>()
            .map((r) => r.emoji)
            .toSet()
            .toList();
        if (emojis.isNotEmpty) reactions = emojis.take(12).toList();
      } on TdException catch (error) {
        debugPrint('message properties failed: $error');
      }
    }
    if (!mounted) return;
    final text = messageText(message);
    final failed = message.sendingState is td.MessageSendingStateFailed;
    final blockedFile = ref.read(settingsProvider).fileGuard.checkMessage(message, _account.myId) != null;
    final showReactions = !deleted && (chat.availableReactions is! td.ChatAvailableReactionsSome ||
        (chat.availableReactions as td.ChatAvailableReactionsSome).reactions.isNotEmpty);
    final items = deleted
        ? <_MenuEntry>[
            if (text.isNotEmpty) (Icons.copy_rounded, s.t('copy'), 'copy'),
            if (hasVersions) (Icons.history_rounded, s.t('edit_history'), 'history'),
            (Icons.delete_forever_rounded, s.t('remove_copy'), 'forget:destructive'),
          ]
        : <_MenuEntry>[
      if (failed) (Icons.refresh_rounded, s.t('retry'), 'retry'),
      if (props?.canBeReplied ?? true) (Icons.reply_rounded, s.t('reply'), 'reply'),
      if ((props?.canBeReplied ?? true) && text.length > 1) (Icons.format_quote_rounded, s.t('reply_quote'), 'quote'),
      if (text.isNotEmpty && (props?.canBeCopied ?? true)) (Icons.copy_rounded, s.t('copy'), 'copy'),
      if ((captionOf(message.content)?.entities.isNotEmpty ?? false) && (props?.canBeCopied ?? true))
        (Icons.format_bold_rounded, s.t('copy_markdown'), 'copy_markdown'),
      if (message.ephemeralContent != null) (Icons.auto_delete_outlined, s.t('ephemeral_delete'), 'ephemeral_delete'),
      if (text.isNotEmpty) (Icons.translate_rounded, s.t('translate'), 'translate'),
      if (text.length > 300) (Icons.summarize_rounded, s.t('ai_summarize'), 'summarize'),
      if (props?.canBeEdited ?? false) (Icons.edit_rounded, s.t('edit'), 'edit'),
      if ((props?.canEditMedia ?? false) && (message.content is td.MessagePhoto || message.content is td.MessageVideo))
        (Icons.photo_library_outlined, s.t('replace_media'), 'replace_media'),
      if ((props?.canEditMedia ?? false) && message.mediaAlbumId != 0 && _albumOf(message).length > 1)
        (Icons.dashboard_customize_outlined, s.t('edit_album'), 'edit_album'),
      if (hasVersions) (Icons.history_rounded, s.t('edit_history'), 'history'),
      (marked ? Icons.star_rounded : Icons.star_outline_rounded, s.t(marked ? 'unmark_message' : 'mark_message'), 'mark'),
      if (_account.isSavedMessages(chat)) (Icons.collections_bookmark_outlined, s.t('collection_add'), 'collection'),
      if (props?.canBePinned ?? false)
        (message.isPinned ? Icons.push_pin_outlined : Icons.push_pin_rounded, s.t(message.isPinned ? 'unpin' : 'pin'), 'pin'),
      if (props?.canBeForwarded ?? true) (Icons.forward_rounded, s.t('forward'), 'forward'),
      if (props?.canGetLink ?? false) (Icons.link_rounded, s.t('copy_link'), 'link'),
      if ((props?.canGetViewers ?? false) || (props?.canGetReadDate ?? false)) (Icons.done_all_rounded, s.t('seen'), 'seen'),
      if (message.content case td.MessagePoll(:final poll) when !poll.isClosed && (props?.canBeEdited ?? false))
        (Icons.stop_circle_outlined, s.t('stop_poll'), 'stop_poll'),
      if (message.content is td.MessageChecklist && (props?.canBeEdited ?? false)) (Icons.edit_note_rounded, s.t('checklist_edit'), 'edit_checklist'),
      if (message.content is td.MessageChecklist && (props?.canAddTasks ?? false)) (Icons.playlist_add_rounded, s.t('checklist_add_task'), 'add_tasks'),
      if (_account.isChannel(chat) && !message.isOutgoing && message.isChannelPost) (Icons.star_rounded, s.t('paid_reaction'), 'paid_reaction'),
      if (props?.canGetAuthor ?? false) (Icons.person_search_rounded, s.t('message_author'), 'author'),
      if (props?.canGetEmbeddingCode ?? false) (Icons.code_rounded, s.t('embed_code'), 'embed'),
      if (props?.canSetFactCheck ?? false) (Icons.fact_check_outlined, s.t('fact_check'), 'fact_check'),
      if (chat.id == repliesBotUserId && message.forwardInfo != null) (Icons.block_rounded, s.t('block_user'), 'block_replies'),
      if (!blockedFile && message.content is td.MessageAnimation) (Icons.gif_box_outlined, s.t('save_gif'), 'save_gif'),
      if (text.isNotEmpty) (Icons.share_rounded, s.t('share'), 'share'),
      if (!blockedFile && _isGalleryMedia(message) && (props?.canBeSaved ?? message.canBeSaved))
        (Icons.download_rounded, s.t('save_to_gallery'), 'save'),
      if (!blockedFile && (message.content is td.MessageDocument || message.content is td.MessageAudio))
        (Icons.file_download_outlined, s.t('download'), 'download'),
      if (message.content is td.MessageAudio)
        (onProfile ? Icons.playlist_remove_rounded : Icons.playlist_add_rounded, s.t(onProfile ? 'profile_audio_remove' : 'profile_audio_add'), 'profile_audio'),
      (Icons.check_circle_outline_rounded, s.t('select'), 'select'),
      if ((message.interactionInfo?.reactions?.reactions.isNotEmpty ?? false) && !_account.isChannel(chat))
        (Icons.favorite_border_rounded, s.t('reactions_who'), 'reactions_who'),
      if (props?.canReportChat ?? false) (Icons.flag_outlined, s.t('report'), 'report'),
      if (props?.canReportSupergroupSpam ?? false) (Icons.gavel_rounded, s.t('moderate_sender'), 'moderate'),
      if ((props?.canBeDeletedOnlyForSelf ?? true) || (props?.canBeDeletedForAllUsers ?? false))
        (Icons.delete_rounded, s.t('delete'), 'delete:destructive'),
    ];
    final String? action;
    if (isDesktop) {
      // Telegram Desktop style: a compact menu at the pointer instead of a bottom sheet.
      final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
      final at = overlay.globalToLocal(_lastPointer);
      action = await showMenu<String>(
        context: context,
        position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
        constraints: const BoxConstraints(minWidth: 220, maxWidth: 340),
        items: [
          // A Row, not a ListView: popup menus measure intrinsic widths, which viewports can't report.
          if (showReactions)
            PopupMenuItem<String>(
              enabled: false,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Builder(
                builder: (context) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final emoji in reactions.take(7))
                      InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => Navigator.pop(context, 'react:$emoji'),
                        // Opaque color: a disabled menu item would otherwise fade the emoji.
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Text(emoji, style: TextStyle(fontSize: 22, color: Theme.of(context).colorScheme.onSurface)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          for (final (icon, label, value) in items)
            PopupMenuItem<String>(
              value: value,
              height: 40,
              child: _menuRow(context, icon, label, destructive: value.endsWith(':destructive')),
            ),
        ],
      );
    } else {
      // Telegram on phones: reactions and a floating card next to the touched message.
      action = await showMessageContextMenu(
        context: context,
        anchor: _lastPointer,
        alignEnd: message.isOutgoing,
        items: items,
        reactions: showReactions ? reactions : const [],
      );
    }
    if (action == null || !mounted) return;
    await _runAction(action.replaceFirst(':destructive', ''), message, props);
  }

  /// Menu entry icon, optionally followed by its label (desktop popup rows).
  Widget _menuRow(BuildContext context, IconData icon, String? label, {bool destructive = false}) {
    final color = destructive ? Theme.of(context).colorScheme.error : Theme.of(context).listTileTheme.iconColor;
    if (label == null) return Icon(icon, color: color);
    return Row(children: [Icon(icon, size: 20, color: color), const SizedBox(width: 14), _menuLabel(context, label, destructive: destructive)]);
  }

  Widget _menuLabel(BuildContext context, String label, {bool destructive = false}) =>
      Text(label, style: TextStyle(color: destructive ? Theme.of(context).colorScheme.error : null));

  /// Actions picked in the media viewer, run here once it has closed.
  Future<void> _runFromViewer(String action, td.Message message) async {
    if (action == 'show_in_chat') return _jumpTo(message.id);
    td.MessageProperties? props;
    try {
      props = await _account.send<td.MessageProperties>(td.GetMessageProperties(chatId: message.chatId, messageId: message.id));
    } on TdException catch (error) {
      debugPrint('message properties failed: $error');
    }
    if (mounted) await _runAction(action, message, props);
  }

  Future<void> _runAction(String action, td.Message message, td.MessageProperties? props) async {
    final s = context.s;
    final settings = ref.read(settingsProvider);
    if (action.startsWith('react:')) {
      await guard(context, () => _account.toggleReaction(message, action.substring(6)));
      return;
    }
    switch (action) {
      case 'retry':
        await guard(context, () => _account.resend(message));
      case 'quote':
        final quote = await pickReplyQuote(context, _account, message);
        if (quote == null || !mounted) return;
        pendingReplyQuotes[message.id] = quote;
        setState(() {
          _editing = null;
          _replyTo = message;
        });
      case 'reply':
        pendingReplyQuotes.remove(message.id);
        setState(() {
          _editing = null;
          _replyTo = message;
        });
      case 'copy':
        if (await _blockLoginCodeShare([message]) || !mounted) return;
        await Clipboard.setData(ClipboardData(text: messageText(message)));
        if (mounted) showToast(context, s.t('copied'));
      case 'copy_markdown':
        if (await _blockLoginCodeShare([message]) || !mounted) return;
        final formatted = captionOf(message.content);
        if (formatted == null) return;
        await Clipboard.setData(ClipboardData(text: markdownOf(formatted)));
        if (mounted) showToast(context, s.t('copied'));
      case 'ephemeral_delete':
        await guard(context, () => _account.send<td.Ok>(td.DeleteMessageEphemeralContent(chatId: message.chatId, messageId: message.id)));
      case 'translate':
        final translations = ref.read(translationsProvider.notifier);
        if (ref.read(translationsProvider).containsKey(message.id)) {
          translations.set(message.id, null);
          return;
        }
        final translated = await guard(context, () => _account.translateMessage(message, settings.translateTo));
        if (translated != null) translations.set(message.id, translated);
      case 'summarize':
        final summary = await guard(context, () => _account.summarize(message, settings.translateTo));
        if (summary != null && mounted) {
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: Row(children: [const Icon(Icons.auto_awesome_rounded), const SizedBox(width: 8), Text(s.t('ai_summary'))]),
              content: SingleChildScrollView(child: SelectableText(summary)),
              actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(s.t('ok')))],
            ),
          );
        }
      case 'edit':
        setState(() {
          _replyTo = null;
          _editing = message;
        });
      case 'pin':
        await guard(context, () => _account.setPinned(message, !message.isPinned));
        await _refreshPinned();
      case 'forward':
        await _forward(_albumOf(message));
      case 'edit_album':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AlbumEditorScreen(album: _albumOf(message))));
      case 'collection':
        await pickCollections(context, ref, [for (final m in _albumOf(message)) m.id]);
      case 'link':
        final link = await guard(context, () => _account.messageLink(message));
        if (link != null) {
          await Clipboard.setData(ClipboardData(text: link));
          if (mounted) showToast(context, s.t('link_copied'));
        }
      case 'share':
        await SharePlus.instance.share(ShareParams(text: messageText(message)));
      case 'select':
        _toggleSelected(message);
      case 'save':
        for (final item in _albumOf(message).where(_isGalleryMedia)) {
          final file = mediaFileOf(item);
          if (file == null || !mounted) continue;
          await saveMediaToGallery(context, ref, file, isVideo: item.content is! td.MessagePhoto);
        }
      case 'download':
        final file = mediaFileOf(message);
        if (file != null) {
          await guard(context, () => _account.addToDownloads(message, file.id, priority: 32));
          if (mounted) showToast(context, s.t('download_started'));
        }
      case 'delete':
        await _delete(_albumOf(message), canRevoke: props?.canBeDeletedForAllUsers ?? false, onlySelf: props?.canBeDeletedOnlyForSelf ?? true);
      case 'history':
        await showEditHistory(context, _account, message);
      case 'mark':
        final marks = ref.read(markedMessagesProvider.notifier);
        final wasMarked = marks.isMarked(message.chatId, message.id);
        marks.toggle(message.chatId, message.id);
        if (mounted) showToast(context, s.t(wasMarked ? 'unmarked' : 'marked'));
      case 'forget':
        _history.dismissDeleted(message.id);
      case 'seen':
        if (props != null) await showMessageSeen(context, _account, message, props);
      case 'replace_media':
        final picked = await ImagePicker().pickMedia();
        if (picked == null || !mounted) return;
        final isVideo = (picked.mimeType ?? '').startsWith('video') || RegExp(r'\.(mp4|mov|mkv|webm|3gp)$', caseSensitive: false).hasMatch(picked.path);
        await guard(context, () => _account.replaceMedia(message, picked.path, isVideo: isVideo, caption: captionOf(message.content)?.text ?? ''));
      case 'stop_poll':
        if (await confirm(context, title: s.t('stop_poll_confirm'), confirmLabel: s.t('stop_poll'))) {
          if (mounted) await guard(context, () => _account.stopPoll(message));
        }
      case 'save_gif':
        if (message.content case td.MessageAnimation(:final animation)) {
          final saved = await guard(context, () async {
            await _account.saveGif(animation);
            return true;
          });
          if (saved == true && mounted) showToast(context, s.t('gif_saved'));
        }
      case 'reactions_who':
        await showAddedReactions(context, _account, message, props: props);
      case 'profile_audio':
        if (message.content case td.MessageAudio(:final audio)) {
          final onProfile = await isProfileAudio(_account, audio.audio.id);
          if (mounted) await toggleProfileAudio(context, _account, audio, onProfile: onProfile);
        }
      case 'edit_checklist' || 'add_tasks':
        if (message.content case td.MessageChecklist(:final list)) {
          await (action == 'edit_checklist' ? editChecklist : addChecklistTask)(context, _account, message, list);
        }
      case 'paid_reaction':
        await sendPaidReaction(context, _account, message);
      case 'author':
        await showMessageAuthor(context, _account, message);
      case 'embed':
        await copyEmbedCode(context, _account, message);
      case 'fact_check':
        await editFactCheck(context, _account, message);
      case 'block_replies':
        await blockFromReplies(context, _account, message);
      case 'moderate':
        await moderateSender(context, _account, message);
      case 'report':
        await reportChat(context, _account, message.chatId, messageIds: _albumOf(message).map((m) => m.id).toList());
    }
  }

  static bool _isGalleryMedia(td.Message m) =>
      m.content is td.MessagePhoto || m.content is td.MessageVideo || m.content is td.MessageAnimation || m.content is td.MessageVideoNote;

  /// The message plus the rest of its media album, oldest first.
  List<td.Message> _albumOf(td.Message message) {
    if (message.mediaAlbumId == 0) return [message];
    return _history.messages.where((m) => m.mediaAlbumId == message.mediaAlbumId).toList()..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Messages from Telegram's service account carry login codes; passing one on hands over the account.
  bool _isLoginCodeSource(td.Message message) => switch (message.senderId) {
        td.MessageSenderUser(:final userId) => userId == telegramServiceUserId,
        _ => false,
      };

  Future<bool> _blockLoginCodeShare(Iterable<td.Message> messages) async {
    if (!messages.any(_isLoginCodeSource)) return false;
    await confirmRiskyLink(context, context.t('login_code_chat'), const LinkRisk(LinkRiskLevel.blocked, 'link_risk_login_code'));
    return true;
  }

  Future<void> _forward(List<td.Message> messages) async {
    if (await _blockLoginCodeShare(messages) || !mounted) return;
    final single = messages.length == 1 && messages.first.content is td.MessageText ? messageText(messages.first) : null;
    final request = await Navigator.of(context).push<ForwardRequest>(MaterialPageRoute(
      builder: (_) => ForwardPickerScreen(
        multiple: true,
        hasCaption: messages.any((m) => captionOf(m.content)?.text.isNotEmpty ?? false),
        editableText: single,
      ),
    ));
    if (request == null || !mounted) return;
    final ids = messages.map((m) => m.id).toList();
    await guard(context, () async {
      for (final target in request.chatIds) {
        final edited = request.editedText;
        if (edited != null) {
          await _account.sendText(target, edited);
        } else {
          await _account.forward(widget.chatId, ids, target, hideSender: request.hideSender, removeCaption: request.removeCaption);
        }
      }
    });
    if (!mounted) return;
    setState(_selected.clear);
    showToast(context, context.t('forwarded'));
  }

  /// Deletes from the menu or the selection bar: when Telegram allows both, the user picks "only for me" or
  /// "for both sides" (everyone in groups) with separate buttons instead of a checkbox that is easy to miss.
  Future<void> _delete(List<td.Message> messages, {required bool canRevoke, required bool onlySelf}) async {
    final s = context.s;
    final chat = _account.chats[widget.chatId]!;
    final peer = _account.privateUser(chat);
    final error = Theme.of(context).colorScheme.error;
    final bothLabel = peer != null ? s.t('delete_for_both', {'name': peer.firstName}) : s.t('delete_for_everyone');
    Widget choice(String label, bool revoke, {bool strong = false}) => SizedBox(
          width: double.infinity,
          child: strong
              ? FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: error, foregroundColor: Theme.of(context).colorScheme.onError),
                  onPressed: () => Navigator.pop(context, revoke),
                  child: Text(label, textAlign: TextAlign.center),
                )
              : OutlinedButton(
                  style: OutlinedButton.styleFrom(foregroundColor: error),
                  onPressed: () => Navigator.pop(context, revoke),
                  child: Text(label, textAlign: TextAlign.center),
                ),
        );
    final revoke = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.count('delete_messages', messages.length)),
        content: Text(s.t(canRevoke && onlySelf && peer != null ? 'delete_choose_hint' : 'delete_messages_confirm')),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          if (canRevoke) choice(onlySelf ? bothLabel : s.t('delete'), true, strong: true),
          if (onlySelf) choice(canRevoke ? s.t('delete_for_me') : s.t('delete'), false, strong: !canRevoke),
          SizedBox(width: double.infinity, child: TextButton(onPressed: () => Navigator.pop(context), child: Text(s.t('cancel')))),
        ],
      ),
    );
    if (revoke == null || !mounted) return;
    await guard(context, () => _account.deleteMessages(widget.chatId, messages.map((m) => m.id).toList(), revoke: revoke));
    if (mounted) setState(_selected.clear);
  }

  /// Delete rights of the selected messages: both sides only when every one of them allows it.
  Future<void> _deleteSelected(List<td.Message> messages) async {
    var canRevoke = true;
    var onlySelf = true;
    for (final message in messages) {
      try {
        final props = await _account.send<td.MessageProperties>(td.GetMessageProperties(chatId: message.chatId, messageId: message.id));
        canRevoke &= props.canBeDeletedForAllUsers;
        onlySelf &= props.canBeDeletedOnlyForSelf;
      } on TdException catch (error) {
        // A kept copy of a message deleted by someone else: Telegram no longer knows it.
        debugPrint('message properties failed: $error');
        canRevoke = false;
      }
    }
    if (mounted) await _delete(messages, canRevoke: canRevoke, onlySelf: onlySelf || !canRevoke);
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatProvider(widget.chatId));
    ref.listen(settingsProvider.select((s) => s.ghostMode), (_, ghost) => _history.ghostMode = ghost);
    final s = context.s;
    if (chat == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
    }
    final selecting = _selected.isNotEmpty;
    final markupMessage = _account.replyMarkupMessages[chat.id];
    if (markupMessage?.id != _seenMarkupId) {
      // A new keyboard from the bot is shown again even if the previous one was hidden.
      _seenMarkupId = markupMessage?.id;
      _replyKeyboardHidden = false;
    }
    final replyKeyboard = switch (markupMessage?.replyMarkup) {
      final td.ReplyMarkupShowKeyboard keyboard when keyboard.rows.isNotEmpty => keyboard,
      _ => null,
    };
    final showStart = _history.initialized && _history.messages.isEmpty && _account.isBot(_account.privateUser(chat));
    // Phones: the header is pills floating over the chat, so the chat runs under them up to the status bar.
    final floating = !selecting && _floatingHeader;
    final headerInset = floating ? MediaQuery.paddingOf(context).top + _floatingBarHeight : 0.0;
    final party = _partyOn(chat);
    final topBars = [
      const PlaybackBar(),
      if (chat.videoChat.groupCallId != 0) VideoChatBar(chat: chat),
      if (chat.actionBar != null && !selecting) ChatActionBarView(chat: chat),
      if (chat.businessBotManageBar != null && !selecting) BusinessBotBar(chat: chat),
      if (_pinned != null)
        _PinnedBar(message: _pinned!, floating: floating, onTap: () => _jumpTo(_pinned!.id), onClose: () => setState(() => _pinned = null)),
    ];
    return MessageActionScope(
      run: _runFromViewer,
      child: PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selecting) setState(_selected.clear);
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _onEscape},
        child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) => _lastPointer = event.position,
        child: Scaffold(
        // Behind the floating header pills: the wallpaper's base color, so they read as floating over the chat.
        backgroundColor: context.chatColors.chatBackground,
        extendBodyBehindAppBar: floating,
        appBar: selecting ? _selectionBar(s) : _chatBar(chat, s),
        body: ChatBackground(
          chatId: chat.id,
          child: Column(
          children: [
            if (!floating) ...topBars,
            Expanded(
                child: Stack(
                  children: [
                    // shortcut: the extra inset assumes a one-line pinned bar; other top bars may cover the oldest message.
                    if (party) Positioned.fill(child: PartyBackdrop(tint: _partyTint)),
                    _messageList(chat, topInset: headerInset + (floating && _pinned != null ? 60 : 0)),
                    ScreenEffectsOverlay(key: _effectsKey),
                    if (party && !selecting)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 12,
                        child: Center(
                          child: PartyBar(
                            tint: _partyTint,
                            onBurst: (emoji) => guard(context, () => _account.sendText(chat.id, emoji)),
                            onTint: (color) => setState(() => _partyTint = color),
                            onEnd: () => guard(context, () => _account.sendText(chat.id, partyEndText(s))),
                          ),
                        ),
                      ),
                    if (floating) Positioned(top: headerInset, left: 0, right: 0, child: Column(mainAxisSize: MainAxisSize.min, children: topBars)),
                    if (replyKeyboard != null && !selecting)
                      Positioned(
                        left: 12,
                        bottom: 12,
                        child: FloatingActionButton.small(
                          heroTag: 'bot_keyboard',
                          tooltip: s.t('bot_keyboard'),
                          backgroundColor: Theme.of(context).colorScheme.surface,
                          foregroundColor: Theme.of(context).colorScheme.primary,
                          onPressed: () => setState(() => _replyKeyboardHidden = !_replyKeyboardHidden),
                          child: Icon(_replyKeyboardHidden ? Icons.keyboard_rounded : Icons.keyboard_hide_rounded),
                        ),
                      ),
                    if (_showScrollDown)
                      Positioned(
                        right: 12,
                        bottom: 12,
                        child: FloatingActionButton.small(
                          heroTag: 'scroll_down',
                          backgroundColor: Theme.of(context).colorScheme.surface,
                          foregroundColor: Theme.of(context).hintColor,
                          onPressed: _scrollToBottom,
                          child: Badge(
                            isLabelVisible: _account.unreadFor(chat) > 0,
                            label: Text(formatCount(_account.unreadFor(chat))),
                            child: const Icon(Icons.keyboard_arrow_down_rounded),
                          ),
                        ),
                      ),
                  ],
                ),
            ),
            if (!selecting && replyKeyboard != null && markupMessage != null && !_replyKeyboardHidden)
              ReplyKeyboardPanel(
                chat: chat,
                markupMessage: markupMessage,
                keyboard: replyKeyboard,
                onSendText: (text) => _sendKeyboardText(chat, markupMessage, text),
                onHide: () => setState(() => _replyKeyboardHidden = true),
              ),
            if (!selecting && showStart)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => guard(context, () => _account.startBot(_account.privateUser(chat)!.id, chat.id)),
                    child: Text(s.t('bot_start')),
                  ),
                ),
              )
            else if (!selecting) ...[
              PendingBotMessageBar(account: _account, chatId: chat.id),
              Composer(
                key: _composerKey,
                chat: chat,
                replyTo: _replyTo,
                editing: _editing,
                onCancelReply: () => setState(() => _replyTo = null),
                onCancelEdit: () => setState(() => _editing = null),
                onSent: () => unawaited(_scrollToBottom()),
              ),
            ],
          ],
          ),
        ),
      ),
      ),
      ),
      ),
    );
  }

  /// Esc peels one layer at a time: selection, edit, reply, then the chat itself.
  void _onEscape() {
    if (_selected.isNotEmpty) {
      setState(_selected.clear);
    } else if (_editing != null) {
      setState(() => _editing = null);
    } else if (_replyTo != null) {
      setState(() => _replyTo = null);
    } else {
      closeChat(context);
    }
  }

  PreferredSizeWidget _chatBar(td.Chat chat, Strings s) {
    final account = _account;
    final action = chatActionText(chat, account, s);
    final subtitle = widget.topicName != null ? chatTitle(chat, account, s) : (action ?? chatSubtitle(chat, account, s));
    // Accent bars (phones, dark mode) get the branded gradient bar; desktop's light bars stay classic.
    if (_floatingHeader) return _brandBar(chat, s, action, subtitle);
    return AppBar(
      // No back button when the chat is the split-view pane's root page.
      titleSpacing: Navigator.canPop(context) ? 0 : 12,
      title: InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChatInfoScreen(chatId: chat.id))),
        child: Row(
          children: [
            ChatAvatar(chatId: chat.id, size: 40, showOnline: false),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(widget.topicName ?? chatTitle(chat, account, s), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
                    ),
                    if (widget.topicName == null) NameBadges(chat: chat, size: 17),
                  ]),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        // Typing/recording status stands out: bright green on accent bars, the accent on light bars.
                        color: action == null
                            ? context.onAppBarMuted
                            : (context.onAppBar == Colors.white ? Colors.lightGreenAccent : Theme.of(context).colorScheme.primary),
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (_callableUser(chat) case final user?)
          _callButton(user, s),
        _chatMenu(chat, s),
      ],
    );
  }

  /// Telegram shows call buttons for people (not bots or Saved Messages).
  td.User? _callableUser(td.Chat chat) {
    final user = _account.privateUser(chat);
    if (user == null || _account.isBot(user) || _account.isSavedMessages(chat)) return null;
    return user;
  }

  /// Phones (accent or dark bars) get the floating pill header; desktop's light bars stay classic.
  bool get _floatingHeader => context.onAppBar == Colors.white;

  /// Status bar icons follow the chat under them; the navigation bar takes the chat's color instead of black.
  SystemUiOverlayStyle _chatBarsStyle() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: context.chatColors.chatBackground,
      systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    );
  }

  /// Phone header as in aka: three pills floating over the chat, back · avatar with name and status · call and menu.
  PreferredSizeWidget _brandBar(td.Chat chat, Strings s, String? action, String subtitle) {
    final account = _account;
    final user = _callableUser(chat);
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    // Each pill sits in the same polished gold frame as the composer (the UZARO look).
    Widget pill(Widget child) => DecoratedBox(
          decoration: BoxDecoration(
            gradient: goldMetal,
            borderRadius: BorderRadius.circular(24 + goldRim),
            boxShadow: [BoxShadow(color: brandGold.withValues(alpha: 0.3), blurRadius: 8)],
          ),
          child: Padding(
            padding: const EdgeInsets.all(goldRim),
            // No BackdropFilter: three blurs over the scrolling chat re-rendered every frame and made cheap phones
            // stutter, while a 0.9-opaque pill showed almost none of it.
            child: Material(
              color: theme.colorScheme.surface.withValues(alpha: 0.96),
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(height: 46, child: child),
            ),
          ),
        );
    return PreferredSize(
      preferredSize: const Size.fromHeight(_floatingBarHeight),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: _chatBarsStyle(),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
            child: IconTheme(
              data: IconThemeData(color: ink),
              child: Row(
                children: [
                  if (Navigator.canPop(context)) ...[
                    pill(IconButton(
                      icon: const Icon(Icons.arrow_back_rounded),
                      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                      onPressed: () => Navigator.maybePop(context),
                    )),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: pill(InkWell(
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChatInfoScreen(chatId: chat.id))),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6, 0, 14, 0),
                        child: Row(
                          children: [
                            ChatAvatar(chatId: chat.id, size: 36, showOnline: false),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    Flexible(
                                      child: Text(
                                        widget.topicName ?? chatTitle(chat, account, s),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ink, height: 1.2),
                                      ),
                                    ),
                                    if (widget.topicName == null) NameBadges(chat: chat, size: 16),
                                  ]),
                                  if (subtitle.isNotEmpty)
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      // Typing/recording status stands out in the accent color.
                                      style: TextStyle(fontSize: 12.5, color: action == null ? ink.withValues(alpha: 0.6) : theme.colorScheme.primary, height: 1.2),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    )),
                  ),
                  const SizedBox(width: 8),
                  pill(Row(mainAxisSize: MainAxisSize.min, children: [
                    if (user != null) _callButton(user, s),
                    _chatMenu(chat, s),
                  ])),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Chat ⋮ menu with icons, following aka: mute, video call, search, marks, first message, wallpaper, clear, delete.
  Widget _chatMenu(td.Chat chat, Strings s) {
    final account = _account;
    final muted = account.isMuted(chat);
    final user = _callableUser(chat);
    final error = Theme.of(context).colorScheme.error;
    PopupMenuItem<String> item(String value, IconData icon, String label, {Color? color, bool chevron = false}) => PopupMenuItem(
          value: value,
          child: Row(
            children: [
              Icon(icon, size: 22, color: color ?? Theme.of(context).hintColor),
              const SizedBox(width: 16),
              Expanded(child: Text(label, style: TextStyle(color: color))),
              if (chevron) Icon(Icons.chevron_right_rounded, size: 20, color: Theme.of(context).hintColor),
            ],
          ),
        );
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (value) => _onMenu(value, chat, s),
      itemBuilder: (context) => [
        item('mute', muted ? Icons.volume_up_rounded : Icons.volume_off_rounded, s.t(muted ? 'unmute' : 'mute'), chevron: !muted),
        const PopupMenuDivider(),
        if (user != null) item('video', Icons.videocam_outlined, s.t('video_call')),
        if (chat.videoChat.groupCallId == 0 && canManageVideoChats(account, chat)) item('video_chat', Icons.graphic_eq_rounded, s.t('video_chat_start')),
        item('search', Icons.search_rounded, s.t('search')),
        if (account.isSavedMessages(chat)) item('saved_topics', Icons.folder_shared_outlined, s.t('saved_by_chat')),
        if (account.isSavedMessages(chat)) item('collections', Icons.collections_bookmark_outlined, s.t('collections')),
        item('marked', Icons.star_outline_rounded, s.t('find_marked')),
        item('first', Icons.vertical_align_top_rounded, s.t('go_to_first')),
        item('date', Icons.calendar_month_rounded, s.t('go_to_date')),
        item('calendar', Icons.photo_library_outlined, s.t('media_calendar')),
        if (account.isGroup(chat)) item('live_locations', Icons.share_location_rounded, s.t('live_locations')),
        item('local_note', Icons.sticky_note_2_outlined, s.t('local_note')),
        if (!account.isChannel(chat) && !account.isSavedMessages(chat)) item('import', Icons.move_to_inbox_rounded, s.t('import_history')),
        item('silent', chat.defaultDisableNotification ? Icons.notifications_active_outlined : Icons.notifications_paused_outlined,
            s.t(chat.defaultDisableNotification ? 'silent_default_off' : 'silent_default_on')),
        if (_pinned != null && _canUnpinAll(chat)) item('unpin_all', Icons.push_pin_outlined, s.t('unpin_all')),
        if (chat.hasScheduledMessages) item('scheduled', Icons.schedule_rounded, s.t('scheduled_messages')),
        if (account.isGroup(chat) && !account.isChannel(chat))
          item('party', Icons.celebration_rounded, s.t(_partyOn(chat) ? 'party_end' : 'party_mode')),
        item('wallpaper', Icons.wallpaper_rounded, s.t('chat_background')),
        item('clear', Icons.cleaning_services_rounded, s.t('clear_history')),
        item('delete', Icons.delete_outline_rounded, s.t(account.privateUser(chat) != null ? 'delete_chat' : 'leave'), color: error),
      ],
    );
  }

  Future<void> _onMenu(String value, td.Chat chat, Strings s) async {
    final account = _account;
    switch (value) {
      case 'mute':
        if (account.isMuted(chat)) {
          await guard(context, () => account.setMuted(chat, 0));
        } else {
          final seconds = await _pickMuteDuration(s);
          if (seconds != null && mounted) await guard(context, () => account.setMuted(chat, seconds));
        }
      case 'video':
        final user = _callableUser(chat);
        if (user != null) await startTelegramCall(context, user.id, video: true);
      case 'video_chat':
        await startVideoChat(context, account, chat);
      case 'party':
        if (_partyOn(chat)) {
          await guard(context, () => account.sendText(chat.id, partyEndText(s)));
        } else if (await confirmPartyStart(context) && mounted) {
          await guard(context, () => account.sendText(chat.id, partyStartText(s)));
        }
      case 'search':
        final id = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => ChatSearchScreen(chatId: chat.id)));
        if (id != null && mounted) await _jumpTo(id);
      case 'marked':
        final id = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => MarkedMessagesScreen(chatId: chat.id)));
        if (id != null && mounted) await _jumpTo(id);
      case 'saved_topics':
        final id = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => const SavedTopicsScreen()));
        if (id != null && mounted) await _jumpTo(id);
      case 'collections':
        final id = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => const SavedCollectionsScreen()));
        if (id != null && mounted) await _jumpTo(id);
      case 'first':
        await _jumpToFirst(chat);
      case 'date':
        final now = DateTime.now();
        final day = await showDatePicker(context: context, firstDate: DateTime(2013, 8), lastDate: now, initialDate: now);
        if (day == null || !mounted) return;
        // End of the chosen day: Telegram returns the last message sent no later than this.
        final until = DateTime(day.year, day.month, day.day, 23, 59, 59).millisecondsSinceEpoch ~/ 1000;
        final found = await guard(context, () => account.send<td.Message>(td.GetChatMessageByDate(chatId: chat.id, date: until)));
        if (found != null && mounted) await _jumpTo(found.id);
      case 'local_note':
        await addLocalNote(context, account, chat.id);
      case 'import':
        await importChatHistory(context, account, chat.id);
      case 'live_locations':
        final id = await pickLiveLocation(context, account, chat.id);
        if (id != null && mounted) await _jumpTo(id);
      case 'calendar':
        final id = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => MediaCalendarScreen(chatId: chat.id)));
        if (id != null && mounted) await _jumpTo(id);
      case 'silent':
        await guard(
          context,
          () => account.send<td.Ok>(td.ToggleChatDefaultDisableNotification(chatId: chat.id, defaultDisableNotification: !chat.defaultDisableNotification)),
        );
      case 'unpin_all':
        final ok = await confirm(context, title: s.t('unpin_all'), destructive: true);
        if (!ok || !mounted) return;
        await guard(context, () => account.send<td.Ok>(td.UnpinAllChatMessages(chatId: chat.id)));
        await _refreshPinned();
      case 'scheduled':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ScheduledMessagesScreen(chatId: chat.id)));
      case 'wallpaper':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => WallpaperScreen(chatId: chat.id)));
      case 'clear':
        // Telegram can delete a date range only in private chats and basic groups.
        final byDate = (account.privateUser(chat) != null || account.basicGroupOf(chat) != null) &&
            await showModalBottomSheet<bool>(
                  context: context,
                  showDragHandle: true,
                  builder: (context) => SafeArea(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      ListTile(leading: const Icon(Icons.delete_sweep_rounded), title: Text(s.t('clear_history')), onTap: () => Navigator.pop(context, false)),
                      ListTile(leading: const Icon(Icons.date_range_rounded), title: Text(s.t('clear_by_date')), onTap: () => Navigator.pop(context, true)),
                    ]),
                  ),
                ) ==
                true;
        if (!mounted) return;
        if (byDate) {
          final now = DateTime.now();
          final range = await showDateRangePicker(
            context: context,
            firstDate: DateTime(2013, 8),
            lastDate: now,
            helpText: s.t('clear_by_date'),
            saveText: s.t('delete'),
          );
          if (range == null || !mounted) return;
          final ok = await confirm(context, title: s.t('clear_by_date'), message: s.t('clear_history_confirm'), destructive: true);
          if (!ok || !mounted) return;
          await guard(context, () => account.send<td.Ok>(td.DeleteChatMessagesByDate(
                chatId: chat.id,
                minDate: range.start.millisecondsSinceEpoch ~/ 1000,
                maxDate: DateTime(range.end.year, range.end.month, range.end.day, 23, 59, 59).millisecondsSinceEpoch ~/ 1000,
                revoke: false,
              )));
          return;
        }
        final ok = await confirm(context, title: s.t('clear_history'), message: s.t('clear_history_confirm'), destructive: true);
        if (ok && mounted) await guard(context, () => account.clearHistory(chat));
      case 'delete':
        final ok = await confirm(
          context,
          title: s.t('delete_chat_confirm_title'),
          message: s.t('delete_chat_confirm', {'name': chatTitle(chat, account, s)}),
          destructive: true,
        );
        if (ok && mounted) {
          await guard(context, () => account.deleteChat(chat));
          if (mounted) closeChat(context);
        }
    }
  }

  /// Mute durations as in Telegram; null when dismissed.
  Future<int?> _pickMuteDuration(Strings s) => showModalBottomSheet<int>(
        context: context,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (seconds, key) in const [(3600, 'mute_1h'), (8 * 3600, 'mute_8h'), (2 * 86400, 'mute_2d'), (muteForever, 'mute_forever')])
                ListTile(
                  leading: Icon(seconds == muteForever ? Icons.notifications_off_rounded : Icons.timer_outlined),
                  title: Text(s.t(key)),
                  onTap: () => Navigator.pop(context, seconds),
                ),
            ],
          ),
        ),
      );

  /// Oldest message: history from message id 1 with one newer message included.
  Future<void> _jumpToFirst(td.Chat chat) async {
    final page = await guard(
      context,
      () => _account.send<td.Messages>(td.GetChatHistory(chatId: chat.id, fromMessageId: 1, offset: -1, limit: 1, onlyLocal: false)),
    );
    final first = page?.messages?.firstOrNull;
    if (first != null && mounted) await _jumpTo(first.id);
  }

  /// As in the official apps the phone icon rings at once (video is in the menu); a long press offers the SIM call too.
  Widget _callButton(td.User user, Strings s) => GestureDetector(
        onLongPress: () => showCallOptions(context, user),
        child: IconButton(icon: const Icon(Icons.call_rounded), tooltip: s.t('call'), onPressed: () => startTelegramCall(context, user.id)),
      );

  PreferredSizeWidget _selectionBar(Strings s) {
    final messages = _selectedMessages;
    return AppBar(
      leading: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(_selected.clear)),
      title: Text('${messages.length}'),
      actions: [
        IconButton(
          icon: const Icon(Icons.copy_rounded),
          onPressed: () async {
            final text = messages.map(messageText).where((t) => t.isNotEmpty).join('\n\n');
            await Clipboard.setData(ClipboardData(text: text));
            if (!mounted) return;
            setState(_selected.clear);
            showToast(context, s.t('copied'));
          },
        ),
        IconButton(icon: const Icon(Icons.forward_rounded), onPressed: () => _forward(messages)),
        IconButton(
          icon: const Icon(Icons.delete_rounded),
          onPressed: () => _deleteSelected(messages),
        ),
      ],
    );
  }

  Widget _messageList(td.Chat chat, {double topInset = 0}) {
    final messages = _history.messages;
    final s = context.s;
    if (!_history.initialized) return const Center(child: CircularProgressIndicator());
    if (messages.isEmpty) {
      if (_account.privateUser(chat) != null && !_account.isSavedMessages(chat) && _account.canSendMessages(chat) && !_account.isBot(_account.privateUser(chat))) {
        return Center(child: _EmptyChatCard(chatId: chat.id, onGreet: () => guard(context, () => _account.sendText(chat.id, '👋'))));
      }
      return Center(
        child: ServiceMessage(text: s.t(_account.isSavedMessages(chat) ? 'saved_empty' : 'no_messages')),
      );
    }
    final group = _account.isGroup(chat);
    final sponsoredSlots = _history.sponsored.isNotEmpty && !_history.hasNewer ? 1 : 0;
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: EdgeInsets.only(top: 8 + topInset, bottom: 8),
      itemCount: sponsoredSlots + messages.length + (_history.hasOlder ? 1 : 0),
      itemBuilder: (context, rawIndex) {
        // Telegram sponsored message goes after the newest ordinary message (bottom of a reversed list).
        if (rawIndex < sponsoredSlots) {
          final sponsored = _history.sponsored.first;
          return SponsoredBubble(key: ValueKey('ad_${sponsored.messageId}'), message: sponsored, history: _history);
        }
        final index = rawIndex - sponsoredSlots;
        if (index == messages.length) {
          // A chat shorter than the screen never scrolls, so the loader on screen asks for older itself.
          WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_history.loadOlder()));
          return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
        }
        final message = messages[index];
        // Media albums: the newest message of the run draws the whole grid, the others collapse.
        final albumId = message.mediaAlbumId;
        List<td.Message>? album;
        var olderIndex = index + 1;
        if (albumId != 0) {
          if (index > 0 && messages[index - 1].mediaAlbumId == albumId) return SizedBox.shrink(key: ValueKey('album_${message.id}'));
          var end = index;
          while (end + 1 < messages.length && messages[end + 1].mediaAlbumId == albumId) {
            end++;
          }
          if (end > index) {
            album = messages.sublist(index, end + 1).reversed.toList();
            olderIndex = end + 1;
            if (!message.isOutgoing) {
              _history.markViewed(album.map((m) => m.id));
            } else {
              for (final m in album) {
                if (m.unreadReactions.isNotEmpty) _history.markReactionsSeen(m.id);
              }
            }
          }
        }
        final older = olderIndex < messages.length ? messages[olderIndex] : null;
        final newer = index > 0 ? messages[index - 1] : null;
        if (!message.isOutgoing) {
          _history.markViewed([message.id]);
        } else if (message.unreadReactions.isNotEmpty) {
          // Someone reacted to my message: seeing it clears the chat's ❤ badge.
          _history.markReactionsSeen(message.id);
        }
        final newDay = older == null || !isSameDay(older.date, message.date);
        final sameSenderAsOlder = older != null && !newDay && _account.senderKey(older.senderId) == _account.senderKey(message.senderId) && !isServiceMessage(older);
        final sameSenderAsNewer = newer != null && isSameDay(newer.date, message.date) &&
            _account.senderKey(newer.senderId) == _account.senderKey(message.senderId) && !isServiceMessage(newer);
        final key = _itemKeys.putIfAbsent(message.id, GlobalKey.new);

        Widget item;
        final service = serviceMessageText(message, _account, s);
        if (service != null) {
          item = switch (message.content) {
            td.MessagePaymentSuccessful() => GestureDetector(onTap: () => showPaymentReceipt(context, _account, message), child: ServiceMessage(text: service)),
            td.MessageChatHasProtectedContentDisableRequested(isExpired: false) when !message.isOutgoing =>
              Column(children: [
                ServiceMessage(text: service),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (final approve in const [false, true])
                    TextButton(
                      onPressed: () => guard(
                        context,
                        () => _account.send<td.Ok>(td.ProcessChatHasProtectedContentDisableRequest(chatId: chat.id, requestMessageId: message.id, approve: approve)),
                      ),
                      child: Text(s.t(approve ? 'accept' : 'decline')),
                    ),
                ]),
              ]),
            // "Group upgraded": jump between the old basic group and its new supergroup, as Telegram does.
            td.MessageChatUpgradeTo(:final supergroupId) => GestureDetector(
                onTap: () async {
                  final chat = await guard(context, () async {
                    await _account.send<td.Supergroup>(td.GetSupergroup(supergroupId: supergroupId));
                    return _account.send<td.Chat>(td.CreateSupergroupChat(supergroupId: supergroupId, force: false));
                  });
                  if (chat != null && context.mounted) openChat(context, chat.id);
                },
                child: ServiceMessage(text: service),
              ),
            td.MessageChatUpgradeFrom(:final basicGroupId) => GestureDetector(
                onTap: () async {
                  final chat = await guard(context, () async {
                    await _account.send<td.BasicGroup>(td.GetBasicGroup(basicGroupId: basicGroupId));
                    return _account.send<td.Chat>(td.CreateBasicGroupChat(basicGroupId: basicGroupId, force: false));
                  });
                  if (chat != null && context.mounted) openChat(context, chat.id);
                },
                child: ServiceMessage(text: service),
              ),
            _ => ServiceMessage(text: service),
          };
        } else {
          item = MessageBubble(
            message: message.shown,
            chat: chat,
            showSender: group ? !sameSenderAsOlder : !sameSenderAsOlder,
            showTail: !sameSenderAsNewer,
            selected: _selected.contains(message.id) || _highlighted == message.id,
            onTap: () {
              if (_selected.isNotEmpty) {
                _toggleSelected(message);
              } else if (!isDesktop) {
                // Telegram on phones: a tap on the message or the empty space beside it opens the menu.
                unawaited(_showMessageMenu(message));
              }
            },
            onLongPress: () => _selected.isNotEmpty ? _toggleSelected(message) : _showMessageMenu(message),
            onReplyTap: _jumpTo,
            onInsertText: _insertText,
            album: album,
          );
          // Telegram: swipe a message left to reply (not while selecting, where you cannot write, or before it is sent).
          if (_selected.isEmpty && _account.canSendMessages(chat) && message.sendingState == null) {
            item = SwipeToReply(onReply: () => unawaited(_runAction('reply', message, null)), child: item);
          }
          if (message.isChannelPost) item = ViewMetricsReporter(account: _account, message: message, child: item);
        }
        return Column(
          key: key,
          children: [
            if (newDay) ServiceMessage(text: formatDayHeader(message.date, s)),
            if (_history.firstUnreadId == message.id)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(vertical: 6),
                padding: const EdgeInsets.symmetric(vertical: 4),
                color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.8),
                child: Text(s.t('unread_messages'), textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.primary)),
              ),
            item,
          ],
        );
      },
    );
  }
}

class _PinnedBar extends ConsumerWidget {
  const _PinnedBar({required this.message, required this.onTap, required this.onClose, this.floating = false});

  /// Under the floating header pills the bar is a rounded card too, not an edge-to-edge strip.
  final bool floating;
  final td.Message message;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider);
    final s = context.s;
    final primary = Theme.of(context).colorScheme.primary;
    final thumb = replyThumb(message.content);
    final preview = messagePreview(message, account, s);
    final bar = Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 1,
      shape: floating ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)) : null,
      clipBehavior: floating ? Clip.antiAlias : Clip.none,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          child: Row(
            children: [
              Container(width: 2, height: 34, color: primary),
              const SizedBox(width: 10),
              if (thumb != null) ...[thumb, const SizedBox(width: 8)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.t('pinned_message'), style: TextStyle(color: primary, fontWeight: FontWeight.w600, fontSize: 13.5)),
                    Text((thumb == null ? preview : withoutMediaEmoji(preview)).replaceAll('\n', ' '), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              IconButton(icon: const Icon(Icons.close_rounded, size: 20), onPressed: onClose),
            ],
          ),
        ),
      ),
    );
    return floating ? Padding(padding: const EdgeInsets.fromLTRB(8, 2, 8, 4), child: bar) : bar;
  }
}

/// First-message card for an empty private chat (Telegram's greeting prompt).
class _EmptyChatCard extends StatelessWidget {
  const _EmptyChatCard({required this.chatId, required this.onGreet});

  final int chatId;
  final VoidCallback onGreet;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Container(
      margin: const EdgeInsets.all(32),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(20)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(s.t('no_messages'), style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(s.t('empty_chat_hint'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 14)),
          const SizedBox(height: 12),
          // Telegram's greeting sticker when available, else the waving hand.
          GreetingStickerCard(
            chatId: chatId,
            fallback: InkWell(
              borderRadius: BorderRadius.circular(40),
              onTap: onGreet,
              child: const Padding(padding: EdgeInsets.all(8), child: Text('👋', style: TextStyle(fontSize: 56))),
            ),
          ),
        ],
      ),
    );
  }
}
