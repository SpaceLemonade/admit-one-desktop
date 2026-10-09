import 'package:flutter/material.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../theme/ember.dart';
import '../widgets/poster_card.dart';
import '../widgets/top_bar.dart';

/// A library as a poster grid: Movies, Shows, the Genres collections, or the titles inside one
/// genre. Seven across on a wide window (fewer when narrow), loaded a page at a time as you move
/// down, sorted by name. Arrows move the focus, Enter opens, Esc goes back.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.parent, required this.active, required this.onOpenItem, required this.onTopBar});

  final BaseItem parent;
  final TopBarItem active;
  final void Function(BaseItem item) onOpenItem;
  final void Function(TopBarItem item) onTopBar;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  static const _page = 100;
  final _items = <BaseItem>[];
  int? _total;
  bool _loading = false;
  BaseItem? _focused;

  bool get _isGenreList => widget.parent.collectionType == 'boxsets';

  @override
  void initState() {
    super.initState();
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || (_total != null && _items.length >= _total!)) return;
    _loading = true;
    final api = AppScope.of(context).api;
    final types = switch (widget.parent.collectionType) {
      'movies' => const ['Movie'],
      'tvshows' => const ['Series'],
      'boxsets' => const ['BoxSet'],
      _ => const <String>[],
    };
    final result = await api.items(
      parentId: widget.parent.id,
      includeItemTypes: types,
      recursive: widget.parent.collectionType == 'movies' || widget.parent.collectionType == 'tvshows',
      sortBy: const [SortBy.sortName],
      startIndex: _items.length,
      limit: _page,
    );
    if (!mounted) return;
    setState(() {
      _items.addAll(result.items);
      _total = result.totalRecordCount;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TopBar(active: widget.active, onSelect: widget.onTopBar),
          Padding(
            padding: const EdgeInsets.fromLTRB(54, 6, 54, 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text((_focused?.name ?? widget.parent.name).toUpperCase(),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.displayMedium),
                ),
                const SizedBox(width: 24),
                Text(_total == null ? '' : '$_total items', style: const TextStyle(color: Ember.textMuted, fontSize: 15)),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              final columns = (box.maxWidth / 190).floor().clamp(3, 8);
              final cardWidth = (box.maxWidth - 2 * 42) / columns - 12;
              final cardHeight = cardWidth * 3 / 2;
              return FocusTraversalGroup(
                policy: ReadingOrderTraversalPolicy(),
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n.metrics.pixels > n.metrics.maxScrollExtent - 1200) _loadMore();
                    return false;
                  },
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(42, 4, 42, 40),
                    scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      childAspectRatio: (cardWidth + 12) / (cardHeight + 12 + 44),
                    ),
                    itemCount: _items.length,
                    itemBuilder: (context, i) {
                      final it = _items[i];
                      return PosterCard(
                        item: it,
                        height: cardHeight,
                        autofocus: i == 0,
                        imageUrl: api.posterUrl(it, maxHeight: 600),
                        caption: it.name,
                        subcaption: _isGenreList ? '${it.childCount ?? ''} titles' : (it.officialRating ?? it.productionYear?.toString() ?? ''),
                        onOpen: () => widget.onOpenItem(it),
                        onFocus: () => setState(() => _focused = it),
                      );
                    },
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}
