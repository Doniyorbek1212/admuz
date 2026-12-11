import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../core/formatters.dart';
import '../../core/tdlib/td_client.dart';
import '../../l10n/strings.dart';
import '../../state/providers.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart';
import '../../widgets/custom_emoji.dart';
import '../settings/privacy_screen.dart' show promptText;

/// A share theme holds 0-6 emoji (setProfileShareTheme).
const _maxThemeEmoji = 6;

/// Splits text into its emoji with TDLib's getTextEmojiRanges (a synchronous call), keeping at most [limit].
List<String> splitEmoji(String text, {int limit = _maxThemeEmoji}) {
  final result = TdClient.executeStatic(td.GetTextEmojiRanges(text: text));
  final ranges = (result?['ranges'] as List?) ?? const [];
  return [
    for (final r in ranges.take(limit))
      if (r case {'offset': final int offset, 'length': final int length}) text.substring(offset, offset + length),
  ];
}

/// The user's profile link as a QR code on their share theme (backdrop and emoji, or an upgraded gift).
class ProfileShareScreen extends ConsumerStatefulWidget {
  const ProfileShareScreen({super.key});

  @override
  ConsumerState<ProfileShareScreen> createState() => _ProfileShareScreenState();
}

class _ProfileShareScreenState extends ConsumerState<ProfileShareScreen> {
  late final TelegramAccount _account = ref.read(accountProvider);
  td.UserLink? _link;
  td.ProfileShareTheme? _theme;
  List<td.ProfileShareThemeBackdrop> _backdrops = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loaded = await guard(context, () async => (
          await _account.send<td.UserLink>(const td.GetUserLink(removeMessagesFee: false, returnPermanentLink: false, revokePreviousLinks: false)),
          await _account.send<td.UserFullInfo>(td.GetUserFullInfo(userId: _account.myId)),
          await _account.send<td.ProfileShareThemeBackdrops>(const td.GetProfileShareThemeBackdrops()),
        ));
    if (!mounted) return;
    setState(() {
      _loaded = true;
      if (loaded == null) return;
      _link = loaded.$1;
      _theme = loaded.$2.shareTheme;
      _backdrops = loaded.$3.backdrops;
    });
  }

  /// Telegram Premium users who charge for messages can share a link that lets people write for free.
  Future<void> _freeLink() async {
    final link = await guard(
      context,
      () => _account.send<td.UserLink>(const td.GetUserLink(removeMessagesFee: true, returnPermanentLink: false, revokePreviousLinks: false)),
    );
    if (link != null && mounted) setState(() => _link = link);
  }

  Future<void> _editTheme() async {
    final chosen = await showModalBottomSheet<(td.InputProfileShareTheme?,)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _ThemeSheet(account: _account, current: _theme, backdrops: _backdrops),
    );
    if (chosen == null || !mounted) return;
    // The share theme belongs to the chat with oneself (Saved Messages).
    final done = await guard(context, () async {
      await _account.send<td.Ok>(td.SetProfileShareTheme(chatId: _account.myId, theme: chosen.$1));
      return true;
    });
    if (done == true) await _load();
  }

  (Color, Color, Color) _colors(BuildContext context) {
    td.UpgradedGiftBackdropColors? colors;
    switch (_theme) {
      case td.ProfileShareThemeUpgradedGift(:final gift):
        colors = gift.backdrop.colors;
      case td.ProfileShareThemeEmoji(:final useDefaultBackground, :final backgroundBackdropId) when !useDefaultBackground:
        colors = _backdrops.where((b) => b.id == backgroundBackdropId).firstOrNull?.colors;
      default:
        break;
    }
    if (colors == null) {
      final scheme = Theme.of(context).colorScheme;
      return (scheme.primary, scheme.primaryContainer, Colors.white);
    }
    return (Color(0xFF000000 | colors.centerColor), Color(0xFF000000 | colors.edgeColor), Color(0xFF000000 | colors.textColor));
  }

  List<Widget> _pattern(Color color) {
    final emojis = switch (_theme) {
      td.ProfileShareThemeEmoji(:final emojis) => emojis,
      _ => const <td.EmojiType>[],
    };
    if (emojis.isEmpty) return const [];
    // Fixed scatter so the layout stays the same between visits.
    final random = Random(emojis.length);
    return [
      for (var i = 0; i < 24; i++)
        Align(
          alignment: Alignment(random.nextDouble() * 2 - 1, random.nextDouble() * 2 - 1),
          child: Opacity(opacity: 0.35, child: _EmojiMark(type: emojis[i % emojis.length], size: 22 + random.nextDouble() * 14)),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final link = _link;
    final (center, edge, text) = _colors(context);
    final me = _account.users[_account.myId];
    final username = me?.usernames?.activeUsernames.firstOrNull;
    final gift = switch (_theme) {
      td.ProfileShareThemeUpgradedGift(:final gift) => gift,
      _ => null,
    };
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: text,
        actions: [IconButton(tooltip: s.t('share_theme'), icon: const Icon(Icons.palette_outlined), onPressed: _loaded ? _editTheme : null)],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: RadialGradient(colors: [center, edge], radius: 1.1)),
        child: Stack(fit: StackFit.expand, children: [
          ..._pattern(text),
          SafeArea(
            child: !_loaded
                ? const Center(child: CircularProgressIndicator())
                : link == null
                    ? Center(child: Text(s.t('err_GENERIC'), style: TextStyle(color: text)))
                    : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            QrImageView(data: link.url, size: 220, eyeStyle: QrEyeStyle(eyeShape: QrEyeShape.circle, color: edge),
                                dataModuleStyle: QrDataModuleStyle(dataModuleShape: QrDataModuleShape.circle, color: edge)),
                            const SizedBox(height: 8),
                            Text(username != null ? '@$username' : (me?.firstName ?? ''),
                                style: TextStyle(color: edge, fontSize: 20, fontWeight: FontWeight.w700)),
                          ]),
                        ),
                        if (gift != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text('${gift.title} #${gift.number}', style: TextStyle(color: text))),
                        if (link.expiresIn > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(s.t('profile_link_expires', {'time': formatDuration(Duration(seconds: link.expiresIn))}), style: TextStyle(color: text)),
                          ),
                        const SizedBox(height: 24),
                        Wrap(spacing: 12, runSpacing: 8, alignment: WrapAlignment.center, children: [
                          FilledButton.tonalIcon(
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: link.url));
                              showToast(context, s.t('copied'));
                            },
                            icon: const Icon(Icons.copy_rounded),
                            label: Text(s.t('copy')),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () => SharePlus.instance.share(ShareParams(text: link.url)),
                            icon: const Icon(Icons.share_rounded),
                            label: Text(s.t('share')),
                          ),
                          if (me?.isPremium ?? false)
                            FilledButton.tonalIcon(onPressed: _freeLink, icon: const Icon(Icons.money_off_rounded), label: Text(s.t('share_free_link'))),
                        ]),
                      ]),
          ),
        ]),
      ),
    );
  }
}

class _EmojiMark extends StatelessWidget {
  const _EmojiMark({required this.type, required this.size});

  final td.EmojiType type;
  final double size;

  @override
  Widget build(BuildContext context) => switch (type) {
        td.EmojiTypeRegular(:final emoji) => Text(emoji, style: TextStyle(fontSize: size)),
        td.EmojiTypeCustomEmoji(:final customEmojiId) => CustomEmojiView(id: customEmojiId, size: size),
        _ => const SizedBox.shrink(),
      };
}

/// Picks the share theme: a backdrop with up to six emoji, one of the user's upgraded gifts, or the default.
/// Pops with a one-element record; its value is null for the default theme.
class _ThemeSheet extends StatefulWidget {
  const _ThemeSheet({required this.account, required this.current, required this.backdrops});

  final TelegramAccount account;
  final td.ProfileShareTheme? current;
  final List<td.ProfileShareThemeBackdrop> backdrops;

  @override
  State<_ThemeSheet> createState() => _ThemeSheetState();
}

class _ThemeSheetState extends State<_ThemeSheet> {
  late int? _backdropId = switch (widget.current) {
    td.ProfileShareThemeEmoji(:final useDefaultBackground, :final backgroundBackdropId) when !useDefaultBackground => backgroundBackdropId,
    _ => null,
  };
  late List<td.EmojiType> _emojis = switch (widget.current) {
    td.ProfileShareThemeEmoji(:final emojis) => emojis,
    _ => const [],
  };
  List<td.ReceivedGift>? _gifts;

  @override
  void initState() {
    super.initState();
    _loadGifts();
  }

  Future<void> _loadGifts() async {
    try {
      final result = await widget.account.send<td.ReceivedGifts>(td.GetReceivedGifts(
        businessConnectionId: null,
        ownerId: td.MessageSenderUser(userId: widget.account.myId),
        collectionId: 0,
        excludeUnsaved: false,
        excludeSaved: false,
        excludeUnlimited: true,
        excludeUpgradable: true,
        excludeNonUpgradable: true,
        excludeUpgraded: false,
        excludeWithoutColors: false,
        excludeHosted: false,
        sortByPrice: false,
        offset: '',
        limit: 50,
      ));
      if (mounted) setState(() => _gifts = result.gifts.where((g) => g.gift is td.SentGiftUpgraded).toList());
    } on TdException catch (error) {
      debugPrint('share theme gifts: $error');
      if (mounted) setState(() => _gifts = const []);
    }
  }

  Future<void> _pickEmoji() async {
    final s = context.s;
    final current = _emojis.whereType<td.EmojiTypeRegular>().map((e) => e.emoji).join();
    final text = await promptText(context, title: s.t('share_theme_emoji'), label: s.t('share_theme_emoji_hint'), initial: current);
    if (text == null || !mounted) return;
    setState(() => _emojis = [for (final e in splitEmoji(text)) td.EmojiTypeRegular(emoji: e)]);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final gifts = _gifts;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s.t('share_theme'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 10, children: [
            _Swatch(selected: _backdropId == null, colors: null, onTap: () => setState(() => _backdropId = null)),
            for (final b in widget.backdrops)
              _Swatch(selected: _backdropId == b.id, colors: b.colors, tooltip: b.name, onTap: () => setState(() => _backdropId = b.id)),
          ]),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.emoji_emotions_outlined),
            title: Text(s.t('share_theme_emoji')),
            subtitle: Text(_emojis.isEmpty ? s.t('none') : _emojis.map((e) => e is td.EmojiTypeRegular ? e.emoji : '★').join(' ')),
            onTap: _pickEmoji,
          ),
          Row(children: [
            TextButton(onPressed: () => Navigator.pop(context, (null,)), child: Text(s.t('share_theme_default'))),
            const Spacer(),
            FilledButton(
              // Without emoji Telegram requires a backdrop; the default theme covers "no emoji, default background".
              onPressed: _emojis.isEmpty && _backdropId == null
                  ? () => Navigator.pop(context, (null,))
                  : () => Navigator.pop(context, (
                        td.InputProfileShareThemeEmoji(
                          emojis: _emojis,
                          useDefaultBackground: _backdropId == null,
                          backgroundBackdropId: _backdropId ?? 0,
                        ),
                      )),
              child: Text(s.t('save')),
            ),
          ]),
          const Divider(),
          Text(s.t('share_theme_gift'), style: Theme.of(context).textTheme.titleMedium),
          if (gifts == null)
            const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
          else if (gifts.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(s.t('share_theme_no_gifts'), style: TextStyle(color: Theme.of(context).hintColor)))
          else
            for (final g in gifts)
              if (g.gift case td.SentGiftUpgraded(:final gift))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _Swatch(selected: false, colors: gift.backdrop.colors),
                  title: Text('${gift.title} #${gift.number}'),
                  onTap: () => Navigator.pop(context, (td.InputProfileShareThemeUpgradedGift(receivedGiftId: g.receivedGiftId),)),
                ),
        ]),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.selected, required this.colors, this.onTap, this.tooltip});

  final bool selected;
  final td.UpgradedGiftBackdropColors? colors;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = colors;
    final circle = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: c == null
            ? LinearGradient(colors: [scheme.primary, scheme.primaryContainer])
            : RadialGradient(colors: [Color(0xFF000000 | c.centerColor), Color(0xFF000000 | c.edgeColor)]),
        border: selected ? Border.all(color: scheme.onSurface, width: 3) : null,
      ),
    );
    final tap = onTap == null ? circle : InkWell(customBorder: const CircleBorder(), onTap: onTap, child: circle);
    return tooltip == null ? tap : Tooltip(message: tooltip!, child: tap);
  }
}
