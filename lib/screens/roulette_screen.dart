import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app/disk_cache.dart';
import '../app/double_feature.dart';
import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/genres.dart';
import '../app/playback.dart';
import '../app/programme.dart';
import '../app/roulette.dart';
import '../app/trailers.dart';
import '../player/live_players.dart';
import '../player/player_screen.dart';
import '../app/form_factor.dart';
import '../theme/ember.dart';
import '../widgets/baked_gradient.dart';
import '../widgets/ember_button.dart';
import '../widgets/top_bar.dart';
import 'channels_view.dart';

/// What the Roulette page is doing: one random pick, a pair of films to watch back to back, or
/// the channels.
enum RouletteMode {
  spin('Spin'),
  doubleFeature('Double feature'),
  channels('Channels');

  const RouletteMode(this.label);
  final String label;
}

/// Roulette: a reel of posters spins sideways like a slot machine and stops on a random film or
/// show, then its details, its trailer (when it has one) and Play / Spin again. In Double feature
/// the reel spins twice: a film, then a second one that goes with it. Genre and length filters
/// narrow what the reel holds. The mode and filters are kept while the app runs.
class RouletteScreen extends StatefulWidget {
  const RouletteScreen({super.key, required this.onTopBar, required this.onOpenItem, this.initialMode});

  final void Function(TopBarItem item) onTopBar;
  final void Function(BaseItem item) onOpenItem;
  final RouletteMode? initialMode;

  @override
  State<RouletteScreen> createState() => _RouletteScreenState();
}

class _RouletteScreenState extends State<RouletteScreen> with SingleTickerProviderStateMixin {
  static const _reelSize = 30;
  static const _winner = 25;
  static const _gap = 14.0;
  static double get _posterW => phoneLayout ? 120 : 150;
  static double get _posterH => phoneLayout ? 180 : 225;

  // remembered between visits while the app runs
  static RouletteMode _mode = RouletteMode.spin;
  static BaseItem? _genre;
  static LengthFilter _length = LengthFilter.any;
  static MoodPreset _mood = MoodPreset.any;

  // The spin: a quick wind-up, then a long glide to a stop. The curve keeps the top speed low
  // enough that a poster moves well under its own width per frame (the app draws 60 frames a
  // second on Linux); the earlier curve started at full tilt, which read as flicker, not speed.
  late final AnimationController _spin = AnimationController(vsync: this, duration: _longSpin);
  late final Animation<double> _offset = CurvedAnimation(parent: _spin, curve: const Cubic(0.22, 0.34, 0.12, 1));
  static const _longSpin = Duration(milliseconds: 5200), _shortSpin = Duration(milliseconds: 3800);
  double _lastValue = 0;
  List<BaseItem> _reel = const [];
  bool _landed = false;
  String? _problem; // shown in place of the result when there is nothing to show
  Player? _trailer;
  VideoController? _trailerView;
  bool _trailerLooked = false;
  int _run = 0; // bumped by every new spin, so a slow answer for an older one is dropped
  List<BaseItem>? _genres;

  // Double feature
  BaseItem? _first;
  Pairing? _second;
  bool _seekingSecond = false;

  // A saved evening on offer (Double feature): where it stopped, and where Carry on starts
  EveningStore get _evenings => EveningStore(directory: AppScope.of(context).store.directory);
  EveningStage? _carryStage;
  String? _carryLine;
  Duration _carryPosition = Duration.zero;

  BaseItem? get _result => _landed && _reel.length > _winner ? _reel[_winner] : null;

  @override
  void initState() {
    super.initState();
    if (widget.initialMode != null) _mode = widget.initialMode!;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadGenres();
      _start();
    });
  }

  Future<void> _loadGenres() async {
    try {
      final api = AppScope.of(context).api;
      final genres = await loadGenres(api, await api.userViews());
      if (mounted) setState(() => _genres = genres);
    } catch (_) {}
  }

  /// A new spin for the current mode.
  void _start() => switch (_mode) {
    RouletteMode.spin => _spinOnce(),
    RouletteMode.doubleFeature => _openDouble(),
    RouletteMode.channels => _stopTrailer(),
  };

  void _setMode(RouletteMode mode) {
    if (mode == _mode) return;
    _spin.stop();
    setState(() {
      _mode = mode;
      _landed = false;
      _problem = null;
      _reel = const [];
    });
    _start();
  }

  void _setFilters({BaseItem? genre, bool clearGenre = false, LengthFilter? length}) {
    setState(() {
      if (clearGenre) _genre = null;
      if (genre != null) _genre = genre;
      if (length != null) _length = length;
    });
    _start();
  }

  void _setMood(MoodPreset mood) {
    setState(() => _mood = mood);
    _spinOnce();
  }

  Future<void> _reset() async {
    _run++;
    _spin.stop();
    await _stopTrailer();
    if (!mounted) return;
    setState(() {
      _landed = false;
      _problem = null;
      _trailerLooked = false;
      _first = null;
      _second = null;
      _seekingSecond = false;
      _carryStage = null;
      _carryLine = null;
    });
  }

  /// A new Double feature page: a saved evening is offered to carry on; otherwise a spin.
  Future<void> _openDouble() async {
    await _reset();
    final run = _run;
    if (!mounted) return;
    final saved = await _readEvening();
    if (!mounted || run != _run) return;
    switch (saved) {
      case _Carry():
        setState(() {
          _first = saved.first;
          _second = Pairing(saved.second, saved.reason, first: saved.first);
          _carryStage = saved.stage;
          _carryLine = saved.line;
          _carryPosition = saved.position;
          _landed = true;
        });
      case _Continue():
        await _runEvening(saved.stage, saved.first, saved.second, saved.reason);
      case null:
        await _spinDouble();
    }
  }

  /// Where the saved evening stands, read from the server: a film just left is either watched
  /// through (on to the lobby, or the evening is over after the second) or to be carried on.
  Future<_Saved?> _readEvening() async {
    final api = AppScope.of(context).api;
    final key = EveningStore.keyFor(api);
    final saved = _evenings.load(key);
    if (saved == null) return null;
    try {
      final first = await api.item(saved.firstId);
      final second = await api.item(saved.secondId);
      switch (saved.stage) {
        case EveningStage.lobby || EveningStage.intermission:
          return _Carry(saved.stage, first, second, saved.reason, stoppedLine(saved.stage, null, Duration.zero), Duration.zero);
        case EveningStage.firstFilm || EveningStage.secondFilm:
          final film = saved.stage == EveningStage.firstFilm ? first : second;
          var outro = Duration.zero;
          try {
            outro = (await api.mediaSegments(film.id)).where((s) => s.isCredits).map((s) => s.start).fold(Duration.zero, (a, b) => a == Duration.zero || b < a ? b : a);
          } catch (_) {}
          final stop = FilmStops.since(film.id, saved.stageStartedAt);
          final data = film.userData;
          final position = stop ?? data?.position ?? Duration.zero; // for the done check
          final done = filmDone(position: position, runtime: film.runTime, played: stop == null && (data?.played ?? false), outroStart: outro == Duration.zero ? null : outro, stageStartedAt: saved.stageStartedAt, now: DateTime.now());
          if (done && saved.stage == EveningStage.secondFilm) {
            _evenings.forget(key);
            return null;
          }
          if (done) {
            _evenings.save(key, saved.at(EveningStage.lobby));
            return _Continue(EveningStage.lobby, first, second, saved.reason);
          }
          final shown = resumeAt(noted: stop, server: data?.position ?? Duration.zero, runtime: film.runTime);
          return _Carry(saved.stage, first, second, saved.reason, stoppedLine(saved.stage, film.name, shown), shown);
      }
    } catch (_) {
      // the films can't be read (the server is away): the evening stays saved for next time
      return null;
    }
  }

  /// Carry on, or a new evening: the steps from [stage] on, saving the evening as each one begins.
  Future<void> _runEvening(EveningStage stage, BaseItem first, BaseItem second, String reason, {Duration watched = Duration.zero}) async {
    await _stopTrailer();
    if (!mounted) return;
    final api = AppScope.of(context).api;
    final key = EveningStore.keyFor(api);
    final intermission = PauseStep(
      countdown: const Duration(minutes: intermissionMinutes),
      builder: (context, controls) => Intermission(first: first, second: second, controls: controls, onEnd: () => _evenings.forget(key)),
    );
    final fresh = stage == EveningStage.firstFilm && watched == Duration.zero;
    final (steps, stages) = switch (stage) {
      EveningStage.firstFilm => (<ProgrammeStep>[FilmStep(first, bumper: fresh, resume: !fresh, startAt: fresh ? null : watched), lobbyClip, intermission, FilmStep(second)], [EveningStage.firstFilm, EveningStage.lobby, EveningStage.intermission, EveningStage.secondFilm]),
      EveningStage.lobby => (<ProgrammeStep>[lobbyClip, intermission, FilmStep(second)], [EveningStage.lobby, EveningStage.intermission, EveningStage.secondFilm]),
      EveningStage.intermission => (<ProgrammeStep>[intermission, FilmStep(second)], [EveningStage.intermission, EveningStage.secondFilm]),
      EveningStage.secondFilm => (<ProgrammeStep>[FilmStep(second, bumper: watched == Duration.zero, resume: watched != Duration.zero, startAt: watched == Duration.zero ? null : watched)], [EveningStage.secondFilm]),
    };
    final base = SavedEvening(stage: stage, firstId: first.id, secondId: second.id, reason: reason, stageStartedAt: DateTime.now(), savedAt: DateTime.now());
    await playProgramme(context, steps, onStep: (index, _) => _evenings.save(key, base.at(stages[index], watched: index == 0 ? watched : Duration.zero)));
    // back on the page: the evening is over, or it stopped somewhere and is offered again
    if (mounted) await _openDouble();
  }

  /// Spin the reel to stop on [winner], with [pool] around it. Completes when it has stopped.
  Future<void> _spinTo(List<BaseItem> pool, BaseItem winner, {Duration duration = _longSpin}) async {
    final api = AppScope.of(context).api;
    final reel = fillReel(pool, winner: winner, size: _reelSize, winnerIndex: _winner);
    setState(() {
      _reel = reel;
      _landed = false;
    });
    // Have every poster on the reel decoded before it moves: one arriving mid-spin pops in and
    // costs a hitch. (Bounded, so a slow server delays the spin only so long.)
    try {
      await Future.wait([
        for (final it in reel.toSet())
          if (api.posterUrl(it, maxHeight: _posterPixels) case final url?) precacheImage(cachedImage(url.toString()), context).catchError((_) {}),
      ]).timeout(const Duration(milliseconds: 2500));
    } catch (_) {}
    if (!mounted) return;
    _lastValue = 0;
    _spin.duration = duration;
    await _spin.forward(from: 0).orCancel.catchError((_) {});
    if (mounted && _spin.isCompleted) setState(() => _landed = true);
  }

  Future<void> _spinOnce() async {
    await _reset();
    final run = _run;
    if (!mounted) return;
    final api = AppScope.of(context).api;
    final List<BaseItem> pool;
    try {
      pool = await roulettePool(api, genre: _genre, maxMinutes: maxMinutes(_length, DateTime.now()), mood: _mood, want: _reelSize);
    } catch (_) {
      if (mounted && run == _run) setState(() => _problem = "COULDN'T REACH THE LIBRARY");
      return;
    }
    if (!mounted || run != _run) return;
    if (pool.isEmpty) {
      setState(() => _problem = 'NOTHING FITS THESE FILTERS');
      return;
    }
    await _spinTo(pool, pool.first);
    if (mounted && run == _run && _landed) _loadTrailer();
  }

  Future<void> _spinDouble() async {
    await _reset();
    final run = _run;
    if (!mounted) return;
    final api = AppScope.of(context).api;
    final now = DateTime.now();
    try {
      final inGenre = _genre == null ? null : await genreMembership(api, _genre!);
      // a few first films are tried in case one has nothing to pair with
      final firsts = await roulettePool(api, genre: _genre, maxMinutes: doubleFeatureLimit(_length, now), filmsOnly: true, want: _reelSize);
      if (!mounted || run != _run) return;
      if (firsts.isEmpty) {
        setState(() => _problem = 'NOTHING FITS THESE FILTERS');
        return;
      }
      Pairing? pair;
      BaseItem? first;
      for (final candidate in firsts.take(4)) {
        final limit = doubleFeatureLimit(_length, now, first: candidate);
        pair = await findPairing(api, candidate, keep: (f) => fitsLength(f, limit) && (inGenre?.call(f) ?? true));
        if (!mounted || run != _run) return;
        if (pair != null) {
          first = pair.first; // with its credits
          break;
        }
      }
      if (first == null || pair == null) {
        setState(() => _problem = 'NO DOUBLE FEATURE FITS THESE FILTERS');
        return;
      }
      await _spinTo(firsts, first);
      if (!mounted || run != _run || !_landed) return;
      setState(() {
        _first = first;
        _seekingSecond = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 900)); // a beat on the first film
      if (!mounted || run != _run) return;
      await _spinTo([first, ...firsts.skip(1)], pair.film, duration: _shortSpin);
      if (!mounted || run != _run || !_landed) return;
      setState(() {
        _second = pair;
        _seekingSecond = false;
      });
    } catch (_) {
      if (mounted && run == _run) setState(() => _problem = "COULDN'T REACH THE LIBRARY");
    }
  }

  /// Keep the first film and spin for a different second one.
  Future<void> _swapSecond() async {
    final first = _first, current = _second;
    if (first == null || current == null) return;
    final run = ++_run;
    final api = AppScope.of(context).api;
    setState(() {
      _second = null;
      _seekingSecond = true;
      _landed = false;
    });
    try {
      final inGenre = _genre == null ? null : await genreMembership(api, _genre!);
      final limit = doubleFeatureLimit(_length, DateTime.now(), first: first);
      final pair = await findPairing(api, first, keep: (f) => f.id != current.film.id && fitsLength(f, limit) && (inGenre?.call(f) ?? true));
      if (!mounted || run != _run) return;
      if (pair == null) {
        setState(() {
          _second = current; // nothing else goes with it: keep the one we had
          _seekingSecond = false;
          _landed = true;
        });
        _toast('Nothing else pairs with ${first.name}');
        return;
      }
      await _spinTo([current.film, first, ..._reel.where((r) => r.id != pair.film.id)], pair.film, duration: _shortSpin);
      if (!mounted || run != _run || !_landed) return;
      setState(() {
        _second = pair;
        _seekingSecond = false;
      });
    } catch (_) {
      if (mounted && run == _run) setState(() => _problem = "COULDN'T REACH THE LIBRARY");
    }
  }

  void _toast(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, width: 420));

  Future<void> _loadTrailer() async {
    final it = _result;
    if (it == null) return;
    final api = AppScope.of(context).api;
    final online = AppScope.of(context).settings.streamTrailersOnline;
    try {
      final source = await findTrailer(api, it, allowOnline: online);
      if (!mounted || _result?.id != it.id) return;
      if (source != null) {
        final p = trackPlayer(Player(configuration: const PlayerConfiguration(logLevel: MPVLogLevel.error)));
        await secureMpv(p.platform);
        final v = VideoController(p);
        if (source.online) {
          final mpv = p.platform as dynamic;
          await mpv.setProperty('ytdl', 'yes');
          await mpv.setProperty('ytdl-format', youtubeFormat);
        }
        // the reel may have been spun again, or the page left, while the player was being set up
        if (!mounted || _result?.id != it.id) {
          await disposePlayer(p);
          return;
        }
        setState(() {
          _trailer = p;
          _trailerView = v;
        });
        await p.open(Media(source.url));
      }
    } catch (_) {}
    if (mounted) setState(() => _trailerLooked = true);
  }

  Future<void> _stopTrailer() async {
    final p = _trailer;
    _trailer = null;
    _trailerView = null;
    if (p != null) await disposePlayer(p);
  }

  /// The reel's posters are asked for at the size they are drawn on this screen.
  int get _posterPixels => artPixels(context, _posterH);

  @override
  void dispose() {
    _run++;
    _spin.dispose();
    _stopTrailer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          TopBar(active: TopBarItem.roulette, onSelect: widget.onTopBar),
          const SizedBox(height: 10),
          _controls(context),
          if (_mode == RouletteMode.spin) ...[
            const SizedBox(height: 8),
            _moodStrip(context),
          ],
          const SizedBox(height: 6),
          Expanded(
            child: _mode == RouletteMode.channels
                ? ChannelsView(onOpenItem: widget.onOpenItem)
                : Column(
                    children: [
                      _reelView(context),
                      const SizedBox(height: 22),
                      Expanded(
                        child: _problem != null
                            ? _message(context, _problem!, retry: true)
                            : _mode == RouletteMode.doubleFeature
                            ? _doublePanel(context)
                            : _landed
                            ? _resultPanel(context)
                            : _message(context, 'SPINNING…'),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// The mode switch on the left, the filters on the right.
  Widget _controls(BuildContext context) {
    final filters = _mode != RouletteMode.channels;
    if (phoneLayout) return _phoneControls(context, filters);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 48),
      child: FocusTraversalGroup(
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final m in RouletteMode.values) ...[EmberButton(label: m.label, primary: m == _mode, onPressed: () => _setMode(m)), const SizedBox(width: 8)],
                ],
              ),
              if (filters)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Builder(
                      builder: (context) => EmberButton(icon: Icons.theater_comedy_outlined, label: _genre?.name ?? 'Any genre', primary: _genre != null, onPressed: () => _pickGenre(context)),
                    ),
                    const SizedBox(width: 8),
                    Builder(
                      builder: (context) => EmberButton(icon: Icons.schedule_rounded, label: _length.label, primary: _length != LengthFilter.any, onPressed: () => _pickLength(context)),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _moodStrip(BuildContext context) {
    final side = phoneLayout ? gutter(0) : 48.0;
    return SizedBox(
      height: 38,
      child: FocusTraversalGroup(
        child: Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: side),
            child: Row(
              children: [
                Text(
                  'MOOD',
                  style: TextStyle(
                    fontFamily: Ember.textFont,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.8,
                    color: Ember.accent,
                  ),
                ),
                const SizedBox(width: 12),
                for (final m in MoodPreset.values) ...[
                  _MoodChip(
                    label: m.label,
                    selected: m == _mood,
                    onPressed: () => _setMood(m),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// On a phone: the three modes as one segmented strip across the screen, the filters as two
  /// equal buttons under it.
  Widget _phoneControls(BuildContext context, bool filters) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: gutter(0)),
      child: Column(
        children: [
          Container(
            height: 42,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: Ember.groundDeep, borderRadius: BorderRadius.circular(21)),
            child: Row(
              children: [
                for (final m in RouletteMode.values)
                  Expanded(
                    child: GestureDetector(
                      onTap: () => _setMode(m),
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: m == _mode ? Ember.accent : Colors.transparent, borderRadius: BorderRadius.circular(18)),
                        child: Text(m.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelLarge!.copyWith(fontSize: 14, color: m == _mode ? Ember.onAccent : Ember.text)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (filters) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Builder(
                    builder: (context) => EmberButton(icon: Icons.theater_comedy_outlined, label: _genre?.name ?? 'Any genre', primary: _genre != null, onPressed: () => _pickGenre(context)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Builder(
                    builder: (context) => EmberButton(icon: Icons.schedule_rounded, label: _length.label, primary: _length != LengthFilter.any, onPressed: () => _pickLength(context)),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<T?> _menu<T>(BuildContext anchor, List<(T, String, bool)> choices) {
    final box = anchor.findRenderObject()! as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset(0, box.size.height + 6), ancestor: overlay);
    final t = Theme.of(context).textTheme.labelLarge!;
    return showMenu<T>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, overlay.size.width - at.dx - box.size.width, 0),
      color: Ember.raised,
      elevation: 12,
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 300, maxHeight: 520),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Ember.line),
      ),
      items: [
        for (final (value, label, chosen) in choices)
          PopupMenuItem<T>(
            value: value,
            height: 40,
            child: Row(
              children: [
                SizedBox(width: 26, child: chosen ? Icon(Icons.check_rounded, size: 18, color: Ember.accent) : null),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.copyWith(color: Ember.white),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _pickGenre(BuildContext anchor) async {
    final genres = _genres ?? const [];
    const any = '';
    final picked = await _menu<String>(anchor, [(any, 'Any genre', _genre == null), for (final g in genres) (g.id, g.name, g.id == _genre?.id)]);
    if (picked == null || !mounted) return;
    if (picked == any) {
      if (_genre != null) _setFilters(clearGenre: true);
    } else if (picked != _genre?.id) {
      _setFilters(genre: genres.firstWhere((g) => g.id == picked));
    }
  }

  Future<void> _pickLength(BuildContext anchor) async {
    final late = minutesToBedtime(DateTime.now()) < 60;
    final picked = await _menu<LengthFilter>(anchor, [
      for (final l in LengthFilter.values)
        if (l != LengthFilter.bedtime || !late || _length == l) (l, l.label, l == _length),
    ]);
    if (picked != null && picked != _length && mounted) _setFilters(length: picked);
  }

  Widget _reelView(BuildContext context) {
    final api = AppScope.of(context).api;
    final step = _posterW + _gap;
    return SizedBox(
      height: _posterH + 30,
      child: LayoutBuilder(
        builder: (context, box) {
          final centre = box.maxWidth / 2 - _posterW / 2;
          return ClipRect(
            child: Stack(
              children: [
                // The reel is laid out once and only slid sideways; while it is moving fast
                // it is smeared along its travel, the way the eye sees a spinning wheel.
                AnimatedBuilder(
                  animation: _offset,
                  child: RepaintBoundary(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final it in _reel)
                          Padding(
                            padding: const EdgeInsets.only(right: _gap),
                            child: SizedBox(
                              width: _posterW,
                              height: _posterH,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: switch (api.posterUrl(it, maxHeight: _posterPixels)) {
                                  final url? => Image(
                                      image: cachedImage(url.toString()),
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true,
                                      errorBuilder: (_, _, _) => ColoredBox(color: Ember.raised),
                                    ),
                                  null => ColoredBox(color: Ember.raised),
                                },
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  builder: (context, reel) {
                    final travel = _winner * step;
                    final speed = ((_offset.value - _lastValue) * travel).abs();
                    _lastValue = _offset.value;
                    final blur = Platform.environment['ADMITONE_NO_SPIN_BLUR'] == '1' ? 0.0 : (speed * 0.18).clamp(0.0, 8.0);
                    final moved = Transform.translate(offset: Offset(centre - _offset.value * travel, 15), child: reel);
                    // Clip strictly to the visible viewport BEFORE blurring so ImageFiltered operates on
                    // viewport width rather than the full unclipped reel strip.
                    final clippedMoved = SizedBox(
                      width: box.maxWidth,
                      height: _posterH + 30,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          minWidth: 0,
                          maxWidth: double.infinity,
                          minHeight: 0,
                          maxHeight: double.infinity,
                          child: moved,
                        ),
                      ),
                    );
                    return blur < 0.6
                        ? clippedMoved
                        : ImageFiltered(
                            imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: 0.01, tileMode: TileMode.decal),
                            child: clippedMoved,
                          );
                  },
                ),
                // edges fade into the ground; the frame marks where it stops
                Positioned.fill(
                  child: IgnorePointer(
                    child: BakedGradient(colors: [Ember.ground, Ember.ground.withValues(alpha: 0), Ember.ground.withValues(alpha: 0), Ember.ground], stops: [0, 0.22, 0.78, 1]),
                  ),
                ),
                Positioned(
                  left: centre - 7,
                  top: 8,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    width: _posterW + 14,
                    height: _posterH + 14,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: _landed ? Ember.white : Ember.accent, width: 3),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _message(BuildContext context, String text, {bool retry = false}) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          text,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.displayMedium?.copyWith(color: Ember.accent),
        ),
        if (retry) ...[const SizedBox(height: 14), EmberButton(label: 'Spin again', onPressed: _start, autofocus: true)],
      ],
    ),
  );

  Widget _resultPanel(BuildContext context) {
    final it = _result!;
    final facts = [
      if (it.productionYear != null) '${it.productionYear}',
      if (it.officialRating != null) it.officialRating!,
      if (it.isSeries) 'Series' else if (it.runTime != null) '${it.runTime!.inMinutes} min',
    ].join('   ');
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 1000;
        final trailerWidth = phoneLayout ? box.maxWidth - 2 * gutter(0) : (narrow ? (box.maxWidth - 60).clamp(240.0, 480.0) : 480.0);
        final details = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              it.name.toUpperCase(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.displayLarge?.copyWith(fontSize: phoneLayout ? 36 : (narrow ? 40 : 52)),
            ),
            const SizedBox(height: 4),
            Text(facts, style: TextStyle(color: Ember.textMuted, fontSize: 15)),
            const SizedBox(height: 10),
            Text(it.overview ?? '', maxLines: 4, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge),
            const SizedBox(height: 18),
            if (phoneLayout)
              // a phone: Play across the width, the other two side by side under it
              Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: EmberButton(
                      label: 'Play',
                      icon: Icons.play_arrow_rounded,
                      primary: true,
                      onPressed: () async {
                        await _stopTrailer();
                        if (context.mounted) await playItem(context, it);
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: EmberButton(label: 'Spin again', icon: Icons.shuffle_rounded, onPressed: _spinOnce)),
                      const SizedBox(width: 10),
                      Expanded(child: EmberButton(label: 'More Info', icon: Icons.info_outline_rounded, onPressed: () => widget.onOpenItem(it))),
                    ],
                  ),
                ],
              )
            else
            FocusTraversalGroup(
              child: Row(
                children: [
                  EmberButton(
                    label: 'Play',
                    icon: Icons.play_arrow_rounded,
                    autofocus: true,
                    onPressed: () async {
                      await _stopTrailer();
                      if (context.mounted) await playItem(context, it);
                    },
                  ),
                  const SizedBox(width: 10),
                  EmberButton(label: 'Spin again', icon: Icons.shuffle_rounded, onPressed: _spinOnce),
                  const SizedBox(width: 10),
                  EmberButton(label: 'More Info', onPressed: () => widget.onOpenItem(it)),
                ],
              ),
            ),
          ],
        );
        final trailer = Container(
          width: trailerWidth,
          height: trailerWidth * 9 / 16,
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Ember.text.withValues(alpha: 0.25)),
          ),
          clipBehavior: Clip.antiAlias,
          child: _trailerView != null
              ? Video(controller: _trailerView!, controls: NoVideoControls, fill: Colors.black)
              : Center(
                  child: _trailerLooked && isMobile && youTubeTrailer(it) != null
                      // a phone: the trailer is on YouTube only, and opens in the YouTube app
                      ? EmberButton(label: 'Watch the trailer', icon: Icons.smart_display_outlined, onPressed: () => openYouTubeTrailer(youTubeTrailer(it)!))
                      : Text(
                          _trailerLooked ? 'NO TRAILER FOR THIS ONE' : '',
                          style: TextStyle(fontFamily: Ember.titleFont, fontSize: 24, color: Ember.textMuted),
                        ),
                ),
        );
        if (narrow) {
          // A half-screen tile: details on top, the trailer underneath, scrolling if need be.
          return SingleChildScrollView(
            padding: EdgeInsets.symmetric(horizontal: gutter(30)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                details,
                const SizedBox(height: 22),
                Center(child: trailer),
                const SizedBox(height: 24),
              ],
            ),
          );
        }
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 48),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: details),
                  const SizedBox(width: 36),
                  trailer,
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Double feature: the two films side by side as they are chosen, then why they go together,
  /// the whole evening's length and Play / Spin again / Swap second.
  Widget _doublePanel(BuildContext context) {
    final first = _first, second = _second;
    if (first == null) return _message(context, 'SPINNING…');
    final total = (first.runTime?.inMinutes ?? 0) + intermissionMinutes + (second?.film.runTime?.inMinutes ?? 0);
    String hm(int m) => m >= 60 ? '${m ~/ 60} h ${m % 60} min' : '$m min';
    final done = second != null && !_seekingSecond;
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: gutter(48)),
      child: Column(
        children: [
          // side by side, or one above the other in a narrow window
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 28,
            runSpacing: phoneLayout ? 4 : 14,
            children: [
              _Feature(label: 'FEATURE PRESENTATION', film: first, onOpen: () => widget.onOpenItem(first)),
              Text('+', style: Theme.of(context).textTheme.displayLarge?.copyWith(color: Ember.accent, fontSize: phoneLayout ? 36 : null)),
              second == null ? const _Feature(label: 'SECOND FEATURE') : _Feature(label: 'SECOND FEATURE', film: second.film, onOpen: () => widget.onOpenItem(second.film)),
            ],
          ),
          const SizedBox(height: 14),
          AnimatedOpacity(
            opacity: done ? 1 : 0,
            duration: const Duration(milliseconds: 250),
            child: Column(
              children: [
                Text(
                  second?.reason ?? '',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontFamily: Ember.titleFont, fontSize: phoneLayout ? 26 : 30, color: Ember.accent, letterSpacing: 1),
                ),
                const SizedBox(height: 2),
                if (_carryLine == null) Text('${hm(total)} with a $intermissionMinutes-minute intermission', style: TextStyle(color: Ember.textMuted, fontSize: 15)),
                const SizedBox(height: 14),
                if (done && _carryLine != null) ...[
                  Text(_carryLine!, textAlign: TextAlign.center, style: TextStyle(fontFamily: Ember.titleFont, fontSize: phoneLayout ? 24 : 28, color: Ember.text, letterSpacing: 1)),
                  const SizedBox(height: 14),
                  FocusTraversalGroup(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        EmberButton(label: 'Carry on', icon: Icons.play_arrow_rounded, primary: true, autofocus: true, onPressed: _carryOn),
                        const SizedBox(width: 10),
                        EmberButton(label: 'Spin again', icon: Icons.shuffle_rounded, onPressed: _forgetAndSpin),
                      ],
                    ),
                  ),
                ] else if (done && phoneLayout)
                  Column(
                    children: [
                      SizedBox(width: double.infinity, child: EmberButton(label: 'Play double feature', icon: Icons.play_arrow_rounded, primary: true, onPressed: () => _playDouble(first, second.film, second.reason))),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: EmberButton(label: 'Spin again', icon: Icons.shuffle_rounded, onPressed: _spinDouble)),
                          const SizedBox(width: 10),
                          Expanded(child: EmberButton(label: 'Swap second', icon: Icons.swap_horiz_rounded, onPressed: _swapSecond)),
                        ],
                      ),
                    ],
                  )
                else if (done)
                  FocusTraversalGroup(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        EmberButton(label: 'Play double feature', icon: Icons.play_arrow_rounded, primary: true, autofocus: true, onPressed: () => _playDouble(first, second.film, second.reason)),
                        const SizedBox(width: 10),
                        EmberButton(label: 'Spin again', icon: Icons.shuffle_rounded, onPressed: _spinDouble),
                        const SizedBox(width: 10),
                        EmberButton(label: 'Swap second', icon: Icons.swap_horiz_rounded, onPressed: _swapSecond),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  /// Bumper, the first film, "Let's All Go to the Lobby", a ten-minute intermission, bumper, the second film.
  /// The evening is saved as it goes, so leaving it can be carried on ([_openDouble]).
  Future<void> _playDouble(BaseItem first, BaseItem second, String reason) =>
      _runEvening(EveningStage.firstFilm, first, second, reason);

  /// Carry on the saved evening from where it stopped.
  Future<void> _carryOn() {
    final first = _first, second = _second?.film, stage = _carryStage;
    if (first == null || second == null || stage == null) return Future.value();
    return _runEvening(stage, first, second, _second!.reason, watched: _carryPosition);
  }

  /// Spin again from the carry-on card: the saved evening is forgotten.
  Future<void> _forgetAndSpin() async {
    _evenings.forget(EveningStore.keyFor(AppScope.of(context).api));
    await _openDouble();
  }
}

/// One film of a double feature: its billing, poster, name, year, length and director. Without a
/// film, an empty frame waiting for the reel. A click opens the film's page.
class _Feature extends StatelessWidget {
  const _Feature({required this.label, this.film, this.onOpen});

  final String label;
  final BaseItem? film;
  final VoidCallback? onOpen;

  static double get _posterW => phoneLayout ? 84 : 120;
  static double get _posterH => phoneLayout ? 126 : 180;

  @override
  Widget build(BuildContext context) {
    final f = film;
    final api = AppScope.of(context).api;
    final poster = f == null ? null : api.posterUrl(f, maxHeight: artPixels(context, _posterH));
    return SizedBox(
      width: phoneLayout ? MediaQuery.sizeOf(context).width - 2 * gutter(0) : 440,
      height: _posterH,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: MouseRegion(
          key: ValueKey(f?.id),
          cursor: f == null ? MouseCursor.defer : SystemMouseCursors.click,
          child: GestureDetector(
            onTap: onOpen,
            child: Row(
              children: [
                Container(
                  width: _posterW,
                  height: _posterH,
                  decoration: BoxDecoration(
                    color: Ember.raised,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Ember.line),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: poster == null
                      ? null
                      : Image(
                          image: cachedImage(poster.toString()),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                ),
                SizedBox(width: phoneLayout ? 14 : 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        label,
                        style: TextStyle(fontFamily: Ember.titleFont, fontSize: 20, color: Ember.textMuted, letterSpacing: 3),
                      ),
                      const SizedBox(height: 4),
                      Text(f?.name.toUpperCase() ?? '…', maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.displayMedium?.copyWith(fontSize: phoneLayout ? 28 : 38)),
                      if (f != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          [if (f.productionYear != null) '${f.productionYear}', if (f.runTime != null) '${f.runTime!.inMinutes} min'].join('   ·   '),
                          style: TextStyle(color: Ember.textMuted, fontSize: 15),
                        ),
                        if (f.directors.isNotEmpty)
                          Text(
                            'Directed by ${f.directors.first.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Ember.textMuted, fontSize: 15),
                          ),
                      ],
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
}

/// The interval between the two films: both posters, the second one's title, a countdown and
/// Start now. Enter starts the second film at once; Esc ends the evening.
class Intermission extends StatelessWidget {
  const Intermission({super.key, required this.first, required this.second, required this.controls, this.onEnd});

  final BaseItem first, second;
  final PauseControls controls;

  /// Called when the evening is ended on purpose (End the evening), before the programme is left.
  final VoidCallback? onEnd;

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    Widget poster(BaseItem f, {required bool next}) {
      final url = api.posterUrl(f, maxHeight: artPixels(context, 330));
      return Opacity(
        opacity: next ? 1 : 0.45,
        child: Container(
          width: 220,
          height: 330,
          decoration: BoxDecoration(
            color: Ember.raised,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: next ? Ember.white : Ember.line, width: next ? 3 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: url == null
              ? null
              : Image(
                  image: cachedImage(url.toString()),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
        ),
      );
    }

    // (scaled down to fit a phone held sideways; the laptop has room)
    return Padding(
      padding: const EdgeInsets.all(16),
      child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('INTERMISSION', style: Theme.of(context).textTheme.displayLarge?.copyWith(color: Ember.accent, fontSize: 84, letterSpacing: 6)),
          const SizedBox(height: 26),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              poster(first, next: false),
              const SizedBox(width: 40),
              Icon(Icons.arrow_forward_rounded, size: 44, color: Ember.textMuted),
              const SizedBox(width: 40),
              poster(second, next: true),
            ],
          ),
          const SizedBox(height: 26),
          Text('COMING UP: ${second.name.toUpperCase()}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.displayMedium),
          const SizedBox(height: 6),
          ValueListenableBuilder<Duration>(
            valueListenable: controls.remaining,
            builder: (context, left, _) => Text(
              'Starts in ${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}',
              style: TextStyle(fontFamily: Ember.textFont, fontWeight: FontWeight.w700, fontSize: 22, color: Ember.text, fontFeatures: [ui.FontFeature.tabularFigures()]),
            ),
          ),
          const SizedBox(height: 22),
          FocusTraversalGroup(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                EmberButton(label: 'Start now', icon: Icons.play_arrow_rounded, primary: true, autofocus: true, onPressed: controls.next),
                const SizedBox(width: 10),
                EmberButton(label: 'End the evening', onPressed: () {
                  onEnd?.call();
                  controls.exit();
                }),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }
}

/// What a saved evening comes to once read from the server.
sealed class _Saved {
  const _Saved(this.stage, this.first, this.second, this.reason);
  final EveningStage stage;
  final BaseItem first, second;
  final String reason;
}

/// Offered on the carry-on card.
class _Carry extends _Saved {
  const _Carry(super.stage, super.first, super.second, super.reason, this.line, this.position);
  final String line;
  final Duration position;
}

/// The first film was watched through: straight on to the lobby.
class _Continue extends _Saved {
  const _Continue(super.stage, super.first, super.second, super.reason);
}

class _MoodChip extends StatefulWidget {
  const _MoodChip({required this.label, required this.selected, required this.onPressed});

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  State<_MoodChip> createState() => _MoodChipState();
}

class _MoodChipState extends State<_MoodChip> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final lit = _focused || _hovered;
    final bg = lit ? Ember.white : (widget.selected ? Ember.accent.withValues(alpha: 0.24) : Colors.white.withValues(alpha: 0.06));
    final border = lit ? Ember.white : (widget.selected ? Ember.accent : Colors.white.withValues(alpha: 0.12));
    final fg = lit ? Ember.groundDeep : (widget.selected ? Ember.white : Ember.text);
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed())},
      onShowFocusHighlight: (v) {
        setState(() => _focused = v);
        if (v) Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 180));
      },
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 15),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: border, width: 1.5),
            boxShadow: lit ? [BoxShadow(color: Ember.accent.withValues(alpha: 0.4), blurRadius: 12)] : null,
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontFamily: Ember.textFont,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}
