import 'package:flutter/material.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/transitions.dart';
import '../theme/ember.dart';
import 'poster_card.dart';

/// A titled, horizontally scrolling row of cards. Loads its items when first built (so rows far
/// down the page cost nothing until reached) and shows a quiet placeholder meanwhile.
class MediaRow extends StatefulWidget {
  const MediaRow({
    super.key,
    required this.title,
    required this.load,
    required this.onOpen,
    this.wide = false,
    this.height = 210,
    this.showProgress = false,
    this.hideWhenEmpty = true,
    this.onFocusItem,
    this.autofocusFirst = false,
    this.horizontalPadding = 42,
  });

  final String title;
  final Future<List<BaseItem>> Function() load;
  final void Function(BaseItem item) onOpen;
  final bool wide;
  final double height;
  final bool showProgress;
  final bool hideWhenEmpty;
  final void Function(BaseItem item)? onFocusItem;
  final bool autofocusFirst;

  /// Left/right inset of the row's cards; the heading sits 12 px further in (over the card artwork).
  final double horizontalPadding;

  @override
  State<MediaRow> createState() => _MediaRowState();
}

class _MediaRowState extends State<MediaRow> with AutomaticKeepAliveClientMixin {
  late final Future<List<BaseItem>> _items = _load();

  Future<List<BaseItem>> _load() async {
    final items = await widget.load();
    if (mounted) await afterPageTransition(context); // don't add artwork while the page is sliding in
    return items;
  }

  /// Keep a row's items and sideways position when it scrolls off the page, so coming back to it
  /// (or returning from a title) finds it as it was, and shuffled rows don't reshuffle.
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final api = AppScope.of(context).api;
    return FutureBuilder<List<BaseItem>>(
      future: _items,
      builder: (context, snap) {
        final items = snap.data;
        if (items != null && items.isEmpty && widget.hideWhenEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(widget.horizontalPadding + 12, 0, 48, 2),
                child: Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
              ),
              SizedBox(
                height: widget.height + 12 + 44,
                child: items == null
                    ? const SizedBox.shrink()
                    : FocusTraversalGroup(
                        policy: ReadingOrderTraversalPolicy(),
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
                          itemCount: items.length,
                          itemBuilder: (context, i) {
                            final it = items[i];
                            final caption = it.isEpisode ? (it.seriesName ?? it.name) : it.name;
                            final sub = it.isEpisode ? '${it.episodeCode ?? ''}  ${it.name}'.trim() : (it.officialRating ?? (it.productionYear?.toString() ?? ''));
                            final pct = widget.showProgress ? it.userData?.playedPercentage : null;
                            return PosterCard(
                              item: it,
                              wide: widget.wide,
                              height: widget.height,
                              autofocus: widget.autofocusFirst && i == 0,
                              imageUrl: widget.wide
                                  ? (api.backdropUrl(it, maxWidth: 640) ?? api.posterUrl(it, maxHeight: 400))
                                  : api.posterUrl(it, maxHeight: 420),
                              progress: pct == null ? null : pct / 100,
                              caption: caption,
                              subcaption: sub,
                              onOpen: () => widget.onOpen(it),
                              onFocus: widget.onFocusItem == null ? null : () => widget.onFocusItem!(it),
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Grey text used while something loads or when a row has nothing to say.
class Muted extends StatelessWidget {
  const Muted(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: const TextStyle(color: Ember.textMuted));
}
