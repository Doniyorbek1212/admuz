import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../l10n/strings.dart';
import '../../state/providers.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart';
import '../../widgets/settings_group.dart';
import '../contacts/contacts_screen.dart';
import 'privacy_screen.dart' show pickOption, promptText;

/// inviteUsersToBot takes 1-10 users per call.
const _maxInvites = 10;

/// Invites up to 10 contacts to private chats with one of the user's bots; the bot can then message them.
Future<void> inviteUsersToBot(BuildContext context, TelegramAccount account, int botUserId) async {
  final s = context.s;
  final ids = await Navigator.of(context).push<List<int>>(MaterialPageRoute(builder: (_) => const ContactsScreen(pickMany: true)));
  if (ids == null || ids.isEmpty || !context.mounted) return;
  if (ids.length > _maxInvites) return showToast(context, s.t('bot_invite_limit', {'n': '$_maxInvites'}));
  final done = await guard(context, () async {
    await account.send<td.Ok>(td.InviteUsersToBot(botUserId: botUserId, userIds: ids));
    return true;
  });
  if (done == true && context.mounted) showToast(context, s.t('bot_invited'));
}

/// The bot's behaviour switches (setBotSettings), the ones @BotFather offers under Bot Settings.
class BotSettingsScreen extends ConsumerWidget {
  const BotSettingsScreen({super.key, required this.botUserId});

  final int botUserId;

  Future<void> _set(BuildContext context, TelegramAccount account, td.BotSetting setting) => guard(
        context,
        () => account.send<td.Ok>(td.SetBotSettings(botUserId: botUserId, settings: [setting])),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final account = ref.watch(accountProvider);
    return Scaffold(
      backgroundColor: groupedBackground(context),
      appBar: AppBar(title: Text(s.t('bot_settings'))),
      // updateUser brings the new values; the revision rebuilds the switches.
      body: ValueListenableBuilder<int>(
        valueListenable: account.usersRevision,
        builder: (context, _, _) {
          final type = account.users[botUserId]?.type;
          if (type is! td.UserTypeBot) return const Center(child: CircularProgressIndicator());
          Widget toggle(String key, bool value, td.BotSetting Function(bool on) setting, {String? hint}) => SwitchListTile(
                title: Text(s.t(key)),
                subtitle: hint == null ? null : Text(s.t(hint)),
                value: value,
                onChanged: (on) => _set(context, account, setting(on)),
              );
          return ListView(children: [
            SettingsGroup(title: s.t('bot_settings_groups'), children: [
              toggle('bot_can_join_groups', type.canJoinGroups, (on) => td.BotSettingCanJoinGroups(canJoinGroups: on)),
              toggle('bot_read_all_messages', type.canReadAllGroupMessages, (on) => td.BotSettingCanReadAllGroupMessages(canReadAllGroupMessages: on),
                  hint: 'bot_read_all_messages_hint'),
              toggle('bot_is_guard', type.isGuard, (on) => td.BotSettingIsGuard(isGuard: on), hint: 'bot_is_guard_hint'),
            ]),
            SettingsGroup(title: s.t('bot_settings_inline'), children: [
              toggle('bot_inline', type.isInline, (on) => td.BotSettingIsInline(isInline: on)),
              if (type.isInline) ...[
                ListTile(
                  title: Text(s.t('bot_inline_placeholder')),
                  subtitle: Text(type.inlineQueryPlaceholder.isEmpty ? s.t('bot_not_set') : type.inlineQueryPlaceholder),
                  onTap: () async {
                    final text = await promptText(context, title: s.t('bot_inline_placeholder'), label: s.t('bot_inline_placeholder'),
                        initial: type.inlineQueryPlaceholder, maxLength: 64);
                    if (text != null && context.mounted) await _set(context, account, td.BotSettingInlineQueryPlaceholder(placeholder: text));
                  },
                ),
                toggle('bot_need_location', type.needLocation, (on) => td.BotSettingNeedLocation(needLocation: on)),
                ListTile(
                  title: Text(s.t('bot_inline_feedback')),
                  subtitle: Text(s.t('bot_inline_feedback_hint')),
                  onTap: () async {
                    final share = await pickOption<int>(context, s.t('bot_inline_feedback'),
                        {0: s.t('off'), 1: '100%', 10: '10%', 100: '1%', 1000: '0.1%'}, null);
                    if (share != null && context.mounted) await _set(context, account, td.BotSettingInlineFeedback(shareDenominator: share));
                  },
                ),
              ],
              toggle('bot_guest_queries', type.supportsGuestQueries, (on) => td.BotSettingSupportsGuestQueries(supportsGuestQueries: on),
                  hint: 'bot_guest_queries_hint'),
            ]),
            SettingsGroup(title: s.t('bot_settings_topics'), children: [
              toggle('bot_has_topics', type.hasTopics, (on) => td.BotSettingHasTopics(hasTopics: on)),
              if (type.hasTopics) ...[
                toggle('bot_users_create_topics', type.allowsUsersToCreateTopics, (on) => td.BotSettingAllowsUsersToCreateTopics(allowsUsersToCreateTopics: on)),
                toggle('bot_topic_sidebar', type.hasTopicSidebar, (on) => td.BotSettingHasTopicSidebar(hasTopicSidebar: on)),
              ],
            ]),
            SettingsGroup(title: s.t('bot_settings_other'), children: [
              toggle('bot_business', type.canConnectToBusiness, (on) => td.BotSettingCanConnectToBusiness(canConnectToBusiness: on)),
              toggle('bot_manage_bots', type.canManageBots, (on) => td.BotSettingCanManageBots(canManageBots: on)),
              // Telegram doesn't report the current value of these two, so they are set explicitly.
              ListTile(
                title: Text(s.t('bot_talk_to_bots')),
                onTap: () async {
                  final on = await pickOption<bool>(context, s.t('bot_talk_to_bots'), {true: s.t('on'), false: s.t('off')}, null);
                  if (on != null && context.mounted) await _set(context, account, td.BotSettingCanCommunicateWithBots(canCommunicateWithBots: on));
                },
              ),
              ListTile(
                title: Text(s.t('bot_callback_mode')),
                subtitle: Text(s.t('bot_callback_mode_hint')),
                onTap: () async {
                  final mode = await pickOption<String>(context, s.t('bot_callback_mode'),
                      {'default': s.t('bot_callback_default'), 'inline': s.t('bot_callback_inline'), 'auto': s.t('bot_callback_auto')}, null);
                  if (mode == null || !context.mounted) return;
                  final td.BotCallbackQueryMode value = switch (mode) {
                    'inline' => const td.BotCallbackQueryModeInline(),
                    'auto' => const td.BotCallbackQueryModeAuto(),
                    _ => const td.BotCallbackQueryModeDefault(),
                  };
                  await _set(context, account, td.BotSettingCallbackQueryMode(mode: value));
                },
              ),
            ]),
            const SizedBox(height: 24),
          ]);
        },
      ),
    );
  }
}
