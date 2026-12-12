import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../l10n/strings.dart';
import 'screen_effects.dart';

/// Party mode in a group: someone starts it with an ordinary text message that ends in an invisible marker,
/// so other apps just see "Party mode on 🎉". UZARO shows floating stickers, a colour wash and bursts while it lasts.
const _startMarker = '⁠⁣⁠';
const _endMarker = '⁣⁠⁣';

/// A party ends by itself after this long without a new start message.
const partyLength = Duration(hours: 6);

String partyStartText(Strings s) => '${s.t('party_on')} 🎉$_startMarker';
String partyEndText(Strings s) => '${s.t('party_off')}$_endMarker';

/// True for a start message, false for an end message, null for anything else.
bool? partyToggleOf(td.Message message) => switch (message.content) {
      td.MessageText(:final text) when text.text.endsWith(_startMarker) => true,
      td.MessageText(:final text) when text.text.endsWith(_endMarker) => false,
      _ => null,
    };

/// Whether the newest party message among [newestFirst] started a party that is still running at [now].
bool isPartyActive(Iterable<td.Message> newestFirst, DateTime now) {
  for (final message in newestFirst.take(300)) {
    final toggle = partyToggleOf(message);
    if (toggle == null) continue;
    final started = DateTime.fromMillisecondsSinceEpoch(message.date * 1000);
    return toggle && now.difference(started) < partyLength;
  }
  return false;
}

/// A lone emoji sent during a party bursts on every UZARO screen in the chat.
ScreenEffect? partyEffectForEmoji(String emoji) => switch (emoji.replaceAll('️', '')) {
      '🎉' || '🥳' || '🎊' => ScreenEffect.confetti,
      '❤' || '💖' || '😍' => ScreenEffect.hearts,
      '🔥' || '💃' => ScreenEffect.fire,
      _ => null,
    };

const partyTints = [Color(0xFFFF4F9A), Color(0xFFFFB13B), Color(0xFF39D2A0), Color(0xFF4FA8FF), Color(0xFFA56BFF)];
const partyBursts = ['🎉', '❤️', '🔥'];

/// Floating party stickers over a slow colour wash, behind the messages. Never takes touches.
class PartyBackdrop extends StatefulWidget {
  const PartyBackdrop({super.key, required this.tint});

  final Color tint;

  @override
  State<PartyBackdrop> createState() => _PartyBackdropState();
}

class _PartyBackdropState extends State<PartyBackdrop> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(vsync: this, duration: const Duration(seconds: 12))..repeat();

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) _clock.stop();
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(size: Size.infinite, painter: _PartyPainter(_clock, widget.tint)),
      ),
    );
  }
}

class _PartyPainter extends CustomPainter {
  _PartyPainter(this.clock, this.tint) : super(repaint: clock);

  final Animation<double> clock;
  final Color tint;

  static const _stickers = ['🪩', '🎈', '🎉', '🥳', '💃', '🎶', '✨', '🍾', '🎊'];
  // Fixed spots (unit coordinates) so the stickers stay put and only bob.
  static const _spots = [
    Offset(0.12, 0.08), Offset(0.82, 0.1), Offset(0.5, 0.05), Offset(0.06, 0.32), Offset(0.9, 0.36),
    Offset(0.2, 0.6), Offset(0.78, 0.62), Offset(0.1, 0.86), Offset(0.88, 0.84),
  ];
  static final _glyphs = <String, TextPainter>{};

  static TextPainter _glyph(String emoji) => _glyphs.putIfAbsent(
        emoji,
        () => TextPainter(text: TextSpan(text: emoji, style: const TextStyle(fontSize: 30)), textDirection: TextDirection.ltr)..layout(),
      );

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value * 2 * math.pi;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment(math.cos(t), math.sin(t)),
          end: Alignment(-math.cos(t), -math.sin(t)),
          colors: [tint.withValues(alpha: 0.28), tint.withValues(alpha: 0.05), Colors.white.withValues(alpha: 0.12)],
        ).createShader(rect),
    );
    for (var i = 0; i < _spots.length; i++) {
      final glyph = _glyph(_stickers[i % _stickers.length]);
      final bob = math.sin(t * 2 + i) * 8;
      final tilt = math.sin(t + i * 1.7) * 0.25;
      canvas.save();
      canvas.translate(_spots[i].dx * size.width, _spots[i].dy * size.height + bob);
      canvas.rotate(tilt);
      glyph.paint(canvas, Offset(-glyph.width / 2, -glyph.height / 2));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PartyPainter oldDelegate) => oldDelegate.tint != tint;
}

/// The party toolbar: bursts that every UZARO member sees, a colour for this screen, and "end party".
class PartyBar extends StatelessWidget {
  const PartyBar({super.key, required this.tint, required this.onBurst, required this.onTint, required this.onEnd});

  final Color tint;
  final void Function(String emoji) onBurst;
  final void Function(Color color) onTint;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Material(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.92),
      elevation: 3,
      borderRadius: BorderRadius.circular(28),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final emoji in partyBursts)
            IconButton(
              tooltip: s.t('party_burst'),
              onPressed: () => onBurst(emoji),
              icon: Text(emoji, style: const TextStyle(fontSize: 20)),
            ),
          PopupMenuButton<Color>(
            tooltip: s.t('party_color'),
            icon: Icon(Icons.palette_rounded, color: tint),
            onSelected: onTint,
            itemBuilder: (_) => [
              for (final color in partyTints) PopupMenuItem(value: color, child: CircleAvatar(radius: 12, backgroundColor: color)),
            ],
          ),
          IconButton(tooltip: s.t('party_end'), onPressed: onEnd, icon: const Icon(Icons.stop_circle_outlined)),
        ]),
      ),
    );
  }
}

/// Explains party mode before starting it. True to start.
Future<bool> confirmPartyStart(BuildContext context) async {
  final s = context.s;
  final start = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('🪩', style: TextStyle(fontSize: 48)),
          const SizedBox(height: 8),
          Text(s.t('party_mode'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(s.t('party_hint'), textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor)),
          const SizedBox(height: 16),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(s.t('party_start')))),
        ]),
      ),
    ),
  );
  return start ?? false;
}
