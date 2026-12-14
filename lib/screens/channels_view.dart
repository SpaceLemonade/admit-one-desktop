import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/channels.dart';
import '../app/disk_cache.dart';
import '../app/form_factor.dart';
import '../app/genres.dart';
import '../app/programme.dart';
import '../theme/ember.dart';
import '../widgets/ember_button.dart';
import '../widgets/poster_card.dart';

/// Simulated 24/7 Live TV guide: one wide 16:9 broadcast card per genre showing what's ON AIR
/// right now, live progress bar, remaining time, and Up Next. Clicking a channel tunes straight
/// into the live timestamp and queues the rest of the day's schedule.
class ChannelsView extends StatefulWidget {
  const ChannelsView({super.key, required this.onOpenItem});

  final void Function(BaseItem item) onOpenItem;

  @override
  State<ChannelsView> createState() => _ChannelsViewState();
}

class _ChannelsViewState extends State<ChannelsView> {
  late final JellyfinClient _api = AppScope.of(context).api;
  late final LiveGuide _guide = LiveGuide.forApi(_api);
  late final Future<List<BaseItem>> _genres = _loadGenres();

  final Map<String, List<BaseItem>> _lineups = {};
  final Set<String> _loadedIds = {};
  final Set<String> _queuedIds = {};
  final Queue<BaseItem> _queue = Queue<BaseItem>();
  int _busy = 0;
  Timer? _tickTimer;

  Channel? _channel;
  BaseItem? _lastGenre;
  BaseItem? _lastOn;
  BaseItem? _tuning;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _tickTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _queue.clear();
    super.dispose();
  }

  Future<List<BaseItem>> _loadGenres() async {
    final (views, _) = await _api.fromCache(_api.userViews);
    final (genres, fromCache) = await _api.fromCache(() => loadGenres(_api, views));
    if (fromCache) unawaited(loadGenres(_api, views).then<void>((_) {}, onError: (_) {}));
    return genres;
  }

  void _ensureSchedule(BaseItem genre) {
    if (_loadedIds.contains(genre.id) || _queuedIds.contains(genre.id)) return;
    _queuedIds.add(genre.id);
    _queue.add(genre);
    _pumpSchedules();
  }

  void _pumpSchedules() {
    while (mounted && _busy < 3 && _queue.isNotEmpty) {
      final genre = _queue.removeFirst();
      _busy++;
      unawaited(
        _guide.loadLineup(genre).then(
          (lineup) {
            _busy--;
            if (!mounted) return;
            setState(() {
              _loadedIds.add(genre.id);
              _lineups[genre.id] = lineup;
            });
            _pumpSchedules();
          },
          onError: (_) {
            _busy--;
            if (!mounted) return;
            setState(() {
              _loadedIds.add(genre.id);
              _lineups[genre.id] = const [];
            });
            _pumpSchedules();
          },
        ),
      );
    }
  }

  Future<void> _watch(BaseItem genre, {bool carryOn = false}) async {
    if (_tuning != null) return;
    final lineup = _lineups[genre.id];
    final air = (!carryOn && lineup != null && lineup.isNotEmpty) ? LiveGuide.onAir(lineup) : null;

    setState(() {
      _tuning = genre;
      _problem = null;
    });

    if (air != null) {
      final steps = LiveGuide.stepsFor(air);
      if (steps.isEmpty) {
        if (mounted) {
          setState(() {
            _tuning = null;
            _problem = 'Nothing to play on ${genre.name}.';
          });
        }
        return;
      }
      final nextStart = (air.index + steps.length) % air.lineup.length;
      final feed = LiveLineupFeed(air.lineup, nextStart);
      if (!mounted) return;
      setState(() => _tuning = null);
      final last = await playProgramme(
        context,
        steps,
        more: feed.nextBlock,
        onNowPlaying: (it) => _lastOn = it,
      );
      if (!mounted) return;
      setState(() {
        _channel = null;
        _lastGenre = genre;
        _lastOn = last ?? _lastOn;
      });
      return;
    }

    final channel = carryOn && _channel?.genre.id == genre.id ? _channel! : Channel(_api, genre);
    List<ProgrammeStep> first;
    try {
      final last = _lastOn;
      first = carryOn && last != null ? [FilmStep(last, resume: true, bumper: false)] : await channel.nextBlock();
    } on Object {
      first = const [];
    }
    if (!mounted) return;
    if (first.isEmpty) {
      setState(() {
        _tuning = null;
        _problem = 'Nothing to play on ${genre.name}.';
      });
      return;
    }
    setState(() => _tuning = null);
    final last = await playProgramme(context, first, more: channel.nextBlock, onNowPlaying: (it) => _lastOn = it);
    if (!mounted) return;
    setState(() {
      _channel = channel;
      _lastGenre = genre;
      _lastOn = last ?? _lastOn;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return FutureBuilder<List<BaseItem>>(
      future: _genres,
      builder: (context, snap) {
        final genres = snap.data;
        if (genres == null) {
          return Center(
            child: snap.hasError ? Text("Couldn't load the channels.", style: t.bodyLarge) : CircularProgressIndicator(color: Ember.accent),
          );
        }
        if (genres.isEmpty) {
          return Center(child: Text('No genres on this server, so no channels.', style: t.bodyLarge));
        }

        final lastGenre = _lastGenre ?? _channel?.genre;
        final lastOn = _lastOn;
        return LayoutBuilder(
          builder: (context, box) {
            final side = phoneLayout ? gutter(0) : 48.0;
            final columns = phoneLayout || box.maxWidth < 620 ? 1 : (box.maxWidth < 1040 ? 2 : 3);
            final now = DateTime.now();

            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, phoneLayout ? 14 : 8, side, 14),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          phoneLayout
                              ? 'On air now — pick any channel to tune in live.'
                              : 'On air now — pick any channel to tune in live. Esc leaves.',
                          style: t.bodyLarge?.copyWith(color: Ember.textMuted),
                        ),
                        if (lastGenre != null && lastOn != null) ...[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('Last on ${lastGenre.name}: ${_titleOf(lastOn)}', style: t.titleLarge),
                              EmberButton(
                                label: 'Carry on watching',
                                icon: Icons.play_arrow_rounded,
                                primary: true,
                                autofocus: true,
                                onPressed: () => _watch(lastGenre, carryOn: true),
                              ),
                              EmberButton(
                                label: 'More Info',
                                onPressed: () => widget.onOpenItem(
                                  lastOn.isEpisode && lastOn.seriesId != null
                                      ? BaseItem(id: lastOn.seriesId!, name: lastOn.seriesName ?? '', type: 'Series')
                                      : lastOn,
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (_problem != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(_problem!, style: t.bodyLarge?.copyWith(color: Ember.accent, fontWeight: FontWeight.w700)),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, 4, side, 40),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 18,
                      mainAxisSpacing: 18,
                      childAspectRatio: 16 / 9,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      childCount: genres.length,
                      (context, i) {
                        final g = genres[i];
                        _ensureSchedule(g);
                        final loaded = _loadedIds.contains(g.id);
                        final lineup = _lineups[g.id];
                        final air = (lineup != null && lineup.isNotEmpty) ? LiveGuide.onAir(lineup, now: now) : null;
                        final stillUrl = air == null
                            ? null
                            : (_api.backdropUrl(air.item, maxWidth: 640) ?? _api.posterUrl(air.item, maxHeight: 400));
                        return BroadcastChannelCard(
                          channelNumber: i + 1,
                          genre: g,
                          air: air,
                          loaded: loaded,
                          tuning: _tuning?.id == g.id,
                          imageUrl: stillUrl,
                          autofocus: i == 0 && lastOn == null,
                          onTap: () => _watch(g),
                        );
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  static String _titleOf(BaseItem it) => it.isEpisode ? '${it.seriesName ?? ''} ${it.episodeCode ?? ''}'.trim() : it.name;
}

/// Wide 16:9 broadcast channel card with `CH XX · GENRE`, red `● LIVE` pill, currently airing
/// backdrop & title, remaining time, live progress bar, and Up Next line.
class BroadcastChannelCard extends StatefulWidget {
  const BroadcastChannelCard({
    super.key,
    required this.channelNumber,
    required this.genre,
    required this.air,
    required this.loaded,
    required this.tuning,
    required this.imageUrl,
    required this.onTap,
    this.autofocus = false,
  });

  final int channelNumber;
  final BaseItem genre;
  final LiveSlot? air;
  final bool loaded;
  final bool tuning;
  final Uri? imageUrl;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  State<BroadcastChannelCard> createState() => _BroadcastChannelCardState();
}

class _BroadcastChannelCardState extends State<BroadcastChannelCard> {
  bool _focused = false;
  bool _byMouse = false;
  final _node = FocusNode();

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final air = widget.air;
    final chLabel = 'CH ${widget.channelNumber.toString().padLeft(2, '0')} · ${widget.genre.name.toUpperCase()}';
    final nowTitle = widget.tuning ? 'Tuning in…' : (air?.item.name ?? widget.genre.name);
    final metaText = widget.tuning
        ? 'Tuning in…'
        : air != null
        ? '${air.item.productionYear != null ? '${air.item.productionYear}  ·  ' : ''}${air.leftText}'
        : (widget.loaded ? 'Series channel · Ready to play' : 'Tuning…');
    final nextText = (air != null && air.nextItem.id != air.item.id)
        ? 'Up next ${air.nextAtText} · ${air.nextItem.name}'
        : '';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (_node.hasFocus) return;
        _byMouse = true;
        _node.requestFocus();
      },
      child: Focus(
        focusNode: _node,
        autofocus: widget.autofocus && !phoneLayout,
        onFocusChange: (f) {
          setState(() => _focused = f);
          if (f && !_byMouse) {
            Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
          }
          _byMouse = false;
        },
        onKeyEvent: (node, e) {
          if (e is KeyDownEvent && (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter || e.logicalKey == LogicalKeyboardKey.space)) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: () {
            if (!phoneLayout) _node.requestFocus();
            widget.onTap();
          },
          child: AnimatedScale(
            scale: _focused ? 1.04 : 1,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              decoration: BoxDecoration(
                color: Ember.raised,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _focused ? Ember.white : Colors.white.withValues(alpha: 0.12),
                  width: _focused ? 2.5 : 1.2,
                ),
                boxShadow: [
                  if (_focused) BoxShadow(color: Ember.accent.withValues(alpha: 0.45), blurRadius: 24, offset: const Offset(0, 6)),
                  BoxShadow(color: Colors.black.withValues(alpha: _focused ? 0.65 : 0.38), blurRadius: _focused ? 22 : 12, offset: Offset(0, _focused ? 8 : 4)),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (widget.imageUrl != null)
                    Opacity(
                      opacity: 0.88,
                      child: Image(
                        image: cachedImage(widget.imageUrl.toString()),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: FittedLabel(widget.genre.name.toUpperCase()),
                          ),
                        ),
                      ),
                    )
                  else
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: FittedLabel(widget.genre.name.toUpperCase()),
                      ),
                    ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x8C0A0A0E), Color(0x2E0A0A0E), Color(0xE00A0A0E), Color(0xF50A0A0E)],
                        stops: [0, 0.38, 0.85, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 12,
                    right: 12,
                    top: 12,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: const Color(0xEB0A0A0E),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(width: 3.5, height: 14, color: Ember.accent),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: Text(
                                    chLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: Ember.textFont,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.9,
                                      color: Ember.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFD92D20),
                            borderRadius: BorderRadius.circular(6),
                            boxShadow: const [BoxShadow(color: Color(0x99D92D20), blurRadius: 8)],
                          ),
                          child: const Text(
                            '● LIVE',
                            style: TextStyle(
                              fontFamily: Ember.textFont,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.9,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 14,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          nowTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: Ember.textFont,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            height: 1.15,
                            color: Ember.white,
                            shadows: [Shadow(color: Color(0xBF000000), blurRadius: 8)],
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          metaText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: Ember.textFont,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Ember.accent,
                          ),
                        ),
                        if (nextText.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            nextText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: Ember.textFont,
                              fontSize: 12,
                              color: Ember.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: SizedBox(
                      height: 5,
                      child: LinearProgressIndicator(
                        value: math.min(1.0, math.max(0.0, (air?.pct ?? 0.0) / 100.0)),
                        minHeight: 5,
                        backgroundColor: Colors.white.withValues(alpha: 0.18),
                        color: Ember.accent,
                      ),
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
