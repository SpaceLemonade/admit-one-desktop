import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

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
import 'roulette_screen.dart';

/// Home: the featured banner, Tonight's Show cinema strip, then Continue Watching, Next Up, My List,
/// Recently Added, and a row for each genre.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onOpenItem, required this.onTopBar, this.onOpenRoulette, this.onOpenStubs});

  final void Function(BaseItem item) onOpenItem;
  final void Function(TopBarItem item) onTopBar;
  final void Function(RouletteMode mode)? onOpenRoulette;
  final VoidCallback? onOpenStubs;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final JellyfinClient _api = AppScope.of(context).api;
  late final Future<List<BaseItem>> _featuredPool = _loadFeaturedPool();
  late final Future<List<BaseItem>> _views = _savedFirst(_api.userViews);
  late final Future<List<BaseItem>> _genres = _loadGenres();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    if (Platform.environment['ADMITONE_BENCH'] == '1') _bench();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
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
      if (!mounted) break;
      await _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(seconds: 12), curve: Curves.linear);
      if (!mounted) break;
      await _scroll.animateTo(0, duration: const Duration(seconds: 6), curve: Curves.linear);
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    SchedulerBinding.instance.removeTimingsCallback(record);
    if (!mounted) return;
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

  Future<List<BaseItem>> _loadFeaturedPool() async {
    try {
      final res = await _api.items(
        includeItemTypes: const ['Movie'],
        recursive: true,
        sortBy: const [SortBy.random],
        limit: 24,
        fields: const ['Overview', 'ProductionYear', 'OfficialRating', 'RunTimeTicks'],
      );
      final withArt = res.items.where((m) => m.backdropImageTags.isNotEmpty).toList();
      if (withArt.isNotEmpty) return withArt.take(6).toList();
    } catch (_) {
      // fall through to latest
    }
    final latest = await _savedFirst(() => _api.latest(includeItemTypes: const ['Movie'], limit: 24));
    return latest.where((m) => m.backdropImageTags.isNotEmpty).take(6).toList();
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
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Subtle ambient cinema projector spotlight tinted by the active theme (baked once, not per-frame shader)
          RepaintBoundary(
            child: BakedRadialGradient(
              center: const Alignment(-0.75, -0.85),
              radius: 1.15,
              colors: [Ember.accent.withValues(alpha: 0.11), Colors.transparent],
            ),
          ),
          Column(
            children: [
              TopBar(active: TopBarItem.home, onSelect: widget.onTopBar),
              Expanded(
                child: FocusTraversalGroup(
                  child: CustomScrollView(
                    controller: _scroll,
                    scrollCacheExtent: const ScrollCacheExtent.pixels(450),
                    slivers: [
                      SliverToBoxAdapter(
                        child: FutureBuilder<List<BaseItem>>(
                          future: _featuredPool,
                          builder: (context, snap) => _HeroCarousel(
                            pool: snap.data ?? const [],
                            onPlay: (it) => playItem(context, it),
                            onMore: widget.onOpenItem,
                          ),
                        ),
                      ),
                      if (widget.onOpenRoulette != null || widget.onOpenStubs != null)
                        SliverToBoxAdapter(
                          child: _CinemaStrip(
                            onRoulette: widget.onOpenRoulette ?? (_) => widget.onTopBar(TopBarItem.roulette),
                            onStubs: widget.onOpenStubs,
                          ),
                        ),
                      const SliverToBoxAdapter(child: SizedBox(height: 8)),
                      SliverToBoxAdapter(
                        child: MediaRow(
                          title: 'Continue watching',
                          wide: true,
                          height: 150,
                          showProgress: true,
                          load: () async => (await _api.resume(limit: 30)).items,
                          onOpen: (it) => playItem(context, it),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: MediaRow(
                          title: 'Next up',
                          wide: true,
                          height: 150,
                          load: () async => (await _api.nextUp(limit: 30)).items,
                          onOpen: (it) => playItem(context, it),
                        ),
                      ),
                      // My List and the genre rows follow "Hide watched in home rows": changing it
                      // rebuilds them (the key changes) so they fetch again.
                      SliverToBoxAdapter(
                        child: MediaRow(
                          key: ValueKey('my-list-$hideWatched'),
                          title: 'My List',
                          load: () => _api.myList(unwatchedOnly: hideWatched),
                          // a new favourite, or one gone; a title marked watched too while those are hidden
                          reloadOn: _api.userDataChanges.where((c) => c == UserDataChange.favorite || hideWatched),
                          onOpen: widget.onOpenItem,
                        ),
                      ),
                      // One "Recently added" row for each film and show library, built lazily as scrolled.
                      FutureBuilder<List<BaseItem>>(
                        future: _views,
                        builder: (context, snap) {
                          final views = [
                            for (final v in snap.data ?? const <BaseItem>[])
                              if (v.collectionType == 'movies' || v.collectionType == 'tvshows') v,
                          ];
                          return SliverList.builder(
                            itemCount: views.length,
                            itemBuilder: (context, i) {
                              final v = views[i];
                              return MediaRow(
                                key: ValueKey('latest-${v.id}'),
                                title: 'Recently added in ${v.name}',
                                load: () => v.collectionType == 'movies'
                                    ? _api.latest(parentId: v.id, includeItemTypes: const ['Movie'], limit: 30)
                                    : _latestShows(v),
                                onOpen: widget.onOpenItem,
                              );
                            },
                          );
                        },
                      ),
                      FutureBuilder<List<BaseItem>>(
                        future: _genres,
                        builder: (context, snap) {
                          final genres = snap.data ?? const <BaseItem>[];
                          return SliverList.builder(
                            itemCount: genres.length,
                            itemBuilder: (context, i) {
                              final g = genres[i];
                              return MediaRow(
                                key: ValueKey('genre-${g.id}-$hideWatched'),
                                title: g.name,
                                refresh: RowRefresh.nextTime, // shuffled: keep this visit's order, reshuffle next time
                                // the whole genre, shuffled, a page at a time as the row is scrolled
                                load: _pagerFor(g, hideWatched).first,
                                more: _pagerFor(g, hideWatched).next,
                                onOpen: widget.onOpenItem,
                              );
                            },
                          );
                        },
                      ),
                      const SliverToBoxAdapter(child: SizedBox(height: 40)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Featured random-library carousel with ClearLogos, smooth cross-fades, and indicator pills.
class _HeroCarousel extends StatefulWidget {
  const _HeroCarousel({required this.pool, required this.onPlay, required this.onMore});

  final List<BaseItem> pool;
  final void Function(BaseItem) onPlay;
  final void Function(BaseItem) onMore;

  @override
  State<_HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<_HeroCarousel> {
  int _idx = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _armTimer();
  }

  @override
  void didUpdateWidget(_HeroCarousel old) {
    super.didUpdateWidget(old);
    if (old.pool.length != widget.pool.length) {
      _idx = 0;
      _armTimer();
    }
  }

  void _armTimer() {
    _timer?.cancel();
    if (widget.pool.length < 2) return;
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted || widget.pool.length < 2 || !TickerMode.valuesOf(context).enabled) return;
      setState(() => _idx = (_idx + 1) % widget.pool.length);
    });
  }

  void _next() {
    if (widget.pool.length < 2) return;
    setState(() => _idx = (_idx + 1) % widget.pool.length);
    _armTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _eyebrow(double size) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: Ember.accent,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: Ember.accent.withValues(alpha: 0.85), blurRadius: 8)],
            ),
          ),
          const SizedBox(width: 8),
          Text('FROM YOUR LIBRARY', style: TextStyle(fontFamily: Ember.textFont, fontSize: size, fontWeight: FontWeight.w800, color: Ember.accent, letterSpacing: 2)),
        ],
      );

  Widget _metaRow(BaseItem it, double fontSize) {
    final parts = <Widget>[];
    void addSep() {
      if (parts.isNotEmpty) {
        parts.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text('·', style: TextStyle(color: Ember.accent, fontWeight: FontWeight.w800, fontSize: fontSize)),
        ));
      }
    }

    if (it.productionYear != null) {
      parts.add(Text('${it.productionYear}', style: TextStyle(color: Ember.text, fontSize: fontSize, fontWeight: FontWeight.w500)));
    }
    if (it.officialRating != null && it.officialRating!.isNotEmpty) {
      addSep();
      parts.add(Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Colors.white.withValues(alpha: 0.34), width: 1.3),
        ),
        child: Text(it.officialRating!, style: TextStyle(color: Ember.white, fontSize: fontSize - 2, fontWeight: FontWeight.w700)),
      ));
    }
    if (it.runTime != null) {
      addSep();
      parts.add(Text('${it.runTime!.inMinutes} min', style: TextStyle(color: Ember.text, fontSize: fontSize, fontWeight: FontWeight.w500)));
    }
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: parts);
  }

  Widget _titleOrLogo(BuildContext context, BaseItem it, Uri? logo, double fallbackSize) {
    final fallback = Text(
      it.name.toUpperCase(),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.displayLarge?.copyWith(
        fontSize: fallbackSize,
        shadows: [Shadow(color: Colors.black.withValues(alpha: 0.7), blurRadius: 18, offset: const Offset(0, 4))],
      ),
    );
    if (logo == null) return fallback;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: phoneLayout ? 72 : 96, maxWidth: phoneLayout ? 300 : 480),
      child: Image(
        image: cachedImage(logo.toString()),
        fit: BoxFit.contain,
        alignment: Alignment.bottomLeft,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    final it = widget.pool.isEmpty ? null : widget.pool[_idx % widget.pool.length];
    final backdrop = it == null ? null : api.backdropUrl(it, maxWidth: 1600);
    final logo = it == null ? null : api.logoUrl(it, maxWidth: 680);
    if (phoneLayout) return _phone(context, it, backdrop, logo);
    final narrow = MediaQuery.sizeOf(context).width < 1000;
    return RepaintBoundary(
      child: SizedBox(
        height: narrow ? 370 : 450,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (backdrop != null)
              Align(
                alignment: Alignment.centerRight,
                child: FractionallySizedBox(
                  widthFactor: 0.76,
                  heightFactor: 1,
                  child: RepaintBoundary(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 650),
                      layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, ?cur]),
                      child: Image(
                        key: ValueKey(backdrop.toString()),
                        image: cachedImage(backdrop.toString(), maxWidth: 1600),
                        width: double.infinity,
                        height: double.infinity,
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ),
          BakedGradient(colors: [Ember.ground, Ember.ground, Ember.ground.withValues(alpha: 0)], stops: [0, 0.26, 0.66]),
          BakedGradient(vertical: true, colors: [Ember.ground.withValues(alpha: 0.55), Ember.ground.withValues(alpha: 0), Ember.ground.withValues(alpha: 0), Ember.ground], stops: [0, 0.22, 0.62, 1]),
          if (it != null)
            Padding(
              padding: EdgeInsets.fromLTRB(narrow ? 30 : 54, narrow ? 20 : 38, 0, 0),
              child: FractionallySizedBox(
                alignment: Alignment.topLeft,
                widthFactor: narrow ? 0.72 : 0.46,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _eyebrow(13),
                    const SizedBox(height: 8),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topLeft, children: [...prev, ?cur]),
                      child: Column(
                        key: ValueKey(it.id),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _titleOrLogo(context, it, logo, narrow ? 44 : 64),
                          const SizedBox(height: 8),
                          _metaRow(it, 15),
                          const SizedBox(height: 10),
                          Text(it.overview ?? '', maxLines: 3, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    FocusTraversalGroup(
                      child: Row(
                        children: [
                          EmberButton(
                            label: (it.userData?.playbackPositionTicks ?? 0) > 0 ? 'Resume' : 'Play',
                            icon: Icons.play_arrow_rounded,
                            primary: true,
                            onPressed: () => widget.onPlay(it),
                            autofocus: true,
                          ),
                          const SizedBox(width: 10),
                          EmberButton(label: 'More Info', onPressed: () => widget.onMore(it)),
                          if (widget.pool.length > 1) ...[
                            const SizedBox(width: 10),
                            EmberButton(label: 'Next ›', onPressed: _next),
                          ],
                        ],
                      ),
                    ),
                    if (widget.pool.length > 1) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          for (var i = 0; i < widget.pool.length; i++)
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              width: i == _idx ? 26 : 8,
                              height: 6,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: i == _idx ? Ember.accent : Colors.white.withValues(alpha: 0.25),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
      ),
    );
  }

  /// On a phone: the artwork across the top, fading into the ground, and the words under it.
  Widget _phone(BuildContext context, BaseItem? it, Uri? backdrop, Uri? logo) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 16 / 10,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (backdrop != null)
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 600),
                  layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, ?cur]),
                  child: Image(
                    key: ValueKey(backdrop.toString()),
                    image: cachedImage(backdrop.toString(), maxWidth: 1600),
                    width: double.infinity,
                    height: double.infinity,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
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
                _eyebrow(12),
                const SizedBox(height: 4),
                _titleOrLogo(context, it, logo, 42),
                const SizedBox(height: 6),
                _metaRow(it, 14),
                const SizedBox(height: 8),
                Text(it.overview ?? '', maxLines: 3, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: EmberButton(label: 'Play', icon: Icons.play_arrow_rounded, primary: true, onPressed: () => widget.onPlay(it))),
                    const SizedBox(width: 10),
                    Expanded(child: EmberButton(label: 'More Info', icon: Icons.info_outline_rounded, onPressed: () => widget.onMore(it))),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Front-and-center "Tonight's Show" cinema feature strip: Spin Roulette, Double Feature, Channels, Stubs.
class _CinemaStrip extends StatelessWidget {
  const _CinemaStrip({required this.onRoulette, this.onStubs});

  final void Function(RouletteMode mode) onRoulette;
  final VoidCallback? onStubs;

  @override
  Widget build(BuildContext context) {
    final cards = [
      (title: 'Spin Roulette', sub: 'Mood filters + random spin', icon: Icons.shuffle_rounded, onTap: () => onRoulette(RouletteMode.spin)),
      (title: 'Double Feature', sub: 'Two films + intermission', icon: Icons.local_movies_rounded, onTap: () => onRoulette(RouletteMode.doubleFeature)),
      (title: 'Genre Channels', sub: '24/7 live genre guide', icon: Icons.live_tv_rounded, onTap: () => onRoulette(RouletteMode.channels)),
      if (onStubs != null) (title: 'Ticket Stubs', sub: 'Your watched collection', icon: Icons.confirmation_number_rounded, onTap: onStubs!),
    ];
    if (phoneLayout) {
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter(0), 8, gutter(0), 10),
        child: Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final c in cards)
              SizedBox(
                width: (MediaQuery.sizeOf(context).width - gutter(0) * 2 - 10) / 2,
                child: _CinemaStripCard(title: c.title, sub: c.sub, icon: c.icon, onTap: c.onTap),
              ),
          ],
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter(54), 4, gutter(54), 12),
      child: Row(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: 14),
            Expanded(child: _CinemaStripCard(title: cards[i].title, sub: cards[i].sub, icon: cards[i].icon, onTap: cards[i].onTap)),
          ],
        ],
      ),
    );
  }
}

class _CinemaStripCard extends StatefulWidget {
  const _CinemaStripCard({required this.title, required this.sub, required this.icon, required this.onTap});

  final String title;
  final String sub;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_CinemaStripCard> createState() => _CinemaStripCardState();
}

class _CinemaStripCardState extends State<_CinemaStripCard> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final lit = _focused || _hovered;
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const {SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.space): ActivateIntent()},
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap())},
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      child: RepaintBoundary(
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: lit ? 1.03 : 1,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: lit ? Ember.white : Ember.raised.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: lit ? Ember.white : Colors.white.withValues(alpha: 0.1), width: 1.5),
                boxShadow: lit
                    ? [
                        BoxShadow(color: Ember.accent.withValues(alpha: 0.42), blurRadius: 16, offset: const Offset(0, 6)),
                        BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 14, offset: const Offset(0, 4)),
                      ]
                    : null,
              ),
              child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: lit ? Ember.accent : Ember.accent.withValues(alpha: 0.18),
                    shape: BoxShape.circle,
                    border: Border.all(color: Ember.accent.withValues(alpha: lit ? 1 : 0.45)),
                  ),
                  child: Icon(widget.icon, size: 19, color: lit ? Ember.onAccent : Ember.accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.title.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontFamily: Ember.titleFont, fontSize: 20, height: 1.05, letterSpacing: 1, color: lit ? Ember.groundDeep : Ember.white),
                      ),
                      Text(
                        widget.sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: lit ? Ember.groundDeep.withValues(alpha: 0.72) : Ember.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
