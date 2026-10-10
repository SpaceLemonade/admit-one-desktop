import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'api/api.dart';
import 'app/app_scope.dart';
import 'app/playback.dart';
import 'app/settings.dart';
import 'app/trailers.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/roulette_screen.dart';
import 'screens/search_screen.dart';
import 'screens/sign_in_screen.dart';
import 'screens/title_screen.dart';
import 'theme/ember.dart';
import 'widgets/top_bar.dart';

const _defaultServer = 'http://192.0.2.10:8096';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await windowManager.ensureInitialized();
  final store = SessionStore();
  final deviceId = await store.deviceId();
  var session = await store.load();
  // Until the sign-in screen lands: BLOCKBUSTER_DEV_KEY=1 signs in with the laptop's API key.
  if (session == null && Platform.environment['BLOCKBUSTER_DEV_KEY'] == '1') {
    final key = File('${Platform.environment['HOME']}/.config/send-to-jellyfin/api-key').readAsStringSync().trim();
    session = Session(serverUrl: _defaultServer, userId: '43bae058534e488e9b94f26d672088c3', accessToken: key, userName: 'SpaceLemonade');
  }
  final client = session == null ? null : JellyfinClient.withSession(session, deviceId: deviceId);
  final settings = Settings.load();
  if (settings.startFullscreen) unawaited(windowManager.setFullScreen(true));
  runApp(AppScope(store: store, deviceId: deviceId, client: client, settings: settings, child: const BlockbusterApp()));
}

class BlockbusterApp extends StatelessWidget {
  const BlockbusterApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return MaterialApp(
      title: 'Blockbuster',
      debugShowCheckedModeBanner: false,
      theme: Ember.theme(),
      home: ValueListenableBuilder<JellyfinClient?>(
        valueListenable: scope.client,
        builder: (context, client, _) => client == null ? const SignInScreen() : const _Shell(),
      ),
    );
  }
}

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

  Future<void> _toggleFullscreen() async => windowManager.setFullScreen(!await windowManager.isFullScreen());

  void _back() {
    final nav = _nav.currentState!;
    if (nav.canPop()) nav.pop();
  }

  @override
  void initState() {
    super.initState();
    // Development aid: BLOCKBUSTER_START=movies|shows|genres opens that screen at launch.
    final start = Platform.environment['BLOCKBUSTER_START'];
    final open = Platform.environment['BLOCKBUSTER_OPEN']; // an item id to open on the title page
    if (open != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final item = await AppScope.of(context).api.item(open);
        _openItem(item);
        // Development aids: BLOCKBUSTER_PLAY=1 starts playing it; BLOCKBUSTER_TRAILER=1 its trailer.
        if (Platform.environment['BLOCKBUSTER_PLAY'] == '1') {
          await Future<void>.delayed(const Duration(seconds: 2));
          final ctx = _nav.currentContext;
          if (ctx != null && ctx.mounted) await playItem(ctx, item, fromStart: Platform.environment['BLOCKBUSTER_FROM_START'] == '1');
        }
        if (Platform.environment['BLOCKBUSTER_TRAILER'] == '1') {
          await Future<void>.delayed(const Duration(seconds: 2));
          final ctx = _nav.currentContext;
          if (ctx != null && ctx.mounted) await playTrailer(ctx, item);
        }
      });
    }
    if (start != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _goTo(TopBarItem.values.firstWhere((t) => t.name == start, orElse: () => TopBarItem.home)));
    }
  }

  Future<BaseItem?> _view(String collectionType) async {
    _views ??= await AppScope.of(context).api.userViews();
    return _views!.where((v) => v.collectionType == collectionType).firstOrNull;
  }

  void _openItem(BaseItem item) {
    if (item.type == 'BoxSet') {
      _nav.currentState!.push(MaterialPageRoute(
        builder: (_) => LibraryScreen(parent: item, active: TopBarItem.genres, onOpenItem: _openItem, onTopBar: _goTo),
      ));
      return;
    }
    _nav.currentState!.push(MaterialPageRoute(builder: (_) => TitleScreen(item)));
  }

  Future<void> _goTo(TopBarItem where) async {
    final nav = _nav.currentState!;
    switch (where) {
      case TopBarItem.home:
        nav.popUntil((r) => r.isFirst);
      case TopBarItem.movies || TopBarItem.shows || TopBarItem.genres:
        final type = switch (where) { TopBarItem.movies => 'movies', TopBarItem.shows => 'tvshows', _ => 'boxsets' };
        final view = await _view(type);
        if (view == null) return;
        nav.popUntil((r) => r.isFirst);
        nav.push(MaterialPageRoute(builder: (_) => LibraryScreen(parent: view, active: where, onOpenItem: _openItem, onTopBar: _goTo)));
      case TopBarItem.search:
        nav.popUntil((r) => r.isFirst);
        nav.push(MaterialPageRoute(builder: (_) => SearchScreen(onOpenItem: _openItem, onTopBar: _goTo)));
      case TopBarItem.roulette:
        nav.popUntil((r) => r.isFirst);
        nav.push(MaterialPageRoute(builder: (_) => RouletteScreen(onTopBar: _goTo, onOpenItem: _openItem)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.f11): _FullscreenIntent(),
        SingleActivator(LogicalKeyboardKey.keyF): _FullscreenIntent(),
        SingleActivator(LogicalKeyboardKey.escape): _BackIntent(),
      },
      child: Actions(
        actions: {
          _FullscreenIntent: CallbackAction<_FullscreenIntent>(onInvoke: (_) => _toggleFullscreen()),
          _BackIntent: CallbackAction<_BackIntent>(onInvoke: (_) => _back()),
        },
        child: Stack(
          children: [
            Navigator(
              key: _nav,
              observers: [_routes],
              onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => HomeScreen(onOpenItem: _openItem, onTopBar: _goTo)),
            ),
            // Back arrow on every page past the first, except over the player (Esc does the same).
            if (_routes.depth > 1 && !_routes.inPlayer)
              Positioned(
                left: MediaQuery.sizeOf(context).width < 760 ? 6 : (MediaQuery.sizeOf(context).width < 1100 ? 14 : 30),
                top: MediaQuery.sizeOf(context).width < 760 ? 8 : 18,
                child: _BackButton(onPressed: _back),
              ),
          ],
        ),
      ),
    );
  }
}

class _FullscreenIntent extends Intent {
  const _FullscreenIntent();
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

/// The round back arrow at the top left. Mouse only: on the keyboard, Esc goes back.
class _BackButton extends StatefulWidget {
  const _BackButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<_BackButton> createState() => _BackButtonState();
}

class _BackButtonState extends State<_BackButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: _hover ? Ember.white : const Color(0x991C1D17), shape: BoxShape.circle),
          child: Icon(Icons.arrow_back_rounded, size: 24, color: _hover ? Ember.groundDeep : Ember.white),
        ),
      ),
    );
  }
}
