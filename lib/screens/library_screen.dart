import 'package:flutter/material.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/disk_cache.dart';
import '../app/form_factor.dart';
import '../app/genres.dart';
import '../app/transitions.dart';
import '../theme/ember.dart';
import '../widgets/poster_card.dart';
import '../widgets/top_bar.dart';

/// A library as a poster grid: Movies, Shows, a collections library, the titles inside one
/// genre, or a list the app put together itself (the film collections). Seven across on a wide window (fewer when narrow), loaded a page at a time as you move
/// down, sorted by name. Arrows move the focus, Enter opens, Esc goes back.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required BaseItem this.parent,
    required this.active,
    required this.onOpenItem,
    required this.onTopBar,
  }) : title = null,
       load = null,
       artFor = null,
       noteFor = null;

  /// A grid of something that is not a library on the server: [load] says what is in it.
  const LibraryScreen.of({
    super.key,
    required String this.title,
    required Future<ItemsResult> Function(JellyfinClient api) this.load,
    this.artFor,
    this.noteFor,
    required this.active,
    required this.onOpenItem,
    required this.onTopBar,
  }) : parent = null;

  /// The library, genre collection or built-in genre to show.
  final BaseItem? parent;

  /// The heading and the whole contents of a grid made with [LibraryScreen.of].
  final String? title;
  final Future<ItemsResult> Function(JellyfinClient api)? load;

  /// The picture for an item drawn [pixels] tall, when it is not the item's own poster.
  final Uri? Function(JellyfinClient api, BaseItem item, int pixels)? artFor;

  /// The small line under an item's name, when it is not its rating or year.
  final String Function(BaseItem item)? noteFor;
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
  final _focused = ValueNotifier<BaseItem?>(null);

  @override
  void dispose() {
    _focused.dispose();
    super.dispose();
  }

  bool get _isGenreList => widget.parent?.collectionType == 'boxsets';
  String get _title => widget.title ?? widget.parent!.name;

  bool _started = false;

  // (not initState: the first load looks up the app's scope and the page's route, which a widget
  // may only do once it is in the tree)
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _loadMore();
  }

  /// One page of this screen's contents, starting at [start].
  Future<ItemsResult> _fetch(JellyfinClient api, int start) async {
    if (widget.load != null) return widget.load!(api);
    final parent = widget.parent!;
    if (parent.type == 'Genre') return genreTitles(api, parent, startIndex: start, limit: _page);
    // Films and shows are listed flat; a collections library lists its collections; home videos,
    // music videos and mixed folders are browsed folder by folder, as they are on the disk.
    final types = switch (parent.collectionType) {
      'movies' => const ['Movie'],
      'tvshows' => const ['Series'],
      'boxsets' => const ['BoxSet'],
      _ => const <String>[],
    };
    return api.items(
      parentId: parent.id,
      includeItemTypes: types,
      recursive: parent.collectionType == 'movies' || parent.collectionType == 'tvshows',
      sortBy: const [SortBy.sortName],
      startIndex: start,
      limit: _page,
    );
  }

  Future<void> _loadMore() async {
    if (_loading || (_total != null && _items.length >= _total!)) return;
    _loading = true;
    final api = AppScope.of(context).api;
    final settled = afterPageTransition(context); // the grid's posters wait for the slide to finish
    final first = _items.isEmpty;
    try {
      // The first page comes from the copy saved last time when there is one, so the grid is there
      // at once; the current page then replaces it if anything changed.
      final (result, fromCache) = first ? await api.fromCache(() => _fetch(api, 0)) : (await _fetch(api, _items.length), false);
      await settled;
      if (!mounted) return;
      setState(() {
        _items.addAll(result.items);
        _total = result.totalRecordCount;
        _loading = false;
      });
      if (fromCache) {
        final fresh = await _fetch(api, 0);
        final same =
            fresh.totalRecordCount == _total &&
            fresh.items.length <= _items.length &&
            [for (var i = 0; i < fresh.items.length; i++) fresh.items[i].id == _items[i].id].every((x) => x);
        if (mounted && !same) {
          setState(() {
            _items
              ..clear()
              ..addAll(fresh.items);
            _total = fresh.totalRecordCount;
          });
        }
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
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
            padding: EdgeInsets.fromLTRB(gutter(54), phoneLayout ? 10 : 6, gutter(54), 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: ValueListenableBuilder<BaseItem?>(
                    valueListenable: _focused,
                    builder: (context, focused, _) => Text(
                      (focused?.name ?? _title).toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.displayMedium!.copyWith(fontSize: phoneLayout ? 34 : null),
                    ),
                  ),
                ),
                SizedBox(width: phoneLayout ? 12 : 24),
                Text(_total == null ? '' : '$_total items', style: TextStyle(color: Ember.textMuted, fontSize: phoneLayout ? 13 : 15)),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                // (a phone: three across, the posters' own titles instead of captions)
                final side = phoneLayout ? gutter(0) - 6 : 42.0;
                final columns = (box.maxWidth / (phoneLayout ? 130 : 190)).floor().clamp(3, 8);
                final cardWidth = (box.maxWidth - 2 * side) / columns - 12;
                final cardHeight = cardWidth * 3 / 2;
                final captionRoom = phoneLayout ? 0 : 44;
                return FocusTraversalGroup(
                  policy: ReadingOrderTraversalPolicy(),
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n.metrics.pixels > n.metrics.maxScrollExtent - 1200) _loadMore();
                      return false;
                    },
                    child: GridView.builder(
                      padding: EdgeInsets.fromLTRB(side, 4, side, 40),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        childAspectRatio: (cardWidth + 12) / (cardHeight + 12 + captionRoom),
                      ),
                      itemCount: _items.length,
                      itemBuilder: (context, i) {
                        final it = _items[i];
                        return PosterCard(
                          item: it,
                          height: cardHeight,
                          captionMode: phoneLayout ? CaptionMode.never : CaptionMode.focused,
                          autofocus: i == 0 && !phoneLayout,
                          imageUrl: widget.artFor == null
                              ? api.posterUrl(it, maxHeight: artPixels(context, cardHeight))
                              : widget.artFor!(api, it, artPixels(context, cardHeight)),
                          caption: it.name,
                          overlayLabel: it.type == 'Genre' ? it.name : null, // built-in genre art is a collage with no name on it
                          subcaption: widget.noteFor != null
                              ? widget.noteFor!(it)
                              : _isGenreList
                              ? (it.childCount == null ? '' : '${it.childCount} titles')
                              : (it.officialRating ?? it.productionYear?.toString() ?? ''),
                          onOpen: () => widget.onOpenItem(it),
                          onFocus: () => _focused.value = it,
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
