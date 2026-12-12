import 'package:flutter/material.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../core/formatters.dart';
import '../../core/tdlib/td_client.dart';
import '../../l10n/strings.dart';
import '../../state/actions.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart' show guard;
import '../settings/privacy_screen.dart' show promptText;

/// A note pinned to a moment of a video: a reply to the video that starts with a media timestamp ("0:42 Put our
/// logo here"). Telegram itself makes such timestamps tappable, so the notes work in every app.
@immutable
class MediaNote {
  const MediaNote({required this.seconds, required this.text, required this.sender});

  final int seconds;
  final String text;
  final td.MessageSender sender;
}

/// The note in [reply], or null when it does not start with a media timestamp.
MediaNote? mediaNoteOf(td.Message reply) {
  if (reply.content case td.MessageText(:final text)) {
    for (final entity in text.entities) {
      if (entity.offset != 0) continue;
      if (entity.type case td.TextEntityTypeMediaTimestamp(:final mediaTimestamp)) {
        return MediaNote(seconds: mediaTimestamp, text: text.text.substring(entity.length).trim(), sender: reply.senderId);
      }
    }
  }
  return null;
}

/// Notes on [media] among the newest messages of its chat, oldest moment first.
Future<List<MediaNote>> loadMediaNotes(TelegramAccount account, td.Message media) async {
  try {
    final history = await account.send<td.Messages>(td.GetChatHistory(chatId: media.chatId, fromMessageId: 0, offset: 0, limit: 100, onlyLocal: false));
    final notes = [
      for (final message in history.messages?.nonNulls ?? const <td.Message>[])
        if (message.replyTo case td.MessageReplyToMessage(:final messageId) when messageId == media.id) ?mediaNoteOf(message),
    ];
    return notes..sort((a, b) => a.seconds.compareTo(b.seconds));
  } on TdException catch (error) {
    debugPrint('media notes unavailable: $error');
    return const [];
  }
}

/// Asks for the note and sends it as a reply to [media] at [at]. True when sent.
Future<bool> addMediaNote(BuildContext context, TelegramAccount account, td.Message media, Duration at) async {
  final s = context.s;
  final stamp = formatDuration(at);
  final note = (await promptText(context, title: s.t('media_note_add'), label: s.t('media_note_hint', {'time': stamp}), maxLength: 300))?.trim();
  if (note == null || note.isEmpty || !context.mounted) return false;
  final text = td.FormattedText(
    text: '$stamp $note',
    entities: [td.TextEntity(offset: 0, length: stamp.length, type: td.TextEntityTypeMediaTimestamp(mediaTimestamp: at.inSeconds))],
  );
  final sent = await guard(context, () => account.sendContent(media.chatId, td.InputMessageText(text: text, linkPreviewOptions: null, clearDraft: false), replyToId: media.id));
  return sent != null;
}

/// The notes as chips above the seek bar; the one at the current moment is highlighted. Tap to jump there.
class MediaNotesStrip extends StatelessWidget {
  const MediaNotesStrip({super.key, required this.notes, required this.position, required this.onSeek, required this.senderName});

  final List<MediaNote> notes;
  final Duration position;
  final void Function(Duration at) onSeek;
  final String Function(td.MessageSender sender) senderName;

  @override
  Widget build(BuildContext context) {
    if (notes.isEmpty) return const SizedBox.shrink();
    final now = position.inSeconds;
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          for (final note in notes)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ActionChip(
                backgroundColor: now >= note.seconds && now < note.seconds + 3 ? Colors.blueAccent : Colors.black54,
                side: BorderSide.none,
                label: Text(
                  '${formatDuration(Duration(seconds: note.seconds))}  ${senderName(note.sender)}: ${note.text}',
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onPressed: () => onSeek(Duration(seconds: note.seconds)),
              ),
            ),
        ],
      ),
    );
  }
}
