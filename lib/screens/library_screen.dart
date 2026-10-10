import 'package:flutter/material.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/genres.dart';
import '../app/transitions.dart';
import '../theme/ember.dart';
import '../widgets/poster_card.dart';
import '../widgets/top_bar.dart';

/// A library as a poster grid: Movies, Shows, the Genres collections, or the titles inside one
/// genre. Seven across on a wide window (fewer when narrow), loaded a page at a time as you move
/// down, sorted by name. Arrows move the focus, Enter opens, Esc goes back.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, this.parent, this.allGenres = false, required this.active, required this.onOpenItem, required this.onTopBar})
      : assert(parent != null || allGenres);

  /// The library, genre collection or built-in genre to show.
  final BaseItem? parent;

  /// Show the server's built-in genres themselves (used when it has no curated Genres library).
  final bool allGenres;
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

  bool get _isGenreList => widget.allGenres || widget.parent?.collectionType == 'boxsets';
  String get _title => widget.allGenres ? 'Genres' : widget.parent!.name;

  @override
  void initState() {
    super.initState();
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || (_total != null && _items.length >= _total!)) return;
    _loading = true;
    final api = AppScope.of(context).api;
    final settled = afterPageTransition(context); // the grid's posters wait for the slide to finish
    if (widget.allGenres || widget.parent!.type == 'Genre') {
      final ItemsResult result;
      if (widget.allGenres) {
        final all = await api.genres(includeItemTypes: const ['Movie', 'Series']);
        result = ItemsResult(items: all, totalRecordCount: all.length, startIndex: 0);
      } else {
        result = await genreTitles(api, widget.parent!, startIndex: _items.length, limit: _page);
      }
      await settled;
      if (!mounted) return;
      setState(() {
        _items.addAll(result.items);
        _total = result.totalRecordCount;
        _loading = false;
      });
      return;
    }
    final parent = widget.parent!;
    final types = switch (parent.collectionType) {
      'movies' => const ['Movie'],
      'tvshows' => const ['Series'],
      'boxsets' => const ['BoxSet'],
      _ => const <String>[],
    };
    final result = await api.items(
      parentId: parent.id,
      includeItemTypes: types,
      recursive: parent.collectionType == 'movies' || parent.collectionType == 'tvshows',
      sortBy: const [SortBy.sortName],
      startIndex: _items.length,
      limit: _page,
    );
    await settled;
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
                  child: Text((_focused?.name ?? _title).toUpperCase(),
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
                        overlayLabel: it.type == 'Genre' ? it.name : null, // built-in genre art is a collage with no name on it
                        subcaption: _isGenreList ? (it.childCount == null ? '' : '${it.childCount} titles') : (it.officialRating ?? it.productionYear?.toString() ?? ''),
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
