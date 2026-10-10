import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app/disk_cache.dart';
import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/playback.dart';
import '../app/trailers.dart';
import '../player/live_players.dart';
import '../player/player_screen.dart';
import '../theme/ember.dart';
import '../widgets/baked_gradient.dart';
import '../widgets/ember_button.dart';
import '../widgets/top_bar.dart';

/// Roulette: a reel of posters spins sideways like a slot machine and stops on a random film or
/// show. Then its details, its trailer (when it has one) and Play / Spin again.
class RouletteScreen extends StatefulWidget {
  const RouletteScreen({super.key, required this.onTopBar, required this.onOpenItem});

  final void Function(TopBarItem item) onTopBar;
  final void Function(BaseItem item) onOpenItem;

  @override
  State<RouletteScreen> createState() => _RouletteScreenState();
}

class _RouletteScreenState extends State<RouletteScreen> with SingleTickerProviderStateMixin {
  static const _reelSize = 30;
  static const _winner = 25;
  static const _posterW = 150.0, _posterH = 225.0, _gap = 14.0;

  // The spin: a quick wind-up, then a long glide to a stop. The curve keeps the top speed low
  // enough that a poster moves well under its own width per frame (the app draws 60 frames a
  // second on Linux); the earlier curve started at full tilt, which read as flicker, not speed.
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 5200));
  late final Animation<double> _offset = CurvedAnimation(parent: _spin, curve: const Cubic(0.22, 0.34, 0.12, 1));
  double _lastValue = 0;
  double _speed = 0; // reel travel in the last frame, in logical pixels (for the motion blur)
  List<BaseItem> _reel = const [];
  bool _landed = false;
  bool _failed = false;
  Player? _trailer;
  VideoController? _trailerView;
  bool _trailerLooked = false;

  BaseItem? get _result => _landed && _reel.length > _winner ? _reel[_winner] : null;

  @override
  void initState() {
    super.initState();
    _spin.addStatusListener((s) {
      if (s == AnimationStatus.completed) {
        setState(() => _landed = true);
        _loadTrailer();
      }
    });
    _spinReel();
  }

  Future<void> _spinReel() async {
    final api = AppScope.of(context).api;
    await _stopTrailer();
    if (!mounted) return;
    setState(() {
      _landed = false;
      _failed = false;
      _trailerLooked = false;
    });
    List<BaseItem> items;
    try {
      items = (await api.items(
        includeItemTypes: const ['Movie', 'Series'],
        recursive: true,
        sortBy: const [SortBy.random],
        limit: _reelSize,
      )).items;
    } catch (_) {
      items = const [];
    }
    items = items.where((i) => i.hasPrimaryImage).toList();
    if (!mounted) return;
    if (items.length <= _winner) {
      setState(() => _failed = true);
      return;
    }
    setState(() => _reel = items);
    // Have every poster on the reel decoded before it moves: one arriving mid-spin pops in and
    // costs a hitch. (Bounded, so a slow server delays the spin only so long.)
    try {
      await Future.wait([
        for (final it in items)
          if (api.posterUrl(it, maxHeight: _posterPixels) case final url?) precacheImage(cachedImage(url.toString()), context).catchError((_) {}),
      ]).timeout(const Duration(milliseconds: 2500));
    } catch (_) {}
    if (!mounted) return;
    _lastValue = 0;
    _speed = 0;
    _spin.forward(from: 0);
  }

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
        final v = VideoController(p);
        if (source.online) {
          final mpv = p.platform as dynamic;
          await mpv.setProperty('ytdl', 'yes');
          await mpv.setProperty('ytdl-format', youtubeFormat);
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
    _spin.dispose();
    _stopTrailer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    final step = _posterW + _gap;
    return Scaffold(
      body: Column(
        children: [
          TopBar(active: TopBarItem.roulette, onSelect: widget.onTopBar),
          const SizedBox(height: 18),
          // The reel
          SizedBox(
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
                                      child: Image(image: cachedImage(api.posterUrl(it, maxHeight: _posterPixels).toString()), fit: BoxFit.cover, gaplessPlayback: true),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        builder: (context, reel) {
                          final travel = _winner * step;
                          _speed = ((_offset.value - _lastValue) * travel).abs();
                          _lastValue = _offset.value;
                          final blur = Platform.environment['ADMITONE_NO_SPIN_BLUR'] == '1' ? 0.0 : (_speed * 0.32).clamp(0.0, 14.0);
                          final moved = Transform.translate(offset: Offset(centre - _offset.value * travel, 15), child: reel);
                          return OverflowBox(
                            alignment: Alignment.topLeft,
                            minWidth: 0,
                            maxWidth: double.infinity,
                            minHeight: 0,
                            maxHeight: double.infinity,
                            child: blur < 0.6 ? moved : ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: 0.01, tileMode: TileMode.decal), child: moved),
                          );
                        },
                      ),
                      // edges fade into the ground; the frame marks where it stops
                      const Positioned.fill(
                        child: IgnorePointer(
                          child: BakedGradient(colors: [Ember.ground, Color(0x002F3128), Color(0x002F3128), Ember.ground], stops: [0, 0.22, 0.78, 1]),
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
          ),
          const SizedBox(height: 26),
          Expanded(child: _landed ? _resultPanel(context) : _spinningPanel(context)),
        ],
      ),
    );
  }

  Widget _spinningPanel(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _failed ? "COULDN'T REACH THE LIBRARY" : 'SPINNING…',
          style: Theme.of(context).textTheme.displayMedium?.copyWith(color: Ember.accent),
        ),
        if (_failed) ...[const SizedBox(height: 14), EmberButton(label: 'Spin again', onPressed: _spinReel, autofocus: true)],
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
        final trailerWidth = narrow ? (box.maxWidth - 60).clamp(240.0, 480.0) : 480.0;
        final details = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              it.name.toUpperCase(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.displayLarge?.copyWith(fontSize: narrow ? 40 : 52),
            ),
            const SizedBox(height: 4),
            Text(facts, style: const TextStyle(color: Ember.textMuted, fontSize: 15)),
            const SizedBox(height: 10),
            Text(it.overview ?? '', maxLines: 4, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge),
            const SizedBox(height: 18),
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
                  EmberButton(label: 'Spin again', icon: Icons.shuffle_rounded, onPressed: _spinReel),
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
            border: Border.all(color: const Color(0x40E4E6D6)),
          ),
          clipBehavior: Clip.antiAlias,
          child: _trailerView != null
              ? Video(controller: _trailerView!, controls: NoVideoControls, fill: Colors.black)
              : Center(
                  child: Text(
                    _trailerLooked ? 'NO TRAILER FOR THIS ONE' : '',
                    style: const TextStyle(fontFamily: Ember.titleFont, fontSize: 24, color: Ember.textMuted),
                  ),
                ),
        );
        if (narrow) {
          // A half-screen tile: details on top, the trailer underneath, scrolling if need be.
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 30),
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
}
