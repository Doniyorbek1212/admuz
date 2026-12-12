import 'package:flutter/material.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../l10n/strings.dart';
import '../../widgets/common.dart';
import 'media_gallery.dart' show openMediaGallery;
import 'message_content.dart' show bestPhotoSize;

/// Invisible tail on the first caption of a two-photo album sent with "Send as Before / After".
/// Telegram keeps zero-width characters, so other apps show an ordinary album and UZARO shows the slider.
const beforeAfterMarker = '⁠​⁠';

String withBeforeAfterMarker(String caption) => '$caption$beforeAfterMarker';

/// A two-photo album (oldest first) whose first caption carries [beforeAfterMarker].
bool isBeforeAfter(List<td.Message> album) =>
    album.length == 2 &&
    album.every((m) => m.content is td.MessagePhoto) &&
    album.any((m) => (m.content as td.MessagePhoto).caption.text.endsWith(beforeAfterMarker));

/// "Before" on the left of a draggable divider, "After" on the right, as in Telegram's comparison posts.
class BeforeAfterView extends StatefulWidget {
  const BeforeAfterView({super.key, required this.album, required this.maxWidth});

  /// Oldest first: the first photo is "before".
  final List<td.Message> album;
  final double maxWidth;

  @override
  State<BeforeAfterView> createState() => _BeforeAfterViewState();
}

class _BeforeAfterViewState extends State<BeforeAfterView> {
  double _split = 0.5;

  @override
  Widget build(BuildContext context) {
    final before = (widget.album[0].content as td.MessagePhoto).photo;
    final after = (widget.album[1].content as td.MessagePhoto).photo;
    final beforeSize = bestPhotoSize(before, target: 1280);
    final afterSize = bestPhotoSize(after, target: 1280);
    if (beforeSize == null || afterSize == null) return const SizedBox.shrink();
    final ratio = afterSize.height > 0 ? (afterSize.width / afterSize.height).clamp(0.6, 1.8) : 1.0;
    final width = widget.maxWidth;
    final height = width / ratio;
    final s = context.s;
    return SizedBox(
      width: width,
      height: height,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (details) => setState(() => _split = (_split + details.delta.dx / width).clamp(0.0, 1.0)),
        onTapUp: (details) => openMediaGallery(context, widget.album[details.localPosition.dx < width * _split ? 0 : 1]),
        child: Stack(
          fit: StackFit.expand,
          children: [
            TdImage(file: afterSize.photo, minithumbnail: after.minithumbnail, fit: BoxFit.cover),
            ClipRect(
              clipper: _LeftClipper(_split),
              child: TdImage(file: beforeSize.photo, minithumbnail: before.minithumbnail, fit: BoxFit.cover),
            ),
            Positioned(left: width * _split - 1, top: 0, bottom: 0, child: Container(width: 2, color: Colors.white)),
            Positioned(
              left: width * _split - 18,
              top: height / 2 - 18,
              child: Semantics(
                label: '${s.t('before')} / ${s.t('after')}',
                slider: true,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: [BoxShadow(blurRadius: 6, color: Colors.black38)]),
                  child: const Icon(Icons.code_rounded, size: 20, color: Colors.black87),
                ),
              ),
            ),
            Positioned(left: 8, top: 8, child: _Label(s.t('before'))),
            Positioned(right: 8, top: 8, child: _Label(s.t('after'))),
          ],
        ),
      ),
    );
  }
}

class _LeftClipper extends CustomClipper<Rect> {
  const _LeftClipper(this.split);

  final double split;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * split, size.height);

  @override
  bool shouldReclip(_LeftClipper oldClipper) => oldClipper.split != split;
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600)),
      );
}
