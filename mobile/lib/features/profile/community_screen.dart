import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../core/formatters.dart';
import '../../core/tdlib/td_client.dart';
import '../../l10n/strings.dart';
import '../../state/providers.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart';
import '../home/home_screen.dart';
import '../settings/privacy_screen.dart' show promptText;

/// Groups a supergroup or channel with other chats into a community (owner of the chat only).
Future<void> createCommunityFor(BuildContext context, TelegramAccount account, int chatId, String suggestedName) async {
  final s = context.s;
  final name = await promptText(context, title: s.t('community_create'), label: s.t('community_name'), initial: suggestedName);
  if (name == null || name.trim().isEmpty || !context.mounted) return;
  final created = await guard(context, () => account.send<td.CommunityId>(td.CreateCommunity(name: name.trim(), chatId: chatId, isChatHidden: false)));
  if (created == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CommunityScreen(communityId: created.id)));
}

/// The rights the current user has in a community.
({bool owner, bool editChats, bool ban}) communityRights(td.Community? community) => switch (community?.status) {
      td.CommunityMemberStatusCreator() => (owner: true, editChats: true, ban: true),
      td.CommunityMemberStatusAdministrator(:final rights) => (owner: false, editChats: rights.canEditChatList, ban: rights.canBanMembers),
      _ => (owner: false, editChats: false, ban: false),
    };

/// Communities the user has joined (getJoinedCommunities).
class CommunitiesScreen extends ConsumerStatefulWidget {
  const CommunitiesScreen({super.key});

  @override
  ConsumerState<CommunitiesScreen> createState() => _CommunitiesScreenState();
}

class _CommunitiesScreenState extends ConsumerState<CommunitiesScreen> {
  late final TelegramAccount _account = ref.read(accountProvider);
  List<int>? _ids;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final found = await guard(context, () => _account.send<td.Communities>(const td.GetJoinedCommunities()));
    if (mounted) setState(() => _ids = found?.communityIds ?? const []);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final ids = _ids;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('communities'))),
      body: ids == null
          ? const Center(child: CircularProgressIndicator())
          : ids.isEmpty
              ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(s.t('communities_empty'), textAlign: TextAlign.center)))
              : ListView(children: [
                  for (final id in ids)
                    ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.hub_rounded)),
                      title: Text(_account.communities[id]?.name ?? '…'),
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CommunityScreen(communityId: id)));
                        if (mounted) await _load();
                      },
                    ),
                ]),
    );
  }
}

/// A community: its chats, add-chat requests, bans, and for the owner the name, photo, permissions and deletion.
class CommunityScreen extends ConsumerStatefulWidget {
  const CommunityScreen({super.key, required this.communityId});

  final int communityId;

  @override
  ConsumerState<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends ConsumerState<CommunityScreen> {
  late final TelegramAccount _account = ref.read(accountProvider);
  td.CommunityFullInfo? _full;

  int get _id => widget.communityId;

  @override
  void initState() {
    super.initState();
    _account.communitiesRevision.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    _account.communitiesRevision.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final full = await guard(context, () => _account.send<td.CommunityFullInfo>(td.GetCommunityFullInfo(communityId: _id)));
    if (full != null && mounted) setState(() => _full = full);
  }

  Future<void> _rename(String current) async {
    final s = context.s;
    final name = await promptText(context, title: s.t('community_name'), label: s.t('title'), initial: current);
    if (name == null || name.trim().isEmpty || !mounted) return;
    await guard(context, () => _account.send<td.Ok>(td.SetCommunityName(communityId: _id, name: name.trim())));
  }

  Future<void> _photo({required bool remove}) async {
    td.InputChatPhoto? photo;
    if (!remove) {
      final path = await pickGalleryImage();
      if (path == null || !mounted) return;
      photo = td.InputChatPhotoStatic(photo: td.InputFileLocal(path: path));
    }
    await guard(context, () => _account.send<td.Ok>(td.SetCommunityPhoto(communityId: _id, photo: photo)));
    await _load();
  }

  Future<void> _delete(String name) async {
    final s = context.s;
    final ok = await confirm(context, title: s.t('community_delete'), message: s.t('community_delete_hint', {'name': name}), destructive: true);
    if (!ok || !mounted) return;
    final done = await guard(context, () async {
      await _account.send<td.Ok>(td.DeleteCommunity(communityId: _id));
      return true;
    });
    if (done == true && mounted) Navigator.pop(context);
  }

  /// Adds one of the user's own chats; without the right to edit the list Telegram turns it into a request.
  Future<void> _addChat() async {
    final s = context.s;
    final suitable = await guard(context, () => _account.send<td.Chats>(const td.GetSuitableCommunityChats()));
    if (suitable == null || !mounted) return;
    if (suitable.chatIds.isEmpty) return showToast(context, s.t('community_no_suitable_chats'));
    final chatId = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final id in suitable.chatIds)
            ListTile(
              leading: ChatAvatar(chatId: id, size: 40, showOnline: false),
              title: Text(_account.chats[id]?.title ?? ''),
              onTap: () => Navigator.pop(context, id),
            ),
        ]),
      ),
    );
    if (chatId == null || !mounted) return;
    final hidden = await confirm(context, title: s.t('community_hide_chat_q'), message: s.t('community_hide_chat_hint'), confirmLabel: s.t('community_hidden_chat'));
    if (!mounted) return;
    try {
      await _account.send<td.Ok>(td.AddCommunityChat(communityId: _id, chatId: chatId, isHidden: hidden));
      if (mounted) showToast(context, s.t('done'));
    } on TdException catch (error) {
      if (!mounted) return;
      // Members without the right get a request sent to the admins instead; that is the expected outcome.
      error.message == 'COMMUNITY_REQUEST_CREATED' ? showToast(context, s.t('community_request_sent')) : showError(context, error);
    }
    await _load();
  }

  Future<void> _removeChat(int chatId) async {
    final s = context.s;
    final ok = await confirm(context, title: s.t('community_remove_chat'), message: s.t('community_remove_chat_hint'), destructive: true);
    if (!ok || !mounted) return;
    await guard(context, () => _account.send<td.Ok>(td.RemoveCommunityChat(communityId: _id, chatId: chatId)));
    await _load();
  }

  /// Bans or unbans a user in every chat of the community, after showing which of their chats it touches.
  Future<void> _ban({required bool banned}) async {
    final s = context.s;
    final username = await promptText(context, title: s.t(banned ? 'community_ban' : 'community_unban'), label: s.t('username'));
    final name = username?.trim().replaceFirst('@', '');
    if (name == null || name.isEmpty || !mounted) return;
    final chat = await guard(context, () => _account.send<td.Chat>(td.SearchPublicChat(username: name)));
    if (chat == null || !mounted) return;
    final userId = switch (chat.type) {
      td.ChatTypePrivate(:final userId) => userId,
      _ => null,
    };
    if (userId == null) return showToast(context, s.t('community_not_user'));
    final member = td.MessageSenderUser(userId: userId);
    var message = s.t(banned ? 'community_ban_hint' : 'community_unban_hint');
    if (banned) {
      final chats = await guard(context, () => _account.send<td.CommunityMemberChats>(td.GetCommunityMemberChats(communityId: _id, memberId: member)));
      if (!mounted) return;
      if (chats != null && chats.ownedChatIds.isNotEmpty) {
        message = '$message\n\n${s.t('community_ban_owned', {'n': '${chats.ownedChatIds.length}'})}';
      }
    }
    final ok = await confirm(context, title: chat.title, message: message, destructive: banned);
    if (!ok || !mounted) return;
    final done = await guard(context, () async {
      await _account.send<td.Ok>(td.ToggleCommunityMemberIsBanned(communityId: _id, memberId: member, isBanned: banned));
      return true;
    });
    if (done == true && mounted) showToast(context, s.t('done'));
    await _load();
  }

  Future<void> _setMuted(td.ChatNotificationSettings current, bool muted) async {
    final settings = current.copyWith(useDefaultMuteFor: false, muteFor: muted ? 0x7fffffff : 0);
    await guard(context, () => _account.send<td.Ok>(td.SetCommunityNotificationSettings(communityId: _id, notificationSettings: settings)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final community = _account.communities[_id];
    final full = _full;
    final rights = communityRights(community);
    final name = community?.name ?? '';
    final photo = full?.photo;
    final error = Theme.of(context).colorScheme.error;
    return Scaffold(
      appBar: AppBar(title: Text(name.isEmpty ? s.t('community') : name)),
      body: full == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(children: [
              const SizedBox(height: 16),
              Center(
                child: ClipOval(
                  child: SizedBox.square(
                    dimension: 96,
                    child: photo != null && photo.sizes.isNotEmpty
                        ? TdImage(file: photo.sizes.last.photo, fit: BoxFit.cover)
                        : ColoredBox(color: Theme.of(context).colorScheme.primaryContainer, child: const Icon(Icons.hub_rounded, size: 44)),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
              Text(s.count('chats', full.chats.length), textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor)),
              SectionHeader(s.t('settings')),
              SwitchListTile(
                secondary: const Icon(Icons.unfold_less_rounded),
                title: Text(s.t('community_collapse')),
                subtitle: Text(s.t('community_collapse_hint')),
                value: community?.areChatsCollapsed ?? false,
                onChanged: (on) => guard(context, () => _account.send<td.Ok>(td.ToggleCommunityAreChatsCollapsed(communityId: _id, areChatsCollapsed: on))),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.notifications_off_outlined),
                title: Text(s.t('mute')),
                value: full.notificationSettings.muteFor > 0,
                onChanged: (on) => _setMuted(full.notificationSettings, on),
              ),
              if (rights.owner) ...[
                SectionHeader(s.t('manage')),
                ListTile(leading: const Icon(Icons.edit_rounded), title: Text(s.t('community_name')), subtitle: Text(name), onTap: () => _rename(name)),
                ListTile(leading: const Icon(Icons.add_a_photo_rounded), title: Text(s.t('set_photo')), onTap: () => _photo(remove: false)),
                if (photo != null) ListTile(leading: const Icon(Icons.no_photography_outlined), title: Text(s.t('delete_photo')), onTap: () => _photo(remove: true)),
                SwitchListTile(
                  secondary: const Icon(Icons.playlist_add_rounded),
                  title: Text(s.t('community_admins_edit_chats')),
                  value: community?.permissions.canEditChatList ?? false,
                  onChanged: (on) => guard(
                    context,
                    () => _account.send<td.Ok>(td.SetCommunityPermissions(communityId: _id, permissions: td.CommunityPermissions(canEditChatList: on))),
                  ),
                ),
              ],
              if (rights.ban) ...[
                ListTile(
                  leading: Icon(Icons.block_rounded, color: error),
                  title: Text(s.t('community_ban')),
                  subtitle: full.bannedCount > 0 ? Text(s.t('community_banned_count', {'n': '${full.bannedCount}'})) : null,
                  onTap: () => _ban(banned: true),
                ),
                ListTile(leading: const Icon(Icons.lock_open_rounded), title: Text(s.t('community_unban')), onTap: () => _ban(banned: false)),
              ],
              SectionHeader(s.t('chats')),
              ListTile(leading: const Icon(Icons.add_rounded), title: Text(s.t('community_add_chat')), onTap: _addChat),
              if (full.addChatRequestCount > 0)
                ListTile(
                  leading: const Icon(Icons.pending_actions_rounded),
                  title: Text(s.t('community_requests')),
                  trailing: Badge(label: Text('${full.addChatRequestCount}')),
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _AddChatRequestsScreen(communityId: _id, canDecide: rights.editChats)));
                    if (mounted) await _load();
                  },
                ),
              for (final c in full.chats)
                if (_account.chats[c.chatId] case final chat?)
                  ListTile(
                    leading: ChatAvatar(chatId: c.chatId, size: 42, showOnline: false),
                    title: Text(chatTitle(chat, _account, s)),
                    subtitle: c.isHidden ? Text(s.t('community_hidden_chat')) : null,
                    onTap: c.canViewHistory ? () => openChat(context, c.chatId) : null,
                    trailing: rights.editChats || _ownsChat(chat)
                        ? IconButton(tooltip: s.t('community_remove_chat'), icon: const Icon(Icons.remove_circle_outline_rounded), onPressed: () => _removeChat(c.chatId))
                        : null,
                  ),
              if (rights.owner)
                ListTile(
                  leading: Icon(Icons.delete_outline_rounded, color: error),
                  title: Text(s.t('community_delete'), style: TextStyle(color: error)),
                  onTap: () => _delete(name),
                ),
              const SizedBox(height: 24),
            ]),
    );
  }

  bool _ownsChat(td.Chat chat) => switch (chat.type) {
        td.ChatTypeSupergroup(:final supergroupId) => _account.supergroups[supergroupId]?.status is td.ChatMemberStatusCreator,
        _ => false,
      };
}

/// Pending requests to add chats to a community: admins approve or decline them, others see their own.
class _AddChatRequestsScreen extends ConsumerStatefulWidget {
  const _AddChatRequestsScreen({required this.communityId, required this.canDecide});

  final int communityId;
  final bool canDecide;

  @override
  ConsumerState<_AddChatRequestsScreen> createState() => _AddChatRequestsScreenState();
}

class _AddChatRequestsScreenState extends ConsumerState<_AddChatRequestsScreen> {
  late final TelegramAccount _account = ref.read(accountProvider);
  final _requests = <td.CommunityAddChatRequest>[];
  String _offset = '';
  bool _loading = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    setState(() => _loading = true);
    final page = await guard(
      context,
      () => _account.send<td.CommunityAddChatRequests>(td.GetCommunityAddChatRequests(communityId: widget.communityId, offset: _offset, limit: 50)),
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (page == null) return;
      _requests.addAll(page.requests);
      _offset = page.nextOffset;
      _done = page.nextOffset.isEmpty;
    });
  }

  Future<void> _decide(td.CommunityAddChatRequest request, bool approve) async {
    final ok = await guard(context, () async {
      await _account.send<td.Ok>(td.ProcessCommunityAddChatRequest(communityId: widget.communityId, chatId: request.chatId, approve: approve));
      return true;
    });
    if (ok == true && mounted) setState(() => _requests.remove(request));
  }

  Future<void> _decideAll(bool approve) async {
    final ok = await guard(context, () async {
      await _account.send<td.Ok>(td.ProcessCommunityAddChatRequests(communityId: widget.communityId, approve: approve));
      return true;
    });
    if (ok == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('community_requests')),
        actions: [
          if (widget.canDecide && _requests.isNotEmpty)
            PopupMenuButton<bool>(
              onSelected: _decideAll,
              itemBuilder: (_) => [
                PopupMenuItem(value: true, child: Text(s.t('approve_all'))),
                PopupMenuItem(value: false, child: Text(s.t('decline_all'))),
              ],
            ),
        ],
      ),
      body: NotificationListener<ScrollEndNotification>(
        onNotification: (n) {
          if (n.metrics.extentAfter < 300) _more();
          return false;
        },
        child: ListView(children: [
          for (final r in _requests)
            ListTile(
              leading: ChatAvatar(chatId: r.chatId, size: 42, showOnline: false),
              title: Text(_account.chats[r.chatId]?.title ?? ''),
              subtitle: Text([
                _account.users[r.senderUserId]?.firstName ?? '',
                formatChatTime(r.date, s.locale),
                if (r.isHidden) s.t('community_hidden_chat'),
              ].where((t) => t.isNotEmpty).join(' · ')),
              trailing: widget.canDecide
                  ? Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(tooltip: s.t('decline'), icon: const Icon(Icons.close_rounded), onPressed: () => _decide(r, false)),
                      IconButton(tooltip: s.t('approve'), icon: const Icon(Icons.check_rounded), onPressed: () => _decide(r, true)),
                    ])
                  : null,
            ),
          if (_loading) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
          if (!_loading && _requests.isEmpty) Padding(padding: const EdgeInsets.all(32), child: Text(s.t('nothing_found'), textAlign: TextAlign.center)),
        ]),
      ),
    );
  }
}
