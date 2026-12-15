import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/seerr_client.dart';
import '../app/disk_cache.dart';
import '../app/form_factor.dart';
import '../theme/ember.dart';
import 'swipe_back.dart';

/// A horizontally scrolling shelf of Seerr/TMDB titles with request status pills and `FILM`/`TV`
/// tags. Used by Explore, Title detail ("Discover similar · Request via Seerr"), and Post-Watch.
class SeerrShelf extends StatelessWidget {
  const SeerrShelf({
    super.key,
    required this.title,
    required this.items,
    required this.onPick,
    this.horizontalPadding = 42,
    this.autofocusFirst = false,
  });

  final String title;
  final List<SeerrItem> items;
  final void Function(SeerrItem item) onPick;
  final double horizontalPadding;
  final bool autofocusFirst;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final phone = phoneLayout;
    final height = phone ? 168.0 : 210.0;
    final inset = phone ? gutter(0) - 6 : horizontalPadding;
    return RepaintBoundary(
      child: SwipeBack.rowArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(phone ? gutter(0) : horizontalPadding + 12, 0, phone ? gutter(0) : 48, 4),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge!.copyWith(fontSize: phone ? 18 : null),
              ),
            ),
            SizedBox(
              height: height + 58,
              child: FocusTraversalGroup(
                policy: ReadingOrderTraversalPolicy(),
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: inset),
                  itemCount: items.length,
                  itemBuilder: (context, i) => SeerrPosterCard(
                    item: items[i],
                    height: height,
                    autofocus: autofocusFirst && i == 0,
                    onPick: () => onPick(items[i]),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

/// One TMDB poster card inside a [SeerrShelf].
class SeerrPosterCard extends StatefulWidget {
  const SeerrPosterCard({
    super.key,
    required this.item,
    required this.onPick,
    this.height = 210,
    this.autofocus = false,
  });

  final SeerrItem item;
  final VoidCallback onPick;
  final double height;
  final bool autofocus;

  @override
  State<SeerrPosterCard> createState() => _SeerrPosterCardState();
}

class _SeerrPosterCardState extends State<SeerrPosterCard> {
  bool _focused = false;
  bool _byMouse = false;
  final _node = FocusNode();

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.height * 2 / 3;
    final it = widget.item;
    final poster = it.posterUrl;
    final pxH = artPixels(context, widget.height);
    final subParts = [
      if (it.year.isNotEmpty) it.year,
      if (it.rating > 0) '★ ${it.rating.toStringAsFixed(1)}',
    ];

    return RepaintBoundary(
      child: MouseRegion(
      onEnter: (_) {
        if (_node.hasFocus) return;
        _byMouse = true;
        _node.requestFocus();
      },
      child: Focus(
        focusNode: _node,
        autofocus: widget.autofocus && !phoneLayout,
        onFocusChange: (f) {
          setState(() => _focused = f);
          if (f && !_byMouse) {
            Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
          }
          _byMouse = false;
        },
        onKeyEvent: (node, e) {
          if (e is KeyDownEvent && (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter || e.logicalKey == LogicalKeyboardKey.space)) {
            widget.onPick();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Builder(
          builder: (context) {
            return GestureDetector(
              onTap: () {
                if (!phoneLayout) Focus.of(context).requestFocus();
                widget.onPick();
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
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: _focused ? Ember.white : Colors.white.withValues(alpha: 0.08), width: _focused ? 3 : 1),
                            boxShadow: _focused
                                ? [
                                    BoxShadow(color: Ember.accent.withValues(alpha: 0.45), blurRadius: 16, offset: const Offset(0, 6)),
                                    BoxShadow(color: Colors.black.withValues(alpha: 0.58), blurRadius: 16, offset: const Offset(0, 8)),
                                  ]
                                : null,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (poster != null)
                                Image(
                                  image: cachedImage(poster, maxHeight: pxH),
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) => _PosterPlaceholder(title: it.title),
                                )
                              else
                                _PosterPlaceholder(title: it.title),
                              Positioned(
                                left: 6,
                                top: 6,
                                child: SeerrStatusBadge(status: it.status),
                              ),
                              Positioned(
                                right: 6,
                                bottom: 6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xCC0E0E11),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    it.isTv ? 'TV' : 'FILM',
                                    style: TextStyle(
                                      fontFamily: Ember.textFont,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.6,
                                      color: Ember.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 6, right: 6, top: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            it.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: Ember.textFont,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: _focused ? Ember.white : Ember.text,
                            ),
                          ),
                          Text(
                            subParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: Ember.textFont,
                              fontSize: 12,
                              color: Ember.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
    );
  }
}

class _PosterPlaceholder extends StatelessWidget {
  const _PosterPlaceholder({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final letter = title.trim().isEmpty ? '?' : title.trim()[0].toUpperCase();
    return Center(
      child: Text(
        letter,
        style: TextStyle(fontFamily: Ember.titleFont, fontSize: 44, color: Ember.textMuted),
      ),
    );
  }
}

/// Status pill shown on Seerr cards and inside [SeerrRequestDialog].
class SeerrStatusBadge extends StatelessWidget {
  const SeerrStatusBadge({super.key, required this.status, this.hideUnrequested = false});

  final int status;
  final bool hideUnrequested;

  @override
  Widget build(BuildContext context) {
    final meta = SeerrClient.statusMeta(status);
    if (meta == null && hideUnrequested) return const SizedBox.shrink();

    final String label = meta?.text ?? '+ Request';
    final Color bg = switch (meta?.kind) {
      SeerrStatusKind.available => const Color(0xFF26A269),
      SeerrStatusKind.partial => const Color(0xFF3584E4),
      SeerrStatusKind.processing => const Color(0xFFE5A50A),
      SeerrStatusKind.pending => Ember.accent,
      null => const Color(0xC70E0E11),
    };
    final Color fg = switch (meta?.kind) {
      SeerrStatusKind.available || SeerrStatusKind.partial => Colors.white,
      SeerrStatusKind.processing => const Color(0xFF1C1D17),
      SeerrStatusKind.pending => Ember.onAccent,
      null => const Color(0xFFE4E6D6),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
        border: meta == null ? Border.all(color: Colors.white.withValues(alpha: 0.22)) : null,
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontFamily: Ember.textFont,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: fg,
        ),
      ),
    );
  }
}
