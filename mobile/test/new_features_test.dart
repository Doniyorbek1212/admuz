import 'package:flutter_test/flutter_test.dart';
import 'package:sado/features/chat/before_after.dart';
import 'package:sado/features/chat/media_notes.dart';
import 'package:sado/features/chat/party_mode.dart';
import 'package:sado/features/profile/group_rules.dart';
import 'package:tdlib_ex/td_api.dart' as td;

td.Message _text(String text, {int date = 0, List<td.TextEntity> entities = const [], td.MessageReplyTo? replyTo}) =>
    td.Message.fromJson({
      '@type': 'message',
      'id': 1,
      'chat_id': 1,
      'date': date,
      'sender_id': {'@type': 'messageSenderUser', 'user_id': 7},
      'content': {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': text, 'entities': [for (final e in entities) e.toJson()]},
      },
      if (replyTo != null) 'reply_to': replyTo.toJson(),
    })!;

void main() {
  group('group rules', () {
    test('compose then parse keeps the intro, the rules and the accept flag', () {
      const rules = GroupRules(intro: 'Film photography in Berlin', rules: ['Be kind', 'No ads'], askToAccept: true);
      final description = composeGroupDescription(rules, 'Rules');
      expect(description, startsWith('Film photography in Berlin\n\n📋 Rules'));
      final parsed = parseGroupRules(description);
      expect(parsed.intro, 'Film photography in Berlin');
      expect(parsed.rules, ['Be kind', 'No ads']);
      expect(parsed.askToAccept, isTrue);
    });

    test('a description without a rules block has no rules', () {
      final parsed = parseGroupRules('Just a group\n1. not a rule list');
      expect(parsed.isEmpty, isTrue);
      expect(parsed.intro, 'Just a group\n1. not a rule list');
    });

    test('removing every rule leaves only the intro', () {
      expect(composeGroupDescription(const GroupRules(intro: 'About', rules: ['  '], askToAccept: true), 'Rules'), 'About');
    });
  });

  group('party mode', () {
    test('a recent start keeps the party on, an end or an old start does not', () {
      final now = DateTime(2026, 12, 12, 12);
      int at(Duration ago) => now.subtract(ago).millisecondsSinceEpoch ~/ 1000;
      // Strings only need the marker, so the plain words stand in for translations here.
      final start = _text('Party mode on 🎉⁠⁣⁠', date: at(const Duration(hours: 1)));
      final end = _text('Party mode over⁣⁠⁣', date: at(const Duration(minutes: 5)));
      final old = _text('Party mode on 🎉⁠⁣⁠', date: at(const Duration(hours: 7)));
      expect(isPartyActive([start], now), isTrue);
      expect(isPartyActive([end, start], now), isFalse);
      expect(isPartyActive([old], now), isFalse);
      expect(isPartyActive([_text('hi')], now), isFalse);
    });

    test('party bursts ignore the emoji variation selector', () {
      expect(partyEffectForEmoji('❤️'), isNotNull);
      expect(partyEffectForEmoji('🙂'), isNull);
    });
  });

  test('a reply starting with a media timestamp is a video note', () {
    final reply = _text(
      '0:42 Put our logo here',
      entities: [const td.TextEntity(offset: 0, length: 4, type: td.TextEntityTypeMediaTimestamp(mediaTimestamp: 42))],
    );
    final note = mediaNoteOf(reply);
    expect(note?.seconds, 42);
    expect(note?.text, 'Put our logo here');
    expect(mediaNoteOf(_text('no timestamp')), isNull);
  });

  test('the before/after marker is invisible and detectable', () {
    final caption = withBeforeAfterMarker('Sulak');
    expect(caption.endsWith(beforeAfterMarker), isTrue);
    expect(caption.replaceAll(beforeAfterMarker, ''), 'Sulak');
  });
}
