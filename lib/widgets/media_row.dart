import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/disk_cache.dart';
import '../app/transitions.dart';
import '../app/form_factor.dart';
import '../theme/ember.dart';
import 'poster_card.dart';
import 'swipe_back.dart';

/// A titled, horizontally scrolling row of cards. Loads its items when first built (so rows far
/// down the page cost nothing until reached) and shows a quiet placeholder meanwhile.
class MediaRow extends StatefulWidget {
  const MediaRow({
    super.key,
    required this.title,
    required this.load,
    required this.onOpen,
    this.wide = false,
    this.height = 210,
    this.showProgress = false,
    this.hideWhenEmpty = true,
    this.onFocusItem,
    this.autofocusFirst = false,
    this.horizontalPadding = 42,
    this.refresh = RowRefresh.visible,
    this.more,
    this.reloadOn,
  });

  final String title;
  final Future<List<BaseItem>> Function() load;
  final void Function(BaseItem item) onOpen;
  final bool wide;
  final double height;
  final bool showProgress;
  final bool hideWhenEmpty;
  final void Function(BaseItem item)? onFocusItem;
  final bool autofocusFirst;

  /// Left/right inset of the row's cards; the heading sits 12 px further in (over the card artwork).
  final double horizontalPadding;

  /// What to do with the fresh list when the row was first shown from the saved copy.
  final RowRefresh refresh;

  /// The next titles of a row that goes on (a whole genre), fetched as the row is scrolled near its
  /// end; empty when there are no more. Null for a row that is just what [load] gives.
  final Future<List<BaseItem>> Function()? more;

  /// Fetch the list again whenever this reports something (the row may appear, change or go).
  final Stream<Object?>? reloadOn;

  @override
  State<MediaRow> createState() => _MediaRowState();
}

class _MediaRowState extends State<MediaRow> with AutomaticKeepAliveClientMixin {
  List<BaseItem>? _shown;
  bool _started = false;
  StreamSubscription<Object?>? _reloads;
  int _generation = 0; // a reload outdates any fetch still on its way
  final _scroll = ScrollController();
  bool _fetchingMore = false;
  bool _noMore = false;

  @override
  void initState() {
    super.initState();
    _reloads = widget.reloadOn?.listen((_) => _reload());
    _scroll.addListener(_nearEnd);
  }

  @override
  void dispose() {
    _reloads?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Within a few cards of the end of what is loaded: fetch the next titles, so they are there
  /// before the row is scrolled to them. A row not laid out yet (kept alive off screen, or behind
  /// another page) has no extent to measure: its first layout calls this again.
  void _nearEnd() {
    if (widget.more == null || _noMore || _fetchingMore || !_scroll.hasClients) return;
    final p = _scroll.position;
    if (!p.hasContentDimensions) return;
    if (p.extentAfter < p.viewportDimension) _loadMore();
  }

  /// After each change of what is shown: a row that does not yet fill its width asks for more too.
  void _checkAfterLayout() {
    if (widget.more == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nearEnd();
    });
  }

  Future<void> _loadMore() async {
    final more = widget.more;
    final shown = _shown;
    if (more == null || shown == null || _fetchingMore || _noMore) return;
    _fetchingMore = true;
    final mine = _generation;
    try {
      final page = await more();
      if (!mounted || mine != _generation) return;
      final have = {for (final it in _shown ?? const <BaseItem>[]) it.id};
      final fresh = [for (final it in page) if (have.add(it.id)) it];
      if (page.isEmpty) {
        _noMore = true;
      } else {
        setState(() => _shown = [...?_shown, ...fresh]);
        _checkAfterLayout();
      }
    } catch (_) {
      // the server is away: the next scroll towards the end tries again
    } finally {
      _fetchingMore = false;
    }
  }

  Future<void> _reload() async {
    final mine = ++_generation;
    try {
      final fresh = await widget.load();
      if (mounted && mine == _generation) setState(() => _shown = fresh);
    } catch (_) {
      // keep what is shown; the next change or visit tries again
    }
  }

  static bool _sameItems(List<BaseItem>? a, List<BaseItem> b) {
    if (a == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i], y = b[i];
      if (x.id != y.id ||
          x.name != y.name ||
          x.userData?.played != y.userData?.played ||
          x.userData?.isFavorite != y.userData?.isFavorite ||
          x.userData?.playbackPositionTicks != y.userData?.playbackPositionTicks ||
          x.userData?.playedPercentage != y.userData?.playedPercentage) {
        return false;
      }
    }
    return true;
  }

  /// Show the list saved from last time at once (so the app opens with its rows already filled),
  /// then fetch the current one: it replaces what is shown, or is only saved for next time, as
  /// [MediaRow.refresh] says. Without a saved copy this is a plain fetch.
  Future<void> _start() async {
    final api = AppScope.of(context).api;
    final settled = afterPageTransition(context); // don't add artwork while the page is sliding in
    final mine = _generation;
    try {
      final (saved, fromCache) = await api.fromCache(widget.load);
      await settled;
      if (!mounted || mine != _generation) return;
      perfMark('row shown: ${widget.title} (${saved.length})');
      setState(() => _shown = saved);
      _checkAfterLayout();
      // Development aid: ADMITONE_TIMING=1 prints when each row first has something to show.
      if (Platform.environment['ADMITONE_TIMING'] == '1') {
        // ignore: avoid_print
        print(
          'ROW ${sinceStart.elapsedMilliseconds} ms: ${widget.title} (${fromCache ? 'saved copy' : 'from the server'}, ${saved.length} items)',
        );
      }
      if (!fromCache) return; // that was already the current list
      final fresh = await widget.load();
      if (mounted && mine == _generation && widget.refresh == RowRefresh.visible && !_sameItems(_shown, fresh)) {
        setState(() => _shown = fresh);
      }
    } catch (_) {
      if (mounted && _shown == null) setState(() => _shown = const []);
    }
  }

  /// Keep a row's items and sideways position when it scrolls off the page, so coming back to it
  /// (or returning from a title) finds it as it was, and shuffled rows don't reshuffle.
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final api = AppScope.of(context).api;
    // A phone shows smaller cards, posters without captions and wide cards always with theirs.
    final phone = phoneLayout;
    final height = phone ? (widget.height * 0.76).roundToDouble() : widget.height;
    final captions = !phone ? CaptionMode.focused : (widget.wide ? CaptionMode.always : CaptionMode.never);
    final inset = phone ? gutter(0) - 6 : widget.horizontalPadding; // (each card has 6 px of its own)
    if (!_started) {
      _started = true;
      _start();
    }
    return Builder(
      builder: (context) {
        final items = _shown;
        if (items != null && items.isEmpty && widget.hideWhenEmpty) return const SizedBox.shrink();
        // the whole band, heading and margins included, belongs to the row for trackpad swipes
        return RepaintBoundary(
          child: SwipeBack.rowArea(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(phone ? gutter(0) : widget.horizontalPadding + 12, 0, phone ? gutter(0) : 48, 2),
                    child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge!.copyWith(fontSize: phone ? 18 : null)),
                  ),
                  SizedBox(
                    height: height + 12 + (captions == CaptionMode.never ? 0 : 44),
                    child: items == null
                        ? const SizedBox.shrink()
                        : FocusTraversalGroup(
                            policy: ReadingOrderTraversalPolicy(),
                            child: NotificationListener<ScrollMetricsNotification>(
                              // the row's size is now known, or changed: it may be short of its end
                              onNotification: (n) {
                                if (n.depth == 0) _nearEnd();
                                return false;
                              },
                              child: ListView.builder(
                                controller: _scroll,
                                scrollDirection: Axis.horizontal,
                                padding: EdgeInsets.symmetric(horizontal: inset),
                                itemCount: items.length,
                                itemBuilder: (context, i) {
                                  final it = items[i];
                                  final caption = it.isEpisode ? (it.seriesName ?? it.name) : it.name;
                                  final sub = it.isEpisode
                                      ? '${it.episodeCode ?? ''}  ${it.name}'.trim()
                                      : (it.officialRating ?? (it.productionYear?.toString() ?? ''));
                                  final pct = widget.showProgress ? it.userData?.playedPercentage : null;
                                  return PosterCard(
                                    item: it,
                                    wide: widget.wide,
                                    height: height,
                                    captionMode: captions,
                                    autofocus: widget.autofocusFirst && i == 0,
                                    imageUrl: widget.wide
                                        ? (api.backdropUrl(it, maxWidth: artPixels(context, height * 16 / 9)) ??
                                              api.posterUrl(it, maxHeight: artPixels(context, height)))
                                        : api.posterUrl(it, maxHeight: artPixels(context, height)),
                                    progress: pct == null ? null : pct / 100,
                                    caption: caption,
                                    subcaption: sub,
                                    onOpen: () => widget.onOpen(it),
                                    onFocus: widget.onFocusItem == null ? null : () => widget.onFocusItem!(it),
                                  );
                                },
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// How a row treats the current list when it opened from the saved one.
enum RowRefresh {
  /// Swap it in as soon as it arrives (Continue Watching, Recently Added: these must be right).
  visible,

  /// Keep showing the saved list and use the new one next time (shuffled rows, which would
  /// otherwise visibly rearrange themselves a moment after opening).
  nextTime,
}

/// Grey text used while something loads or when a row has nothing to say.
class Muted extends StatelessWidget {
  const Muted(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: TextStyle(color: Ember.textMuted));
}
