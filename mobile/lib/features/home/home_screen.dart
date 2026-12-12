import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../core/app_lock.dart';
import '../../core/formatters.dart';
import '../../core/tdlib/td_client.dart';
import '../../core/theme.dart';
import '../../l10n/strings.dart';
import '../../state/actions.dart';
import '../../state/providers.dart';
import '../../state/settings.dart';
import '../../state/telegram.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';
import '../../widgets/playback_bar.dart';
import '../chat/chat_screen.dart';
import '../chat/direct_topics_screen.dart';
import '../settings/misc_extras.dart' show SuggestedActionBanner, TermsOfServiceWatcher;
import '../chat/topics_screen.dart';
import '../contacts/contacts_screen.dart';
import '../search/search_screen.dart';
import '../settings/folders_screen.dart';
import '../settings/session_security.dart';
import '../settings/settings_screen.dart';
import '../stories/stories.dart';
import 'chat_tile.dart';
import 'ghost_mode_button.dart';
import 'home_drawer.dart';
import 'home_shell.dart';
import 'tab_order_screen.dart';

/// Right-hand pane of the tablet split view; null on phones.
final chatPaneNavigatorKey = GlobalKey<NavigatorState>();

/// Width from which the chat list and the open chat are shown side by side.
const splitViewMinWidth = 840.0;

void openChat(BuildContext context, int chatId, {int? messageId}) {
  final account = ProviderScope.containerOf(context, listen: false).read(accountProvider);
  final chat = account.chats[chatId];
  // Forums open on the topic list unless the user chose "view as messages"; a channel's direct
  // messages group opens on its per-user topics for the admins.
  final Widget screen = switch (chat) {
    final c? when messageId == null && account.isForum(c) && c.viewAsTopics => TopicsScreen(chatId: chatId),
    final c? when messageId == null && (account.supergroupOf(c)?.isAdministeredDirectMessagesGroup ?? false) => DirectTopicsScreen(chatId: chatId),
    _ => ChatScreen(key: ValueKey('chat_${chatId}_$messageId'), chatId: chatId, initialMessageId: messageId),
  };
  final pane = chatPaneNavigatorKey.currentState;
  if (pane != null && MediaQuery.sizeOf(context).width >= splitViewMinWidth) {
    // The chat becomes the pane's root page: no back arrow, Esc/closeChat empties the pane.
    pane.pushAndRemoveUntil(MaterialPageRoute<void>(builder: (_) => screen), (_) => false);
    return;
  }
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
}

/// Leaves the chat on screen: back to the list on phones, the empty pane in split view.
void closeChat(BuildContext context) {
  final navigator = Navigator.of(context);
  if (navigator.canPop()) {
    navigator.pop();
  } else if (navigator == chatPaneNavigatorKey.currentState) {
    navigator.pushReplacement(MaterialPageRoute<void>(builder: (_) => const _EmptyChatPane()));
  }
}

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key, this.inShell = false});

  /// Inside [HomeShell]: the drawer belongs to the shell's scaffold.
  final bool inShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(foldersProvider);
    final s = context.s;
    final tabs = homeTabs(ref, s);
    final wide = MediaQuery.sizeOf(context).width >= splitViewMinWidth;
    final pages = TabBarView(
      children: [for (final tab in tabs) ChatListView(listKey: tab.$1, showArchive: tab.$1 == 'main')],
    );
    final newMessage = BrandFab(
      icon: Icons.edit_rounded,
      tooltip: s.t('new_message'),
      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ContactsScreen(pickToChat: true))),
    );
    final list = DefaultTabController(
      key: ValueKey(tabs.map((t) => t.$1).join(',')),
      length: tabs.length,
      child: wide
          // Telegram Desktop layout: folder rail on the left, search field above the list.
          ? Scaffold(
              drawer: const HomeDrawer(),
              body: Row(
                children: [
                  if (tabs.length > 1) _FolderRail(tabs: tabs, folders: folders),
                  Expanded(
                    child: Column(
                      children: [
                        _DesktopListHeader(showMenu: tabs.length <= 1),
                        const PlaybackBar(),
                        Expanded(child: pages),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : _BrandHeaderTheme(
              child: Builder(
                builder: (context) => Scaffold(
                  drawer: inShell ? null : const HomeDrawer(),
                  appBar: AppBar(
                    toolbarHeight: 64,
                    flexibleSpace: const BrandCornerWave(),
                    // No ☰: settings live in Profile and the ⋮ menu, as in aka.
                    automaticallyImplyLeading: false,
                    title: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StoriesStack(),
                        Flexible(child: _ConnectionTitle()),
                      ],
                    ),
                    actions: [
                      const _SearchButton(),
                      if (ref.watch(appLockProvider.select((lock) => lock.enabled)))
                        IconButton(
                          icon: const Icon(Icons.lock_open_rounded, size: 26),
                          tooltip: s.t('passcode_lock_now'),
                          onPressed: ref.read(appLockProvider.notifier).lockNow,
                        ),
                      if (ref.watch(settingsProvider.select((st) => st.showGhostButton))) const _RoundAction(child: GhostModeButton()),
                      const _HomeMenu(),
                    ],
                    bottom: tabs.length > 1 ? _PillTabBar(tabs: tabs) : null,
                  ),
                  body: Column(
                    children: [
                      const PlaybackBar(),
                      Expanded(child: _ListCard(child: pages)),
                    ],
                  ),
                  // Lifts the button above the shell's floating bottom bar (reported as bottom padding).
                  floatingActionButton: Padding(
                    padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
                    child: newMessage,
                  ),
                ),
              ),
            ),
    );
    if (!wide) return list;
    return Row(
      children: [
        SizedBox(width: tabs.length > 1 ? _FolderRail.width + 340 : 360, child: list),
        const VerticalDivider(width: 1),
        Expanded(
          child: Navigator(
            key: chatPaneNavigatorKey,
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const _EmptyChatPane()),
          ),
        ),
      ],
    );
  }
}

class _EmptyChatPane extends StatelessWidget {
  const _EmptyChatPane();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset('assets/logo.png', width: 96, height: 96),
          const SizedBox(height: 16),
          Text(context.t('select_chat'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 16)),
        ],
      ),
    ),
  );
}

/// Phone chat list header: a light bar on the tinted page with accent ink, instead of the accent-filled bar.
class _BrandHeaderTheme extends StatelessWidget {
  const _BrandHeaderTheme({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ink = dark ? Colors.white : Color.lerp(theme.colorScheme.primary, Colors.black, 0.5)!;
    final bar = theme.appBarTheme;
    return Theme(
      data: theme.copyWith(
        appBarTheme: bar.copyWith(
          backgroundColor: theme.scaffoldBackgroundColor,
          foregroundColor: ink,
          iconTheme: IconThemeData(color: ink),
          actionsIconTheme: IconThemeData(color: ink),
          titleTextStyle: bar.titleTextStyle?.copyWith(color: ink),
          // White status icons on BrandCornerWave's accent band, in both themes.
          systemOverlayStyle: brandBarsStyle(context),
        ),
      ),
      child: child,
    );
  }
}

enum _MenuItem { settings, nightMode, newGroup, saved }

/// ⋮ of the chat list header: settings, night/day mode, new group, saved messages.
class _HomeMenu extends ConsumerWidget {
  const _HomeMenu();

  Future<void> _open(BuildContext context, WidgetRef ref, _MenuItem item) async {
    switch (item) {
      case _MenuItem.settings:
        await openPanel(context, const SettingsScreen());
      case _MenuItem.nightMode:
        final dark = Theme.of(context).brightness == Brightness.dark;
        ref.read(settingsProvider.notifier).setThemeMode(dark ? ThemeMode.light : ThemeMode.dark);
      case _MenuItem.newGroup:
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ContactsScreen(createGroup: true)));
      case _MenuItem.saved:
        final chat = await guard(context, ref.read(accountProvider).savedMessages);
        if (chat != null && context.mounted) openChat(context, chat.id);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final dark = Theme.of(context).brightness == Brightness.dark;
    PopupMenuItem<_MenuItem> item(_MenuItem value, IconData icon, String title) => PopupMenuItem(
          value: value,
          child: Row(children: [Icon(icon, size: 22), const SizedBox(width: 14), Text(title)]),
        );
    return PopupMenuButton<_MenuItem>(
      icon: const Icon(Icons.more_vert_rounded, size: 27),
      onSelected: (value) => unawaited(_open(context, ref, value)),
      itemBuilder: (_) => [
        item(_MenuItem.settings, Icons.settings_rounded, s.t('settings')),
        item(_MenuItem.nightMode, dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded, s.t(dark ? 'day_mode' : 'night_mode')),
        item(_MenuItem.newGroup, Icons.group_add_rounded, s.t('new_group')),
        item(_MenuItem.saved, Icons.bookmark_rounded, s.t('saved_messages')),
      ],
    );
  }
}

/// White disc with a gold hairline behind a header action.
class _RoundAction extends StatelessWidget {
  const _RoundAction({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: 46,
    height: 46,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Theme.of(context).colorScheme.surface,
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 10, offset: const Offset(0, 3))],
    ),
    child: child,
  );
}

/// Folder tabs as pills: the selected one is an accent gradient with a gold rim.
class _PillTabBar extends StatelessWidget implements PreferredSizeWidget {
  const _PillTabBar({required this.tabs});

  final List<(String, String)> tabs;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final radius = BorderRadius.circular(22);
    return TabBar(
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      labelPadding: const EdgeInsets.symmetric(horizontal: 14),
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: BoxDecoration(
        color: theme.brightness == Brightness.dark ? Color.lerp(accent, Colors.black, 0.2) : accent,
        borderRadius: radius,
        boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.22), blurRadius: 8, offset: const Offset(0, 3))],
      ),
      splashBorderRadius: radius,
      labelColor: Colors.white,
      labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      unselectedLabelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      unselectedLabelColor: theme.brightness == Brightness.dark ? Colors.white60 : Color.lerp(accent, const Color(0xFF5E6E78), 0.55),
      dividerColor: Colors.transparent,
      tabs: [
        for (final tab in tabs)
          Tab(
            height: 38,
            child: _FolderTabLabel(listKey: tab.$1, title: tab.$2),
          ),
      ],
    );
  }
}

/// Rounded white sheet the chat list scrolls in, lifted off the tinted page.
class _ListCard extends StatelessWidget {
  const _ListCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        // Gold frame of the UZARO look.
        border: Border.all(color: brandGold, width: 1.4),
        boxShadow: [BoxShadow(color: theme.colorScheme.primary.withValues(alpha: 0.08), blurRadius: 16, offset: const Offset(0, -2))],
      ),
      child: child,
    );
  }
}

class _FolderTabLabel extends ConsumerWidget {
  const _FolderTabLabel({required this.listKey, required this.title});

  final String listKey;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider(listKey));
    // Follows the tab's animated label color: white on the selected pill, muted ink elsewhere.
    final color = DefaultTextStyle.of(context).style.color ?? context.onAppBar;
    final iconName = ref.watch(foldersProvider.select((folders) => folders.where((f) => 'folder:${f.id}' == listKey).firstOrNull?.icon.name));
    // Icon only, as in aka: a folder's Telegram icon (its default "Custom" one is a plain folder), else the tab's own.
    final icon = switch (iconName) {
      final name? when name.isNotEmpty && name != 'Custom' => folderIconData(name),
      _ => listKey.startsWith('folder:') ? Icons.folder_rounded : folderIconData(listKey),
    };
    return GestureDetector(
      onLongPress: () => showFolderMenu(context, ref.read(accountProvider), listKey, title),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 24, color: color, semanticLabel: title),
          if (unread > 0) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(10)),
              child: Text(
                formatCount(unread),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// "Connecting…"-style status while TDLib isn't fully online, otherwise null.
String? _connectionText(BuildContext context, WidgetRef ref) {
  final s = context.s;
  return switch (ref.watch(connectionStateProvider)) {
    td.ConnectionStateWaitingForNetwork() => s.t('waiting_network'),
    td.ConnectionStateConnecting() || td.ConnectionStateConnectingToProxy() => s.t('connecting'),
    td.ConnectionStateUpdating() => s.t('updating'),
    _ => null,
  };
}

class _ConnectionTitle extends ConsumerWidget {
  const _ConnectionTitle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = _connectionText(context, ref);
    final ink = context.onAppBar;
    final muted = context.onAppBarMuted;
    // Wordmark and tagline; the tagline line doubles as the connection status.
    // Scales down as a whole (instead of cutting the tagline) when the stories stack takes room.
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BrandWordmark(onDark: ink == Colors.white),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (status != null) ...[
                  SizedBox.square(dimension: 11, child: CircularProgressIndicator(strokeWidth: 1.6, color: muted)),
                  const SizedBox(width: 6),
                ],
                Text(
                  status ?? context.t('app_tagline'),
                  maxLines: 1,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: status == null ? ink.withValues(alpha: 0.85) : muted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Wide layout: search field above the chat list (opens search), doubling as the connection status line.
class _DesktopListHeader extends ConsumerWidget {
  const _DesktopListHeader({required this.showMenu});

  /// Without a folder rail the drawer button lives here.
  final bool showMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final status = _connectionText(context, ref);
    final fill = theme.brightness == Brightness.dark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F3F5);
    return SizedBox(
      height: 56,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showMenu)
            IconButton(
              icon: Icon(Icons.menu_rounded, color: theme.hintColor),
              tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(showMenu ? 0 : 12, 9, 0, 9),
              child: Material(
                color: fill,
                borderRadius: BorderRadius.circular(19),
                child: InkWell(
                  borderRadius: BorderRadius.circular(19),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SearchScreen())),
                  child: Row(
                    children: [
                      const SizedBox(width: 12),
                      if (status != null)
                        const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 2))
                      else
                        Icon(Icons.search_rounded, size: 20, color: theme.hintColor),
                      const SizedBox(width: 10),
                      Text(status ?? context.t('search'), style: TextStyle(color: theme.hintColor, fontSize: 14.5)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (ref.watch(settingsProvider.select((st) => st.showGhostButton))) GhostModeButton(color: theme.hintColor),
          // Takes the floating "new message" button's place, as in Telegram Desktop.
          IconButton(
            icon: Icon(Icons.edit_outlined, color: theme.hintColor),
            tooltip: context.t('new_message'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ContactsScreen(pickToChat: true))),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

/// Wide layout: vertical folder bar like Telegram Desktop, with the drawer button on top.
class _FolderRail extends StatelessWidget {
  const _FolderRail({required this.tabs, required this.folders});

  static const width = 72.0;

  final List<(String, String)> tabs;
  final List<td.ChatFolderInfo> folders;

  static IconData _icon(String key) => folderIconData(key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final folderIcons = {for (final folder in folders) 'folder:${folder.id}': folder.icon.name};
    final controller = DefaultTabController.of(context);
    final background = theme.brightness == Brightness.dark ? const Color(0xFF10151B) : Color.lerp(theme.colorScheme.primary, const Color(0xFF17212B), 0.85)!;
    return Container(
      width: width,
      color: background,
      child: Column(
        children: [
          SizedBox(
            height: 56,
            child: Center(
              child: IconButton(
                icon: const Icon(Icons.menu_rounded, color: Colors.white70),
                tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
                onPressed: () => Scaffold.of(context).openDrawer(),
              ),
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => ListView(
                padding: EdgeInsets.zero,
                children: [
                  for (var i = 0; i < tabs.length; i++)
                    _FolderRailItem(
                      listKey: tabs[i].$1,
                      title: tabs[i].$2,
                      icon: _icon(folderIcons[tabs[i].$1] ?? tabs[i].$1),
                      selected: controller.index == i,
                      onTap: () => controller.animateTo(i),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderRailItem extends ConsumerWidget {
  const _FolderRailItem({required this.listKey, required this.title, required this.icon, required this.selected, required this.onTap});

  final String listKey;
  final String title;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider(listKey));
    final color = selected ? Colors.white : Colors.white60;
    return Material(
      color: selected ? Colors.white.withValues(alpha: 0.1) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Column(
            children: [
              Badge(
                isLabelVisible: unread > 0,
                label: Text(formatCount(unread)),
                child: Icon(icon, color: color, size: 26),
              ),
              const SizedBox(height: 5),
              if (title.trim().contains(' '))
                Text(
                  title,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 11.5, height: 1.15, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
                )
              else
                // One long word ("O'qilmagan") shrinks a little instead of breaking mid-word.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    title,
                    maxLines: 1,
                    style: TextStyle(color: color, fontSize: 11.5, height: 1.15, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Scrollable chat list for one TDLib chat list; loads more chats on demand.
class ChatListView extends ConsumerStatefulWidget {
  const ChatListView({super.key, required this.listKey, this.showArchive = false});

  final String listKey;
  final bool showArchive;

  @override
  ConsumerState<ChatListView> createState() => _ChatListViewState();
}

class _ChatListViewState extends ConsumerState<ChatListView> with AutomaticKeepAliveClientMixin {
  bool _loading = false;

  @override
  bool get wantKeepAlive => true;

  td.ChatList get _list => chatListFromKey(widget.listKey);

  /// The app-bar stack opens the row in whichever folder tab is showing, so every tab carries it.
  bool get _hasStories => widget.listKey != 'archive' && widget.listKey != 'hidden';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadMore());
  }

  Future<void> _loadMore() async {
    if (_loading || !mounted) return;
    final account = ref.read(accountProvider);
    if (account.isListFullyLoaded(_list)) return;
    _loading = true;
    try {
      await account.loadChats(_list);
    } on TdException catch (error) {
      debugPrint('loadChats failed: $error');
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final chats = ref.watch(chatListProvider(widget.listKey));
    final archived = widget.showArchive ? ref.watch(chatListProvider('archive')) : const <td.Chat>[];
    final account = ref.watch(accountProvider);
    final openChatId = ref.watch(openChatProvider);
    final s = context.s;
    if (chats.isEmpty && archived.isEmpty) {
      if (!account.isListFullyLoaded(_list)) return const Center(child: CircularProgressIndicator());
      return EmptyState(icon: Icons.forum_rounded, title: s.t('no_chats'), subtitle: s.t('no_chats_hint'));
    }
    final archiveRow = archived.isNotEmpty ? 1 : 0;
    final list = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < 800) _loadMore();
        if (_hasStories) _toggleStories(notification);
        return false;
      },
      child: ListView.builder(
        // The last chats scroll clear of the floating bottom bar instead of hiding under it.
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 8),
        itemCount: chats.length + archiveRow,
        itemExtent: isDesktop ? 66 : 76,
        itemBuilder: (context, index) {
          if (archiveRow == 1 && index == 0) return _ArchiveTile(chats: archived);
          final chat = chats[index - archiveRow];
          return ChatTile(key: ValueKey(chat.id), chatId: chat.id, list: _list, selected: chat.id == openChatId, onTap: () => openChat(context, chat.id));
        },
      ),
    );
    if (!_hasStories) return list;
    final storiesOpen = ref.watch(storiesExpandedProvider);
    return Column(
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: storiesOpen ? const StoriesBar() : const SizedBox(width: double.infinity),
        ),
        const UnconfirmedSessionBanner(),
        const SuggestedActionBanner(),
        const TermsOfServiceWatcher(),
        Expanded(child: list),
      ],
    );
  }

  /// Pulling down at the top opens the stories row; scrolling into the list folds it back into the app bar.
  void _toggleStories(ScrollNotification notification) {
    final stories = ref.read(storiesExpandedProvider.notifier);
    if (notification is OverscrollNotification && notification.dragDetails != null && notification.overscroll < 0) {
      stories.set(true); // Android (clamping physics) reports the pull as overscroll.
    } else if (notification is ScrollUpdateNotification && notification.dragDetails != null) {
      final pixels = notification.metrics.pixels;
      if (pixels < -20) stories.set(true); // iOS bounce
      if (pixels > 24) stories.set(false);
    }
  }
}

class _ArchiveTile extends ConsumerWidget {
  const _ArchiveTile({required this.chats});

  final List<td.Chat> chats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider);
    final s = context.s;
    final unread = chats.where((c) => account.unreadFor(c) > 0).length;
    final names = chats.take(4).map((c) => chatTitle(c, account, s)).join(', ');
    final accent = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ArchiveScreen())),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(shape: BoxShape.circle, color: accent.withValues(alpha: 0.12)),
              child: Icon(Icons.archive_rounded, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(s.t('archive'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16.5)),
                  const SizedBox(height: 3),
                  Text(
                    names,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Theme.of(context).hintColor),
                  ),
                ],
              ),
            ),
            if (unread > 0)
              Container(
                constraints: const BoxConstraints(minWidth: 22),
                height: 22,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(11)),
                child: Text(
                  '$unread',
                  style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
            Icon(Icons.chevron_right_rounded, color: Theme.of(context).hintColor),
          ],
        ),
      ),
    );
  }
}

class ArchiveScreen extends StatelessWidget {
  const ArchiveScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.t('archive'))),
    body: const ChatListView(listKey: 'archive'),
  );
}

/// Opens search on a tap. Held for the secret number of seconds (±0.5 s) it opens the hidden chats instead,
/// after the passcode when one is set.
class _SearchButton extends ConsumerStatefulWidget {
  const _SearchButton();

  @override
  ConsumerState<_SearchButton> createState() => _SearchButtonState();
}

class _SearchButtonState extends ConsumerState<_SearchButton> {
  static const _slackMs = 500;
  final _held = Stopwatch();

  Future<void> _released() async {
    final seconds = ref.read(settingsProvider).hiddenHoldSeconds;
    final heldMs = _held.elapsedMilliseconds;
    _held
      ..stop()
      ..reset();
    if (seconds == 0 || (heldMs - seconds * 1000).abs() > _slackMs) return;
    if (await unlockHiddenChats(context, ref) && mounted) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HiddenChatsScreen()));
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _held
      ..reset()
      ..start(),
    onPointerUp: (_) => unawaited(_released()),
    onPointerCancel: (_) => _held.stop(),
    child: IconButton(
      icon: const Icon(Icons.search_rounded, size: 27),
      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SearchScreen())),
      // A hold is not a tap: without this the search would open after the secret hold too. No tooltip, so a hold shows nothing.
      onLongPress: () {},
    ),
  );
}

class HiddenChatsScreen extends ConsumerWidget {
  const HiddenChatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(
      title: Text(context.t('hidden_chats')),
      actions: [
        IconButton(
          icon: const Icon(Icons.timer_outlined),
          tooltip: context.t('hidden_hold'),
          onPressed: () => _pickHoldSeconds(context, ref),
        ),
      ],
    ),
    body: const ChatListView(listKey: 'hidden'),
  );
}

/// Only reachable from inside the hidden chats, so the chosen seconds are never on show.
Future<void> _pickHoldSeconds(BuildContext context, WidgetRef ref) async {
  final s = context.s;
  final current = ref.read(settingsProvider).hiddenHoldSeconds;
  final picked = await showDialog<int>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(s.t('hidden_hold')),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(s.t('hidden_hold_hint'), style: Theme.of(context).textTheme.bodySmall),
        ),
        for (final seconds in const [0, 2, 3, 4, 5, 6, 7, 8, 10])
          ListTile(
            leading: Icon(seconds == current ? Icons.radio_button_checked : Icons.radio_button_off),
            title: Text(seconds == 0 ? s.t('hidden_hold_off') : s.t('hidden_hold_seconds', {'n': '$seconds'})),
            onTap: () => Navigator.pop(context, seconds),
          ),
      ],
    ),
  );
  if (picked != null) ref.read(settingsProvider.notifier).setHiddenHoldSeconds(picked);
}
