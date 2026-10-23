import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app/disk_cache.dart';
import '../app/form_factor.dart';
import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/genres.dart';
import '../app/playback.dart';
import '../theme/ember.dart';
import '../widgets/baked_gradient.dart';
import '../widgets/ember_button.dart';
import '../widgets/media_row.dart';
import '../widgets/top_bar.dart';

/// Home: the featured banner, then Continue Watching, Next Up, My List (favourites; hidden when
/// there are none), Recently Added, and a row for each genre. Opening a title goes to [onOpenItem] (the title page, when it exists) and Play on the
/// banner starts playback directly.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onOpenItem, required this.onTopBar});

  final void Function(BaseItem item) onOpenItem;
  final void Function(TopBarItem item) onTopBar;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final JellyfinClient _api = AppScope.of(context).api;
  late final Future<BaseItem?> _featured = _loadFeatured();
  late final Future<List<BaseItem>> _views = _savedFirst(_api.userViews);
  late final Future<List<BaseItem>> _genres = _loadGenres();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    if (Platform.environment['ADMITONE_BENCH'] == '1') _bench();
  }

  /// Development aid (ADMITONE_BENCH=1): scroll the whole home page down and back while recording
  /// how long each frame took to build and to draw, then print a summary.
  Future<void> _bench() async {
    await Future<void>.delayed(const Duration(seconds: 8));
    final build = <double>[], raster = <double>[], total = <double>[];
    void record(List<FrameTiming> timings) {
      for (final t in timings) {
        build.add(t.buildDuration.inMicroseconds / 1000);
        raster.add(t.rasterDuration.inMicroseconds / 1000);
        total.add(t.totalSpan.inMicroseconds / 1000);
      }
    }

    SchedulerBinding.instance.addTimingsCallback(record);
    for (var pass = 0; pass < 2; pass++) {
      await _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(seconds: 12), curve: Curves.linear);
      await _scroll.animateTo(0, duration: const Duration(seconds: 6), curve: Curves.linear);
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    SchedulerBinding.instance.removeTimingsCallback(record);
    String stat(List<double> v) {
      final s = [...v]..sort();
      double pct(double p) => s[((s.length - 1) * p).round()];
      return 'median ${pct(0.5).toStringAsFixed(1)} ms, 90th ${pct(0.9).toStringAsFixed(1)}, 99th ${pct(0.99).toStringAsFixed(1)}, worst ${s.last.toStringAsFixed(1)}';
    }

    final hz = View.of(context).display.refreshRate;
    final budget = 1000 / hz;
    // ignore: avoid_print
    print('BENCH frames ${total.length} at ${hz.toStringAsFixed(0)} Hz (budget ${budget.toStringAsFixed(1)} ms): over budget ${total.where((t) => t > budget).length}\n'
        'BENCH build  ${stat(build)}\nBENCH raster ${stat(raster)}\nBENCH total  ${stat(total)}');
  }

  Future<BaseItem?> _loadFeatured() async {
    final latest = await _savedFirst(() => _api.latest(includeItemTypes: const ['Movie'], limit: 24));
    final withArt = latest.where((m) => m.backdropImageTags.isNotEmpty).toList();
    if (withArt.isEmpty) return null;
    return withArt[Random().nextInt(withArt.length)];
  }

  /// The shows with something recently added, newest first. The server answers with a mix: a whole
  /// show when it is new, or just the season or episode that arrived for a show already there (and
  /// nothing at all if asked for shows only). Each is shown as its show, once.
  Future<List<BaseItem>> _latestShows(BaseItem library) async {
    final latest = await _api.latest(parentId: library.id, limit: 30);
    final shows = await Future.wait([
      for (final it in latest)
        if (it.type == 'Series')
          Future<BaseItem?>.value(it)
        else if (it.seriesId != null)
          _api.item(it.seriesId!).then<BaseItem?>((s) => s, onError: (_) => null),
    ]);
    final seen = <String>{};
    return [
      for (final s in shows)
        if (s != null && seen.add(s.id)) s,
    ];
  }

  final _pagers = <String, GenrePager>{};

  /// One pager per genre row (and per "Hide watched" setting, which makes it a different row).
  GenrePager _pagerFor(BaseItem genre, bool unwatchedOnly) =>
      _pagers.putIfAbsent('${genre.id}-$unwatchedOnly', () => GenrePager(_api, genre, unwatchedOnly: unwatchedOnly));

  Future<List<BaseItem>> _loadGenres() async {
    final views = await _views;
    return _savedFirst(() => loadGenres(_api, views));
  }

  /// The copy saved from last time if there is one (and fetch the current one quietly for next
  /// time); otherwise fetch now. For things that rarely change: libraries, genres, the banner pool.
  Future<T> _savedFirst<T>(Future<T> Function() load) async {
    final (value, fromCache) = await _api.fromCache(load);
    if (fromCache) unawaited(load().then<void>((_) {}, onError: (_) {}));
    return value;
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => _page(context, settings.hideWatchedInRows),
    );
  }

  Widget _page(BuildContext context, bool hideWatched) {
    return Scaffold(
      body: Column(
        children: [
          TopBar(active: TopBarItem.home, onSelect: widget.onTopBar),
          Expanded(
            child: FocusTraversalGroup(
              child: ListView(
                controller: _scroll,
                children: [
                  FutureBuilder<BaseItem?>(
                    future: _featured,
                    builder: (context, snap) => _Hero(item: snap.data, onPlay: (it) => playItem(context, it), onMore: widget.onOpenItem),
                  ),
                  const SizedBox(height: 8),
                  MediaRow(
                    title: 'Continue watching',
                    wide: true,
                    height: 150,
                    showProgress: true,
                    load: () async => (await _api.resume(limit: 30)).items,
                    onOpen: (it) => playItem(context, it),
                  ),
                  MediaRow(
                    title: 'Next up',
                    wide: true,
                    height: 150,
                    load: () async => (await _api.nextUp(limit: 30)).items,
                    onOpen: (it) => playItem(context, it),
                  ),
                  // My List and the genre rows follow "Hide watched in home rows": changing it
                  // rebuilds them (the key changes) so they fetch again.
                  MediaRow(
                    key: ValueKey('my-list-$hideWatched'),
                    title: 'My List',
                    load: () => _api.myList(unwatchedOnly: hideWatched),
                    // a new favourite, or one gone; a title marked watched too while those are hidden
                    reloadOn: _api.userDataChanges.where((c) => c == UserDataChange.favorite || hideWatched),
                    onOpen: widget.onOpenItem,
                  ),
                  // One "Recently added" row for each film and show library, under its own name.
                  FutureBuilder<List<BaseItem>>(
                    future: _views,
                    builder: (context, snap) => Column(
                      children: [
                        for (final v in (snap.data ?? const <BaseItem>[]).where((v) => v.collectionType == 'movies' || v.collectionType == 'tvshows'))
                          MediaRow(
                            key: ValueKey('latest-${v.id}'),
                            title: 'Recently added in ${v.name}',
                            load: () => v.collectionType == 'movies' ? _api.latest(parentId: v.id, includeItemTypes: const ['Movie'], limit: 30) : _latestShows(v),
                            onOpen: widget.onOpenItem,
                          ),
                      ],
                    ),
                  ),
                  FutureBuilder<List<BaseItem>>(
                    future: _genres,
                    builder: (context, snap) => Column(
                      children: [
                        for (final g in snap.data ?? const <BaseItem>[])
                          MediaRow(
                            key: ValueKey('genre-${g.id}-$hideWatched'),
                            title: g.name,
                            refresh: RowRefresh.nextTime, // shuffled: keep this visit's order, reshuffle next time
                            // the whole genre, shuffled, a page at a time as the row is scrolled
                            load: _pagerFor(g, hideWatched).first,
                            more: _pagerFor(g, hideWatched).next,
                            onOpen: widget.onOpenItem,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 40),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The featured title at the top: its backdrop fading into the olive ground, a label, title,
/// facts, a short description, and Play / More Info.
class _Hero extends StatelessWidget {
  const _Hero({required this.item, required this.onPlay, required this.onMore});

  final BaseItem? item;
  final void Function(BaseItem) onPlay;
  final void Function(BaseItem) onMore;

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    final it = item;
    final backdrop = it == null ? null : api.backdropUrl(it, maxWidth: 1600);
    final facts = it == null
        ? ''
        : [
            if (it.productionYear != null) '${it.productionYear}',
            if (it.officialRating != null) it.officialRating!,
            if (it.runTime != null) '${it.runTime!.inMinutes} min',
          ].join('   ');
    if (phoneLayout) return _phone(context, it, backdrop, facts);
    final narrow = MediaQuery.sizeOf(context).width < 1000;
    return SizedBox(
      height: narrow ? 360 : 440,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (backdrop != null)
            Align(
              alignment: Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: 0.66,
                heightFactor: 1,
                child: Image(image: cachedImage(backdrop.toString()), fit: BoxFit.cover, alignment: Alignment.topCenter, gaplessPlayback: true),
              ),
            ),
          BakedGradient(colors: [Ember.ground, Ember.ground, Ember.ground.withValues(alpha: 0)], stops: [0, 0.36, 0.72]),
          BakedGradient(vertical: true, colors: [Ember.ground.withValues(alpha: 0.6), Ember.ground.withValues(alpha: 0), Ember.ground.withValues(alpha: 0), Ember.ground], stops: [0, 0.25, 0.6, 1]),
          if (it != null)
            Padding(
              padding: EdgeInsets.fromLTRB(narrow ? 30 : 54, narrow ? 20 : 40, 0, 0),
              child: FractionallySizedBox(
                alignment: Alignment.topLeft,
                widthFactor: narrow ? 0.72 : 0.46,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('NEW TO YOUR LIBRARY',
                        style: TextStyle(fontFamily: Ember.textFont, fontSize: 13, fontWeight: FontWeight.w800, color: Ember.accent, letterSpacing: 2)),
                    const SizedBox(height: 4),
                    Text(it.name.toUpperCase(), maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.displayLarge?.copyWith(fontSize: narrow ? 44 : 64)),
                    const SizedBox(height: 6),
                    Text(facts, style: TextStyle(color: Ember.textMuted, fontSize: 15)),
                    const SizedBox(height: 10),
                    Text(it.overview ?? '', maxLines: 3, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge),
                    const SizedBox(height: 18),
                    FocusTraversalGroup(
                      child: Row(
                        children: [
                          EmberButton(label: 'Play', icon: Icons.play_arrow_rounded, onPressed: () => onPlay(it), autofocus: true),
                          const SizedBox(width: 10),
                          EmberButton(label: 'More Info', onPressed: () => onMore(it)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// On a phone: the artwork across the top, fading into the ground, and the words under it.
  Widget _phone(BuildContext context, BaseItem? it, Uri? backdrop, String facts) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 16 / 10,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (backdrop != null) Image(image: cachedImage(backdrop.toString()), fit: BoxFit.cover, alignment: Alignment.topCenter, gaplessPlayback: true),
              BakedGradient(vertical: true, colors: [Ember.ground.withValues(alpha: 0), Ember.ground.withValues(alpha: 0), Ember.ground], stops: [0, 0.55, 1]),
            ],
          ),
        ),
        if (it != null)
          Padding(
            padding: EdgeInsets.fromLTRB(gutter(0), 0, gutter(0), 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('NEW TO YOUR LIBRARY', style: TextStyle(fontFamily: Ember.textFont, fontSize: 12, fontWeight: FontWeight.w800, color: Ember.accent, letterSpacing: 2)),
                const SizedBox(height: 2),
                Text(it.name.toUpperCase(), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.displayLarge?.copyWith(fontSize: 42)),
                const SizedBox(height: 4),
                Text(facts, style: TextStyle(color: Ember.textMuted, fontSize: 14)),
                const SizedBox(height: 8),
                Text(it.overview ?? '', maxLines: 3, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: EmberButton(label: 'Play', icon: Icons.play_arrow_rounded, primary: true, onPressed: () => onPlay(it))),
                    const SizedBox(width: 10),
                    Expanded(child: EmberButton(label: 'More Info', icon: Icons.info_outline_rounded, onPressed: () => onMore(it))),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}
