import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../core/formatters.dart';
import '../../core/tdlib/td_client.dart';
import '../../l10n/strings.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart';
import '../settings/privacy_screen.dart';
import 'story_archive.dart';
import 'story_extras.dart' show editStoryCover;

/// Picks an audio file to attach to a story; Telegram plays up to its first 60 seconds.
Future<td.InputAudio?> pickStoryMusic(BuildContext context) async {
  final picked = await FilePicker.pickFiles(type: FileType.audio);
  final file = picked.singleOrNull;
  final path = file?.path;
  if (file == null || path == null) return null;
  final name = file.name;
  final dot = name.lastIndexOf('.');
  return td.InputAudio(
    audio: td.InputFileLocal(path: path),
    albumCoverThumbnail: null,
    duration: 0,
    title: dot > 0 ? name.substring(0, dot) : name,
    performer: '',
  );
}

/// Story "⋮" menu. Returns true when the story was deleted and the viewer should move on.
Future<bool> showStoryMenu(BuildContext context, TelegramAccount account, td.Story story) async {
  final s = context.s;
  final mine = story.posterChatId == account.myId;
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (icon, key, value) in <(IconData, String, String)>[
              if (story.canGetInteractions) (Icons.visibility_rounded, 'story_viewers', 'viewers'),
              if (story.canGetStatistics) (Icons.insights_rounded, 'statistics', 'stats'),
              if (story.canBeEdited) (Icons.edit_rounded, 'story_edit_caption', 'caption'),
              if (story.canBeEdited && story.content is td.StoryContentVideo) (Icons.image_outlined, 'story_cover', 'cover'),
              if (story.canBeEdited) (Icons.music_note_outlined, story.music == null ? 'story_music_add' : 'story_music_change', 'music'),
              if (story.canBeEdited && story.music != null) (Icons.music_off_outlined, 'story_music_remove', 'music_off'),
              if (story.canSetPrivacySettings) (Icons.lock_outline_rounded, 'story_privacy', 'privacy'),
              if (story.canToggleIsPostedToChatPage)
                (story.isPostedToChatPage ? Icons.bookmark_remove_outlined : Icons.bookmark_add_outlined,
                    story.isPostedToChatPage ? 'story_unpin_profile' : 'story_pin_profile', 'profile'),
              if (!mine) (Icons.visibility_off_rounded, 'story_stealth', 'stealth'),
              if (!mine) (Icons.archive_outlined, 'story_hide_chat', 'hide'),
              if (!mine) (Icons.flag_outlined, 'report', 'report'),
              if (story.canBeDeleted) (Icons.delete_rounded, 'delete', 'delete'),
            ])
              ListTile(
                leading: Icon(icon, color: value == 'delete' ? Theme.of(context).colorScheme.error : null),
                title: Text(s.t(key), style: value == 'delete' ? TextStyle(color: Theme.of(context).colorScheme.error) : null),
                onTap: () => Navigator.pop(context, value),
              ),
          ],
        ),
      ),
    ),
  );
  if (action == null || !context.mounted) return false;
  switch (action) {
    case 'viewers':
      await showStoryViewers(context, account, story);
    case 'cover':
      await editStoryCover(context, account, story);
    case 'music' || 'music_off':
      final music = action == 'music' ? await pickStoryMusic(context) : null;
      if (action == 'music' && music == null || !context.mounted) return false;
      final done = await guard(context, () async {
        await account.send<td.Ok>(td.EditStoryMusic(storyPosterChatId: story.posterChatId, storyId: story.id, music: music));
        return true;
      });
      if (done == true && context.mounted) showToast(context, s.t('done'));
    case 'stats':
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StoryStatisticsScreen(story: story)));
    case 'caption':
      final text = await promptText(context, title: s.t('story_edit_caption'), label: s.t('caption'), initial: story.caption.text);
      if (text != null && context.mounted) {
        await guard(context, () => account.send<td.Ok>(td.EditStory(
              storyPosterChatId: story.posterChatId,
              storyId: story.id,
              content: null,
              areas: null,
              caption: td.FormattedText(text: text, entities: const []),
            )));
      }
    case 'privacy':
      final options = <String, String>{'everyone': s.t('everybody'), 'contacts': s.t('my_contacts'), 'close': s.t('close_friends')};
      final chosen = await pickOption(context, s.t('story_privacy'), options, null);
      if (chosen == null || !context.mounted) return false;
      final td.StoryPrivacySettings privacy = switch (chosen) {
        'contacts' => const td.StoryPrivacySettingsContacts(exceptUserIds: []),
        'close' => const td.StoryPrivacySettingsCloseFriends(),
        _ => const td.StoryPrivacySettingsEveryone(exceptUserIds: []),
      };
      await guard(context, () => account.send<td.Ok>(td.SetStoryPrivacySettings(storyId: story.id, privacySettings: privacy)));
    case 'profile':
      await guard(
        context,
        () => account.send<td.Ok>(td.ToggleStoryIsPostedToChatPage(storyPosterChatId: story.posterChatId, storyId: story.id, isPostedToChatPage: !story.isPostedToChatPage)),
      );
    case 'stealth':
      final ok = await guard(context, () async {
        await account.send<td.Ok>(const td.ActivateStoryStealthMode());
        return true;
      });
      if (ok == true && context.mounted) showToast(context, s.t('story_stealth_on'));
    case 'hide':
      await guard(context, () => account.send<td.Ok>(td.SetChatActiveStoriesList(chatId: story.posterChatId, storyList: const td.StoryListArchive())));
      if (context.mounted) showToast(context, s.t('story_hidden_chat'));
    case 'report':
      await _report(context, account, story);
    case 'delete':
      final ok = await confirm(context, title: s.t('story_delete_confirm'), destructive: true);
      if (!ok || !context.mounted) return false;
      final done = await guard(context, () async {
        await account.send<td.Ok>(td.DeleteStory(storyPosterChatId: story.posterChatId, storyId: story.id));
        return true;
      });
      return done == true;
  }
  return false;
}

/// "👁 views ♥ reactions" of a story the user may see interactions for.
class StoryStats extends StatelessWidget {
  const StoryStats({super.key, required this.interaction, required this.color, required this.size});

  final td.StoryInteractionInfo interaction;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: color, fontSize: size * 0.8, fontWeight: FontWeight.w600);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.visibility_rounded, color: color, size: size),
      const SizedBox(width: 4),
      Text(formatCount(interaction.viewCount), style: style),
      if (interaction.reactionCount > 0) ...[
        const SizedBox(width: 10),
        Icon(Icons.favorite_rounded, color: Colors.redAccent, size: size),
        const SizedBox(width: 4),
        Text(formatCount(interaction.reactionCount), style: style),
      ],
    ]);
  }
}

/// Who viewed the story and who reacted (their emoji on the right); only its poster or the channel's admins can see this.
Future<void> showStoryViewers(BuildContext context, TelegramAccount account, td.Story story) async {
  final s = context.s;
  final result = await guard(
    context,
    // The user's own stories list viewers; a channel's or group's stories list reactions and reposts.
    () => account.send<td.StoryInteractions>(story.posterChatId == account.myId
        ? td.GetStoryInteractions(
            storyId: story.id,
            query: '',
            onlyContacts: false,
            preferForwards: false,
            preferWithReaction: true,
            offset: '',
            limit: 100,
          )
        : td.GetChatStoryInteractions(storyPosterChatId: story.posterChatId, storyId: story.id, reactionType: null, preferForwards: false, offset: '', limit: 100)),
  );
  if (result == null || !context.mounted) return;
  // The story's own counter: past 24 hours Telegram lists only reactors to non-Premium users.
  final views = story.interactionInfo?.viewCount ?? result.totalCount;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              [
                s.count('views', views),
                if (result.totalReactionCount > 0) '${s.t('reactions')}: ${result.totalReactionCount}',
              ].join(' · '),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (result.totalCount < views)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(s.t('story_viewers_partial'), style: TextStyle(color: Theme.of(context).hintColor)),
            ),
          if (result.interactions.isEmpty && views == 0) Padding(padding: const EdgeInsets.all(16), child: Text(s.t('seen_nobody'))),
          for (final item in result.interactions)
            ListTile(
              leading: switch (item.actorId) {
                td.MessageSenderUser(:final userId) => UserAvatar(userId: userId, size: 40, showOnline: false),
                td.MessageSenderChat(:final chatId) => ChatAvatar(chatId: chatId, size: 40, showOnline: false),
                _ => const SizedBox.square(dimension: 40),
              },
              title: Text(account.senderName(item.actorId)),
              subtitle: Text(formatChatTime(item.interactionDate, s.locale)),
              trailing: switch (item.type) {
                td.StoryInteractionTypeView(chosenReactionType: td.ReactionTypeEmoji(:final emoji)) => Text(emoji, style: const TextStyle(fontSize: 20)),
                td.StoryInteractionTypeForward() || td.StoryInteractionTypeRepost() => const Icon(Icons.repeat_rounded),
                _ => null,
              },
            ),
        ],
      ),
    ),
  );
}

Future<void> _report(BuildContext context, TelegramAccount account, td.Story story) async {
  final s = context.s;
  var optionId = '';
  var text = '';
  for (var step = 0; step < 6; step++) {
    final td.ReportStoryResult result;
    try {
      result = await account.send<td.ReportStoryResult>(td.ReportStory(storyPosterChatId: story.posterChatId, storyId: story.id, optionId: optionId, text: text));
    } on TdException catch (error) {
      if (context.mounted) showError(context, error);
      return;
    }
    if (!context.mounted) return;
    switch (result) {
      case td.ReportStoryResultOptionRequired(:final title, :final options):
        final chosen = await pickOption(context, title, {for (final o in options) o.id: o.text}, null);
        if (chosen == null) return;
        optionId = chosen;
      case td.ReportStoryResultTextRequired(optionId: final id):
        final details = await promptText(context, title: s.t('report_details'), label: s.t('report_details_hint'));
        if (details == null) return;
        optionId = id;
        text = details;
      default:
        showToast(context, s.t('report_sent'));
        return;
    }
  }
}
