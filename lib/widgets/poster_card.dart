import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/disk_cache.dart';
import '../api/api.dart';
import '../app/form_factor.dart';
import '../theme/ember.dart';

/// One card in a row: artwork with rounded corners, a white outline and a slight lift when it has
/// focus, and a caption that appears only under the focused card. Poster (2:3) or wide (16:9).
class PosterCard extends StatefulWidget {
  const PosterCard({
    super.key,
    required this.item,
    required this.imageUrl,
    required this.onOpen,
    this.wide = false,
    this.height = 210,
    this.progress,
    this.caption,
    this.subcaption,
    this.onFocus,
    this.autofocus = false,
    this.overlayLabel,
    this.captionMode = CaptionMode.focused,
  });

  final BaseItem item;
  final Uri? imageUrl;
  final VoidCallback onOpen;
  final bool wide;
  final double height;
  final double? progress;
  final String? caption;
  final String? subcaption;
  final VoidCallback? onFocus;
  final bool autofocus;

  /// A name drawn over the bottom of the artwork (for tiles whose picture doesn't say what they are).
  final String? overlayLabel;

  /// When the caption under the artwork shows.
  final CaptionMode captionMode;

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _focused = false;
  bool _byMouse = false; // the focus came from the pointer: don't scroll the card under it
  final _node = FocusNode();

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.wide ? widget.height * 16 / 9 : widget.height * 2 / 3;
    // Pointing at a card selects it, exactly as arrowing onto it does: outline, lift and caption.
    return MouseRegion(
      onEnter: (_) {
        if (_node.hasFocus) return;
        _byMouse = true;
        _node.requestFocus();
      },
      child: Focus(
        focusNode: _node,
        autofocus: widget.autofocus && !phoneLayout, // (a phone has no selection to start from)
        onFocusChange: (f) {
          setState(() => _focused = f);
          if (f) {
            widget.onFocus?.call();
            if (!_byMouse)
              Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
          }
          _byMouse = false;
        },
        onKeyEvent: (node, e) {
          if (e is KeyDownEvent && (e.logicalKey.keyLabel == 'Enter' || e.logicalKey.keyLabel == ' ')) {
            widget.onOpen();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Builder(
          builder: (context) {
            return GestureDetector(
              onTap: () {
                if (!phoneLayout) Focus.of(context).requestFocus(); // (a touch leaves no highlight behind)
                widget.onOpen();
              },
              child: SizedBox(
                width: w + 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(6),
                      child: AnimatedScale(
                        scale: _focused ? 1.06 : 1,
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOut,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: w,
                          height: widget.height,
                          decoration: BoxDecoration(
                            color: Ember.raised,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: _focused ? Ember.white : Colors.transparent, width: 3),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (widget.imageUrl != null)
                                Image(image: cachedImage(widget.imageUrl.toString()),
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) =>
                                      const Center(child: Icon(Icons.movie_outlined, color: Ember.textMuted, size: 36)),
                                )
                              else
                                Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text(
                                      widget.item.name,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: Ember.textMuted),
                                    ),
                                  ),
                                ),
                              if (widget.overlayLabel != null)
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.fromLTRB(8, 36, 8, 12),
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [Colors.transparent, Color(0xF0000000)],
                                      ),
                                    ),
                                    child: FittedLabel(widget.overlayLabel!.toUpperCase()),
                                  ),
                                ),
                              if (widget.progress != null)
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(2),
                                      child: LinearProgressIndicator(
                                        value: widget.progress,
                                        minHeight: 4,
                                        backgroundColor: Colors.white24,
                                        color: Ember.accent,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (widget.captionMode != CaptionMode.never)
                    AnimatedOpacity(
                      opacity: _focused || widget.captionMode == CaptionMode.always ? 1 : 0,
                      duration: const Duration(milliseconds: 160),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 6, top: 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.caption ?? widget.item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: Ember.textFont,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: Ember.white,
                              ),
                            ),
                            Text(
                              widget.subcaption ?? widget.item.officialRating ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontFamily: Ember.textFont, fontSize: 13, color: Ember.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// When a card's caption (title and a detail) shows under its artwork.
enum CaptionMode {
  /// Under the selected card only (the laptop: arrows or the pointer select).
  focused,

  /// Always (on a phone, under the wide cards whose picture doesn't name the episode).
  always,

  /// Never, and no room is kept for it (posters on a phone, which carry their title).
  never,
}

/// A name over a tile's artwork, as large as fits: up to 30 px, made smaller until every word sits
/// whole on its line and the name takes two lines at most (so "DOCUMENTARY" or "SCIENCE FICTION"
/// stay readable on a narrow phone tile instead of breaking inside a word).
class FittedLabel extends StatelessWidget {
  const FittedLabel(this.text, {super.key, this.maxSize = 30, this.minSize = 11});

  final String text;
  final double maxSize;
  final double minSize;

  static TextStyle styleAt(double size) => TextStyle(fontFamily: Ember.titleFont, fontSize: size, height: 1, color: Ember.white, letterSpacing: size / 30);

  /// The largest size from [maxSize] down at which [text] fits [width] as described above.
  static double fitSize(String text, double width, {double maxSize = 30, double minSize = 11, TextScaler textScaler = TextScaler.noScaling}) {
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    for (var size = maxSize; size > minSize; size -= 1) {
      final style = styleAt(size);
      double widthOf(String t) => (TextPainter(text: TextSpan(text: t, style: style), textDirection: TextDirection.ltr, textScaler: textScaler)..layout()).width;
      if (words.any((w) => widthOf(w) > width)) continue;
      final lines = (TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: textScaler)..layout(maxWidth: width)).computeLineMetrics().length;
      if (lines <= 2) return size;
    }
    return minSize;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      final size = fitSize(text, box.maxWidth, maxSize: maxSize, minSize: minSize, textScaler: scaler);
      return Text(text, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: styleAt(size));
    },
  );
}
