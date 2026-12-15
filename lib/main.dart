import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:ui' show FramePhase;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'api/api.dart';
import 'app/app_scope.dart';
import 'cast/cast_button.dart';
import 'cast/cast_controller.dart';
import 'cast/cast_discovery.dart';
import 'app/collections.dart';
import 'app/disk_cache.dart';
import 'app/form_factor.dart';
import 'app/genres.dart';
import 'app/playback.dart';
import 'app/remote_actions.dart';
import 'app/remote_control.dart';
import 'app/settings.dart';
import 'app/trailers.dart';
import 'player/live_players.dart';
import 'player/player_screen.dart';
import 'screens/explore_screen.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/roulette_screen.dart';
import 'screens/search_screen.dart';
import 'screens/sign_in_screen.dart';
import 'screens/stubs_screen.dart';
import 'screens/title_screen.dart';
import 'theme/ember.dart';
import 'screens/settings_screen.dart';
import 'widgets/letter_key.dart';
import 'widgets/marquee_logo.dart';
import 'widgets/swipe_back.dart';
import 'widgets/top_bar.dart';
import 'widgets/user_menu.dart';

Future<void> main() async {
  sinceStart.elapsed; // start the clock used by the timing aid
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await findMobileFolders();
  await browseUpright();
  if (!isMobile) await windowManager.ensureInitialized();
  final store = SessionStore();
  final deviceId = await store.deviceId();
  var session = await store.load();
  // Development aid: ADMITONE_SESSION_FILE=/path/to/session.json uses that sign-in for this run,
  // without touching the saved one (same format as the app's own session.json).
  final devSession = Platform.environment['ADMITONE_SESSION_FILE'];
  if (devSession != null && File(devSession).existsSync()) {
    session = Session.fromJson(jsonDecode(File(devSession).readAsStringSync()) as Map<String, dynamic>) ?? session;
  }
  final client = session == null ? null : JellyfinClient.withSession(session, deviceId: deviceId);
  client?.responseCache = const DiskResponseCache(); // lists saved between runs, so the app opens at once
  DiskCache.keepPrivate();
  unawaited(DiskCache.prune());
  final settings = Settings.load();
  Ember.palette = settings.palette;
  if (isMobile) {
    // A phone has no window to close: the system ends the app. Tell the server first when it can.
    AppLifecycleListener(onDetach: () => unawaited(stopPlaybackForExit()));
  } else {
    if (settings.startFullscreen) unawaited(windowManager.setFullScreen(true));
    // Closing the window or ending the app must stop a film cleanly, or the server keeps converting.
    await windowManager.setPreventClose(true);
    windowManager.addListener(_CloseHandler());
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint]) {
      signal.watch().listen((_) async {
        await stopPlaybackForExit();
        await stopCastForExit();
        await disposePlayersForExit();
        exit(0);
      });
    }
  }
  // Development aid: ADMITONE_FRAMES=1 prints every frame that took longer than one refresh at 60 Hz.
  if (Platform.environment['ADMITONE_FRAMES'] == '1') {
    SchedulerBinding.instance.addTimingsCallback((timings) {
      for (final t in timings) {
        final ms = t.totalSpan.inMicroseconds / 1000;
        // ignore: avoid_print
        if (ms > _slowFrameMs) print('FRAME +${(t.timestampInMicroseconds(FramePhase.vsyncStart) / 1000).round()} ms: total ${ms.toStringAsFixed(1)} build ${(t.buildDuration.inMicroseconds / 1000).toStringAsFixed(1)} raster ${(t.rasterDuration.inMicroseconds / 1000).toStringAsFixed(1)}');
      }
    });
  }
  runApp(AppScope(store: store, deviceId: deviceId, client: client, settings: settings, child: const AdmitOneApp()));
}

class _CloseHandler with WindowListener {
  @override
  void onWindowClose() async {
    await stopPlaybackForExit();
    await stopCastForExit();
    await disposePlayersForExit(); // mpv must be gone before the engine is
    await windowManager.destroy();
  }
}

class AdmitOneApp extends StatefulWidget {
  const AdmitOneApp({super.key});

  @override
  State<AdmitOneApp> createState() => _AdmitOneAppState();
}

/// Follows the theme setting: when it changes (here, or from another device through the
/// server), the new colours are put in place and every widget is drawn again, keeping the page
/// you are on and everything on it.
class _AdmitOneAppState extends State<AdmitOneApp> {
  Settings? _settings;
  String _theme = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settings = AppScope.of(context).settings;
    if (identical(settings, _settings)) return;
    _settings?.removeListener(_settingsChanged);
    _settings = settings..addListener(_settingsChanged);
    _theme = settings.themePrefs.values.join(' ');
    Ember.palette = settings.palette;
  }

  @override
  void dispose() {
    _settings?.removeListener(_settingsChanged);
    super.dispose();
  }

  void _settingsChanged() {
    final settings = _settings!;
    final theme = settings.themePrefs.values.join(' ');
    if (theme == _theme || !mounted) return;
    _theme = theme;
    Ember.palette = settings.palette;
    setState(() {});
    // widgets read the colours as they build, but many would not build again by themselves
    void redraw(Element e) {
      e.markNeedsBuild();
      e.visitChildren(redraw);
    }

    (context as Element).visitChildren(redraw);
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return MaterialApp(
      title: 'Admit One',
      debugShowCheckedModeBanner: false,
      theme: Ember.theme(),
      builder: (context, child) => SplashCurtain(child: child!),
      home: ValueListenableBuilder<JellyfinClient?>(
        valueListenable: scope.client,
        builder: (context, client, _) => client == null ? const SignInScreen() : const _Shell(),
      ),
    );
  }
}

/// Development aid: ADMITONE_FRAMES_MS=<n> changes which frames ADMITONE_FRAMES=1 prints (default:
/// over 16.7 ms; 0 prints every frame, to see how many fit a 120 Hz screen's 8.3 ms).
final double _slowFrameMs = double.tryParse(Platform.environment['ADMITONE_FRAMES_MS'] ?? '') ?? 16.7;

/// The signed-in app: the top bar's destinations, the title page, and the fullscreen key (F11 or F).
class _Shell extends StatefulWidget {
  const _Shell();

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  final _nav = GlobalKey<NavigatorState>();
  late final _routes = _RouteWatcher(() => mounted ? setState(() {}) : null);
  List<BaseItem>? _views;
  bool _hasCollections = false; // the library holds two or more films of some series
  final _barFocus = FocusNode(debugLabel: 'top bar');
  Settings? _settings;
  bool _showExplore = true;

  /// Lets the user's other devices play things here ("Play on…" from the TV or a phone).
  RemoteControl? _remote;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settings = AppScope.of(context).settings;
    if (!identical(settings, _settings)) {
      _settings?.removeListener(_onSettingsChanged);
      _settings = settings..addListener(_onSettingsChanged);
      _showExplore = settings.showExplore;
    }
  }

  void _onSettingsChanged() {
    final next = _settings?.showExplore ?? true;
    if (next == _showExplore || !mounted) return;
    setState(() => _showExplore = next);
    if (!next && _routes.onTabRoot && _routes.activeTab == TopBarItem.explore) {
      _nav.currentState?.popUntil((r) => r.isFirst);
    }
  }

  Future<void> _toggleFullscreen() async {
    if (!isMobile) await windowManager.setFullScreen(!await windowManager.isFullScreen());
  }

  void _back() {
    final nav = _nav.currentState!;
    if (nav.canPop()) nav.pop();
  }

  @override
  void initState() {
    super.initState();
    _startRemoteControl();
    // Learn which libraries exist, so the bar only offers what the server has.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      unawaited(_findCollections()); // alongside, not after: a slow server must not hold the pill back
      try {
        final api = AppScope.of(context).api;
        final (views, fromCache) = await api.fromCache(api.userViews);
        if (mounted) setState(() => _views = views);
        if (fromCache) {
          final fresh = await api.userViews();
          if (mounted) setState(() => _views = fresh);
        }
      } catch (_) {}
    });
    // Development aid: ADMITONE_START=movies|shows|collections|stubs opens that screen at launch.
    final start = Platform.environment['ADMITONE_START'];
    // Development aid: ADMITONE_CAST_DIALOG=1 opens the list of cast devices at start.
    if (Platform.environment['ADMITONE_CAST_DIALOG'] == '1') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _nav.currentContext;
        if (ctx != null) showCastDevices(ctx);
      });
    }
    final open = Platform.environment['ADMITONE_OPEN']; // an item id to open on the title page
    if (open != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final item = await AppScope.of(context).api.item(open);
        // Development aid: ADMITONE_OPEN_DELAY=<seconds> waits for the home screen to settle first.
        await Future<void>.delayed(Duration(seconds: int.tryParse(Platform.environment['ADMITONE_OPEN_DELAY'] ?? '') ?? 0));
        // ignore: avoid_print
        if (Platform.environment['ADMITONE_FRAMES'] == '1') print('FRAME --- opening title now @${(Timeline.now / 1000).round()}');
        _openItem(item);
        // Development aid: ADMITONE_REOPEN=1 goes back and opens the same title again, to compare a
        // first visit with a repeat one.
        if (Platform.environment['ADMITONE_REOPEN'] == '1') {
          await Future<void>.delayed(const Duration(seconds: 4));
          // ignore: avoid_print
          print('FRAME --- going back @${(Timeline.now / 1000).round()}');
          _back();
          await Future<void>.delayed(const Duration(seconds: 3));
          // ignore: avoid_print
          print('FRAME --- opening title again @${(Timeline.now / 1000).round()}');
          _openItem(item);
        }
        // Development aids: ADMITONE_PLAY=1 starts playing it; ADMITONE_TRAILER=1 its trailer.
        // Development aid: ADMITONE_CAST_CONNECT=1 first connects to the device named by ADMITONE_CAST_HOST.
        if (Platform.environment['ADMITONE_CAST_CONNECT'] == '1' && CastDiscovery.manualDevices.isNotEmpty && mounted) {
          await AppScope.of(context).cast.connect(CastDiscovery.manualDevices.first);
        }
        if (Platform.environment['ADMITONE_PLAY'] == '1') {
          await Future<void>.delayed(const Duration(seconds: 2));
          final ctx = _nav.currentContext;
          if (ctx != null && ctx.mounted) await playItem(ctx, item, fromStart: Platform.environment['ADMITONE_FROM_START'] == '1');
        }
        if (Platform.environment['ADMITONE_TRAILER'] == '1') {
          await Future<void>.delayed(const Duration(seconds: 2));
          final ctx = _nav.currentContext;
          if (ctx != null && ctx.mounted) await playTrailer(ctx, item);
        }
      });
    }
    if (start != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) async {
          if (start == 'stubs') {
            _nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => StubsScreen(active: TopBarItem.home, onTopBar: _goTo, onOpenItem: _openItem)));
            return;
          }
          // movies/shows: the first library of that kind
          if (start == 'movies' || start == 'shows') {
            final view = await _view(start == 'movies' ? 'movies' : 'tvshows');
            if (view != null) await _goToLibrary(BarLibrary(id: view.id, name: view.name, kind: view.collectionType));
            return;
          }
          await _goTo(TopBarItem.values.firstWhere((t) => t.name == start, orElse: () => TopBarItem.home));
        },
      );
    }
  }

  /// Work out the film collections now, so the bar knows whether to offer them and their names
  /// are there by the time the page is opened.
  Future<void> _findCollections() async {
    if (!mounted) return;
    try {
      final api = AppScope.of(context).api;
      final (found, fromCache) = await api.fromCache(() => loadCollections(api));
      if (mounted) setState(() => _hasCollections = found.isNotEmpty);
      if (fromCache) {
        final fresh = await loadCollections(api);
        if (mounted) setState(() => _hasCollections = fresh.isNotEmpty);
      }
    } catch (_) {}
  }

  /// Whether the bar offers Collections: the app found some, and the server has no collections
  /// library of its own in the bar already (that one is the server owner's arrangement and wins).
  bool get _showCollections => _hasCollections && !_libraries.any((v) => v.collectionType == 'boxsets');

  /// The kinds of library the app can browse. (Music, books, photos, live TV and playlists are not
  /// offered: the app plays films and shows.) A null kind is a mixed-content folder.
  static const _browsable = {'movies', 'tvshows', 'boxsets', 'homevideos', 'musicvideos', null};

  /// The libraries that get a pill in the bar: every browsable one except the curated Genres
  /// library, whose genres are the rows of the home page.
  List<BaseItem> get _libraries {
    final views = _views;
    if (views == null) return const [];
    final curated = curatedGenresLibrary(views);
    return [
      for (final v in views)
        if (_browsable.contains(v.collectionType) && v.id != curated?.id) v,
    ];
  }

  List<BarLibrary> get _barLibraries => [for (final v in _libraries) BarLibrary(id: v.id, name: v.name, kind: v.collectionType)];

  /// The first library of a kind ("movies", "tvshows"), for the start-up switch.
  Future<BaseItem?> _view(String collectionType) async {
    _views ??= await AppScope.of(context).api.userViews();
    return _views!.where((v) => v.collectionType == collectionType).firstOrNull;
  }

  /// Left-to-right position of a destination in the bar, for the slide direction between tabs.
  int _order(TopBarItem item, String? libraryId) {
    final libs = _libraries;
    final first = _showCollections ? 2 : 1; // where the libraries start
    final explore = _showExplore ? 1 : 0;
    return switch (item) {
      TopBarItem.home => 0,
      TopBarItem.collections => 1,
      TopBarItem.library => first + libs.indexWhere((v) => v.id == libraryId).clamp(0, libs.isEmpty ? 0 : libs.length - 1),
      TopBarItem.explore => first + libs.length,
      TopBarItem.search => first + libs.length + explore,
      TopBarItem.roulette => first + 1 + libs.length + explore,
    };
  }

  /// Every destination in the bar, left to right, as something to call.
  List<VoidCallback> get _tabs => [
    () => _goTo(TopBarItem.home),
    if (_showCollections) () => _goTo(TopBarItem.collections),
    for (final lib in _barLibraries) () => _goToLibrary(lib),
    if (_showExplore) () => _goTo(TopBarItem.explore),
    () => _goTo(TopBarItem.search),
    () => _goTo(TopBarItem.roulette),
  ];

  /// Where the current tab sits in [_tabs].
  int get _tabIndex => _order(_routes.activeTab, _routes.activeLibraryId).clamp(0, _tabs.length - 1);

  /// Move to the tab on the left (-1) or right (+1): the trackpad swipe on a tab's own page.
  void _stepTab(int by) {
    final tabs = _tabs, to = _tabIndex + by;
    if (to >= 0 && to < tabs.length) tabs[to]();
  }

  /// Show a library's contents as a tab.
  Future<void> _goToLibrary(BarLibrary lib) async {
    final nav = _nav.currentState!;
    if (_routes.activeTab == TopBarItem.library && _routes.activeLibraryId == lib.id && _routes.onTabRoot) return;
    _views ??= await AppScope.of(context).api.userViews();
    final view = _views!.where((v) => v.id == lib.id).firstOrNull;
    if (view == null) return;
    nav.pushAndRemoveUntil(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: 'tab:library:${lib.id}', arguments: _order(TopBarItem.library, lib.id) < _order(_routes.activeTab, _routes.activeLibraryId) ? -1 : 1),
        builder: (_) => LibraryScreen(parent: view, active: TopBarItem.library, onOpenItem: _openItem, onTopBar: _goTo),
      ),
      (r) => r.isFirst,
    );
  }

  void _openItem(BaseItem item) {
    final collection = collectionOf(item);
    if (collection != null) {
      _nav.currentState!.push(
        MaterialPageRoute(
          builder: (_) => LibraryScreen.of(
            title: collection.name,
            load: (api) => collectionFilms(api, collection),
            noteFor: (film) => film.productionYear?.toString() ?? '', // a series reads in the order it was made
            active: TopBarItem.collections,
            onOpenItem: _openItem,
            onTopBar: _goTo,
          ),
        ),
      );
      return;
    }
    if (item.type == 'BoxSet' || item.type == 'Genre' || item.type == 'Folder' || item.type == 'CollectionFolder') {
      _nav.currentState!.push(
        MaterialPageRoute(
          builder: (_) => LibraryScreen(parent: item, active: _routes.activeTab, onOpenItem: _openItem, onTopBar: _goTo),
        ),
      );
      return;
    }
    _openTitle(item);
  }

  /// A page for a top-bar item: it slides in from the side that item lies on, relative to where we are.
  Route<void> _tab(TopBarItem where, WidgetBuilder builder) => MaterialPageRoute<void>(
    settings: RouteSettings(name: 'tab:${where.name}', arguments: _order(where, null) < _order(_routes.activeTab, _routes.activeLibraryId) ? -1 : 1),
    builder: builder,
  );

  /// Open a title page. Its large backdrop is fetched and decoded first (briefly), so that work
  /// doesn't land in the middle of the slide and make it stutter.
  Future<void> _openTitle(BaseItem item) async {
    final ctx = _nav.currentContext;
    if (ctx != null && Platform.environment['ADMITONE_NO_PRECACHE'] != '1') {
      final width = (MediaQuery.sizeOf(ctx).width * MediaQuery.devicePixelRatioOf(ctx)).clamp(1280, 3840).round();
      final backdrop = AppScope.of(ctx).api.backdropUrl(item, maxWidth: width); // the same address the title page asks for
      if (backdrop != null) {
        try {
          await precacheImage(cachedImage(backdrop.toString()), ctx).timeout(const Duration(milliseconds: 600));
        } catch (_) {}
      }
    }
    if (!mounted) return;
    _nav.currentState!.push(MaterialPageRoute(builder: (_) => TitleScreen(item)));
  }

  void _openCastRemote() => openCastRemote(_nav.currentState!);

  Future<void> _goTo(TopBarItem where) async {
    final nav = _nav.currentState!;
    if (where == _routes.activeTab && _routes.onTabRoot) return;
    switch (where) {
      case TopBarItem.home:
        nav.popUntil((r) => r.isFirst);
      case TopBarItem.collections:
        nav.pushAndRemoveUntil(
          _tab(
            where,
            (_) => LibraryScreen.of(
              title: 'Collections',
              load: (api) async {
                final all = await loadCollections(api);
                return ItemsResult(items: [for (final c in all) c.tile], totalRecordCount: all.length);
              },
              artFor: (api, tile, pixels) => collectionOf(tile)?.posterUrl(api, pixels),
              noteFor: (tile) => '${tile.childCount} films',
              active: where,
              onOpenItem: _openItem,
              onTopBar: _goTo,
            ),
          ),
          (r) => r.isFirst,
        );
      case TopBarItem.library:
        // (only reached by name; libraries are opened through _goToLibrary)
        final first = _libraries.firstOrNull;
        if (first != null) await _goToLibrary(BarLibrary(id: first.id, name: first.name, kind: first.collectionType));
      case TopBarItem.explore:
        nav.pushAndRemoveUntil(_tab(where, (_) => ExploreScreen(onOpenItem: _openItem, onTopBar: _goTo)), (r) => r.isFirst);
      case TopBarItem.search:
        nav.pushAndRemoveUntil(_tab(where, (_) => SearchScreen(onOpenItem: _openItem, onTopBar: _goTo)), (r) => r.isFirst);
      case TopBarItem.roulette:
        nav.pushAndRemoveUntil(_tab(where, (_) => RouletteScreen(onTopBar: _goTo, onOpenItem: _openItem)), (r) => r.isFirst);
    }
  }

  void _openRouletteMode(RouletteMode mode) {
    _nav.currentState!.pushAndRemoveUntil(
      _tab(TopBarItem.roulette, (_) => RouletteScreen(onTopBar: _goTo, onOpenItem: _openItem, initialMode: mode)),
      (r) => r.isFirst,
    );
  }

  void _openStubs() {
    _nav.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => StubsScreen(active: _routes.activeTab, onTopBar: _goTo, onOpenItem: _openItem)),
    );
  }

  /// The right end of the bar: the cast button and the user menu.
  Widget _trailing() => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CastButton(onOpenRemote: _openCastRemote),
          const SizedBox(width: 6),
          UserMenu(
            onStubs: () => _nav.currentState!.push(
              MaterialPageRoute<void>(builder: (_) => StubsScreen(active: _routes.activeTab, onTopBar: _goTo, onOpenItem: _openItem)),
            ),
            onSettings: () => _nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
          ),
        ],
      );

  /// The pages, under the bar (or, on a phone, between the header and the tab bar).
  Widget _pages() => TopBarHost(
        onSelect: _goTo,
        child: Navigator(
          key: _nav,
          observers: [_routes],
          onGenerateRoute: (_) => MaterialPageRoute(
            builder: (_) => HomeScreen(onOpenItem: _openItem, onTopBar: _goTo, onOpenRoulette: _openRouletteMode, onOpenStubs: _openStubs),
          ),
        ),
      );

  /// The phone's tabs, left to right: the same destinations as the laptop's bar.
  List<PhoneTab> get _phoneTabs {
    final tab = _routes.activeTab;
    return [
      PhoneTab(label: 'Home', icon: Icons.home_rounded, selected: tab == TopBarItem.home, onTap: () => _goTo(TopBarItem.home)),
      if (_showCollections)
        PhoneTab(label: 'Collections', icon: Icons.collections_bookmark_outlined, selected: tab == TopBarItem.collections, onTap: () => _goTo(TopBarItem.collections)),
      for (final lib in _barLibraries)
        PhoneTab(
          label: lib.name,
          icon: PhoneTabBar.iconFor(lib.kind),
          selected: tab == TopBarItem.library && _routes.activeLibraryId == lib.id,
          onTap: () => _goToLibrary(lib),
        ),
      if (_showExplore)
        PhoneTab(label: 'Explore', icon: Icons.explore_outlined, selected: tab == TopBarItem.explore, onTap: () => _goTo(TopBarItem.explore)),
      PhoneTab(label: 'Search', icon: Icons.search_rounded, selected: tab == TopBarItem.search, onTap: () => _goTo(TopBarItem.search)),
      PhoneTab(label: 'Roulette', icon: Icons.shuffle_rounded, selected: tab == TopBarItem.roulette, onTap: () => _goTo(TopBarItem.roulette)),
    ];
  }

  /// The phone's back gesture: back a page; from another tab's own page, to Home; from Home, out
  /// of the app.
  void _phoneBack() {
    final nav = _nav.currentState;
    if (nav == null) return;
    if (!_routes.onTabRoot) {
      nav.maybePop();
    } else if (_routes.depth > 1) {
      _goTo(TopBarItem.home);
    } else {
      SystemNavigator.pop();
    }
  }

  /// The phone layout: header, pages, tab bar. The player has the whole screen.
  Widget _phoneShell(BuildContext context) {
    final chrome = !_routes.inPlayer;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _phoneBack();
      },
      child: Material(
        color: Ember.ground,
        child: Column(
          children: [
            if (chrome) PhoneHeader(onBack: _routes.onTabRoot ? null : _back, trailing: _trailing()),
            Expanded(
              // the header and tab bar take the status and navigation bars' room
              child: MediaQuery.removePadding(context: context, removeTop: chrome, removeBottom: chrome, child: _pages()),
            ),
            if (chrome) PhoneTabBar(tabs: _phoneTabs),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (phoneLayout) return _phoneShell(context);
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.f11): _FullscreenIntent(),
        SingleActivator(LogicalKeyboardKey.keyF): _FullscreenLetterIntent(),
        SingleActivator(LogicalKeyboardKey.escape): _BackIntent(),
      },
      child: Actions(
        actions: {
          _FullscreenIntent: CallbackAction<_FullscreenIntent>(onInvoke: (_) => _toggleFullscreen()),
          _FullscreenLetterIntent: LetterKeyAction<_FullscreenLetterIntent>(_toggleFullscreen),
          _BackIntent: CallbackAction<_BackIntent>(onInvoke: (_) => _back()),
        },
        // One top bar for the whole app, fixed in place; the pages slide underneath it. It steps
        // aside only for the player.
        child: Actions(
          actions: {DirectionalFocusIntent: _EdgeFocusAction(_focusPastEdge)},
          child: Material(
            color: Ember.ground,
            child: Column(
              children: [
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  alignment: Alignment.topCenter,
                  child: _routes.inPlayer
                      ? const SizedBox(width: double.infinity)
                      : TopBar(
                          active: _routes.activeTab,
                          libraries: _barLibraries,
                          showCollections: _showCollections,
                          showExplore: _showExplore,
                          activeLibraryId: _routes.activeLibraryId,
                          onSelectLibrary: _goToLibrary,
                          onSelect: _goTo,
                          onBack: _routes.depth > 1 ? _back : null,
                          activeFocusNode: _barFocus,
                          trailing: _trailing(),
                        ),
                ),
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ClipRect(
                          // Two-finger swipes on a trackpad: on a tab's own page they step to the tab on either
                          // side; deeper in (a title, a genre) a swipe right goes back. Not in the player, where
                          // they scrub.
                          child: SwipeBack(
                            // A swipe that began over a row of posters (or just after scrolling one) may
                            // go back a page, but never changes tabs: that is how rows got mistaken for tabs.
                            canGoBack: (overRow) => !_routes.inPlayer && (_routes.onTabRoot ? (!overRow && _tabIndex > 0) : true),
                            onBack: () => _routes.onTabRoot ? _stepTab(-1) : _back(),
                            canGoForward: (overRow) => !overRow && !_routes.inPlayer && _routes.onTabRoot && _tabIndex < _tabs.length - 1,
                            onForward: () => _stepTab(1),
                            child: _pages(),
                          ),
                        ),
                      ),
                      // The bar's soft shadow, falling on whatever page is underneath it.
                      if (!_routes.inPlayer)
                        const Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: 14,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Color(0x73000000), Color(0x26000000), Color(0x00000000)],
                                  stops: [0, 0.45, 1],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Arrow keys normally stay inside the current page. When there is nothing further up, move into
  /// the top bar; from the bar, Down returns to the page where it was left.
  void _focusPastEdge(TraversalDirection direction) {
    final pages = _nav.currentState?.focusNode;
    if (pages == null) return;
    final inBar = !pages.hasFocus;
    if (direction == TraversalDirection.up && !inBar) {
      _barFocus.requestFocus();
    } else if (direction == TraversalDirection.down && inBar) {
      // The current page's own focus scope is the last one under the navigator.
      final scope = pages.descendants.whereType<FocusScopeNode>().lastOrNull;
      if (scope == null) return;
      scope.requestFocus();
      if (scope.focusedChild == null) scope.nextFocus();
    }
  }

  /// Be one of the devices the user's others can play on, for as long as someone is signed in.
  void _startRemoteControl() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _remote = RemoteControl(AppScope.of(context).client)
          ..start(onCommand: (c) {
            final nav = _nav.currentState;
            if (nav != null) unawaited(handleRemoteCommand(nav, c, openItem: _openItem));
          });
      });

  @override
  void dispose() {
    _settings?.removeListener(_onSettingsChanged);
    unawaited(_remote?.stop());
    _barFocus.dispose();
    super.dispose();
  }
}

/// Moves focus in a direction, and reports when there was nowhere to go.
class _EdgeFocusAction extends Action<DirectionalFocusIntent> {
  _EdgeFocusAction(this.onEdge);

  final void Function(TraversalDirection direction) onEdge;

  @override
  void invoke(DirectionalFocusIntent intent) {
    final moved = primaryFocus?.focusInDirection(intent.direction) ?? false;
    if (!moved) onEdge(intent.direction);
  }
}

class _FullscreenIntent extends Intent {
  const _FullscreenIntent();
}

class _FullscreenLetterIntent extends Intent {
  const _FullscreenLetterIntent();
}

class _BackIntent extends Intent {
  const _BackIntent();
}

/// Tracks how deep the page stack is and whether the player is on top, for the back arrow.
class _RouteWatcher extends NavigatorObserver {
  _RouteWatcher(this.onChange);

  final VoidCallback onChange;
  final _stack = <Route<dynamic>>[];

  int get depth => _stack.length;
  bool get inPlayer => _stack.isNotEmpty && _stack.last.settings.name == 'player';

  /// The top-bar item the current page belongs to: the nearest tab page beneath it, else Home.
  TopBarItem get activeTab {
    final name = _tabName;
    if (name == null) return TopBarItem.home;
    if (name.startsWith('library:')) return TopBarItem.library;
    return TopBarItem.values.firstWhere((t) => t.name == name, orElse: () => TopBarItem.home);
  }

  /// Which library the current page belongs to, when [activeTab] is a library.
  String? get activeLibraryId {
    final name = _tabName;
    return name != null && name.startsWith('library:') ? name.substring(8) : null;
  }

  String? get _tabName {
    for (final r in _stack.reversed) {
      final name = r.settings.name;
      if (name != null && name.startsWith('tab:')) return name.substring(4);
    }
    return null;
  }

  /// True when the current page is itself a top-bar destination (not a title or genre opened from one).
  bool get onTabRoot => _stack.length <= 1 || (_stack.last.settings.name?.startsWith('tab:') ?? false);

  void _changed() => WidgetsBinding.instance.addPostFrameCallback((_) => onChange());

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _stack.add(route);
    _changed();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _changed();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _changed();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (i >= 0 && newRoute is PageRoute) {
      _stack[i] = newRoute;
    } else {
      _stack.remove(oldRoute);
      if (newRoute is PageRoute) _stack.add(newRoute);
    }
    _changed();
  }
}
