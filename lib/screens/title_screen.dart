import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/disk_cache.dart';
import '../app/form_factor.dart';
import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/transitions.dart';
import '../app/playback.dart';
import '../app/trailers.dart';
import '../theme/ember.dart';
import '../utils/stream_quality.dart';
import '../widgets/baked_gradient.dart';
import '../widgets/ember_button.dart';
import '../widgets/media_row.dart';
import '../widgets/seerr_modal.dart';
import '../widgets/seerr_shelf.dart';
import '../widgets/top_bar.dart';

/// Starts playback of an item and completes when the player closes; [playItem] unless a test replaces it.
typedef PlayFunction = Future<void> Function(BuildContext context, BaseItem item, {bool fromStart});

/// The title page for a film, show or episode: artwork across the window, the details in one
/// column on the left, Play first. Shows list their seasons and episodes underneath, then
/// "More like this". A person (from search) shows their portrait, biography and what they appear
/// in. Arrows move, Enter activates, Esc goes back.
class TitleScreen extends StatefulWidget {
  const TitleScreen(this.item, {super.key, this.play = playItem, this.trailer = playTrailer});

  /// What the caller already has (from a row or grid); the full details are loaded on top.
  final BaseItem item;
  final PlayFunction play;

  /// Plays the item's trailer (online first, the server's file as a fallback); [playTrailer] unless a test replaces it.
  final Future<void> Function(BuildContext context, BaseItem item) trailer;

  @override
  State<TitleScreen> createState() => _TitleScreenState();
}

class _TitleScreenState extends State<TitleScreen> {
  static const _itemFields = ['MediaSources', 'MediaStreams', 'Overview', 'Genres', 'RemoteTrailers', 'Chapters', 'ProviderIds'];

  late BaseItem _item = widget.item;
  JellyfinClient? _api;
  List<BaseItem> _trailers = const [];
  List<BaseItem> _seasons = const [];
  List<BaseItem> _episodes = const [];
  List<SeerrItem> _seerrSimilar = const [];
  String? _seasonId;
  BaseItem? _nextEpisode;
  bool _starting = false;
  String? _error;
  final _playFocus = FocusNode();
  final _seasonChip = GlobalKey();

  JellyfinClient get api => _api!;
  bool get _isSeries => _item.isSeries;
  bool get _isPerson => _item.type == 'Person';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_api == null) {
      _api = AppScope.of(context).api;
      _load();
    }
  }

  @override
  void dispose() {
    _playFocus.dispose();
    super.dispose();
  }

  /// A part that fails to load leaves its section out; only the item itself is essential.
  Future<T> _or<T>(Future<T> f, T fallback) => f.catchError((Object _) => fallback);

  Future<void> _load() async {
    final id = widget.item.id;
    try {
      final item = await api.item(id, fields: _itemFields);
      if (!mounted) return;
      await afterPageTransition(context); // details land after the slide, not in the middle of it
      if (!mounted) return;
      perfMark('title details shown');
      setState(() {
        _item = item;
        _error = null;
      });
      if (!_isPerson) unawaited(_loadSeerrSimilar(item));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e is JellyfinException && e.statusCode == 0 ? "Can't reach the server." : "Couldn't load the details.");
    }
    final extras = await Future.wait([
      _or(_isPerson ? Future.value(const <BaseItem>[]) : api.localTrailers(id), const <BaseItem>[]),
      if (_isSeries) _or(api.seasons(id, fields: const []), const <BaseItem>[]),
    ]);
    if (!mounted) return;
    setState(() {
      _trailers = extras[0];
      if (_isSeries) _seasons = extras[1];
    });
    if (_isSeries) await _loadShowProgress(pickSeason: true);
  }

  Future<void> _loadSeerrSimilar(BaseItem item) async {
    final tmdbStr = item.providerIds['Tmdb'] ?? item.providerIds['tmdb'];
    final tmdbId = tmdbStr == null ? null : int.tryParse(tmdbStr);
    if (tmdbId == null) return;
    try {
      final seerr = SeerrClient.forApi(api);
      if (!await seerr.init()) return;
      final list = await seerr.recommendations(item.isSeries ? 'tv' : 'movie', tmdbId);
      if (!mounted || list.isEmpty) return;
      setState(() => _seerrSimilar = list);
    } on Object {
      // Seerr unconfigured or unreachable: skip quietly.
    }
  }

  /// For a show: which episode Play starts, and the episodes of the season on screen.
  Future<void> _loadShowProgress({bool pickSeason = false}) async {
    const none = ItemsResult(items: [], totalRecordCount: 0);
    // an episode stopped partway comes first; otherwise the one after the last watched
    final next = (await _or(api.resume(parentId: _item.id, limit: 1), none)).items.where((e) => e.isEpisode).firstOrNull ?? (await _or(api.nextUp(seriesId: _item.id, limit: 1), none)).items.firstOrNull;
    if (!mounted) return;
    setState(() => _nextEpisode = next);
    if (pickSeason || _seasonId == null) {
      final season = _seasons.where((s) => s.id == next?.seasonId).firstOrNull ?? _seasons.where((s) => (s.indexNumber ?? 0) > 0).firstOrNull ?? _seasons.firstOrNull;
      if (season != null) await _showSeason(season.id);
    } else {
      await _showSeason(_seasonId!);
    }
  }

  Future<void> _showSeason(String seasonId) async {
    setState(() => _seasonId = seasonId);
    // with many seasons the chosen one can be off to the side: bring it into view
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _seasonChip.currentContext;
      final box = chip?.findRenderObject();
      // only the row of seasons moves: the page itself stays where the viewer has it
      if (chip != null && box != null) Scrollable.of(chip).position.ensureVisible(box, alignment: 0.5, duration: const Duration(milliseconds: 200), alignmentPolicy: ScrollPositionAlignmentPolicy.explicit);
    });
    final episodes = await _or(api.episodes(_item.id, seasonId: seasonId, fields: const ['Overview']), const <BaseItem>[]);
    if (!mounted || _seasonId != seasonId) return;
    setState(() => _episodes = episodes);
  }

  /// After the player closes, or a watched/favourite toggle: read the new state.
  Future<void> _refresh() async {
    final item = await _or<BaseItem?>(api.item(_item.id, fields: _itemFields), null);
    if (!mounted) return;
    if (item != null) setState(() => _item = item);
    if (_isSeries) await _loadShowProgress();
  }

  // -----------------------------------------------------------------------------------------------
  // actions

  Future<void> _play(BaseItem? target, {bool fromStart = false}) async {
    if (_starting) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      // a show plays its next episode, or its very first one when nothing has been watched
      target ??= _nextEpisode ?? (await api.episodes(_item.id, fields: const [])).firstOrNull;
      if (target == null) throw StateError('nothing to play');
      if (!mounted) return;
      await widget.play(context, target, fromStart: fromStart);
      if (mounted) {
        setState(() => _starting = false);
        await _refresh();
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e is JellyfinException && e.statusCode == 0 ? "Can't reach the server." : "Couldn't start playback.");
    } finally {
      if (mounted && _starting) setState(() => _starting = false);
    }
  }

  Future<void> _toggle(Future<void> Function() change) async {
    try {
      await change();
    } on Object {
      if (mounted) setState(() => _error = "Couldn't save that change.");
    }
    await _refresh();
  }

  // -----------------------------------------------------------------------------------------------
  // layout

  static String _runtime(Duration d) => d.inHours > 0 ? '${d.inHours}h ${d.inMinutes % 60}m' : '${d.inMinutes}m';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    final maxBackdropW = backdropPixels(context);
    final backdrop = api.backdropUrl(_item, maxWidth: maxBackdropW);
    final logo = api.logoUrl(_item, maxWidth: 900);
    final side = phoneLayout ? gutter(0) : (size.width < 900 ? 28.0 : 64.0);
    final data = _item.userData;
    final resumable = !_isSeries && (data?.playbackPositionTicks ?? 0) > 0;
    final playTarget = _isSeries ? _nextEpisode : _item;
    final playLabel = _isSeries
        ? (_nextEpisode == null ? 'Play' : '${(_nextEpisode!.userData?.playbackPositionTicks ?? 0) > 0 ? 'Resume' : 'Play'} ${_nextEpisode!.episodeCode ?? ''}'.trim())
        : (resumable ? 'Resume' : 'Play');
    final remaining = resumable && _item.runTime != null ? _item.runTime! - data!.position : null;
    final played = data?.played ?? false;
    final favourite = data?.isFavorite ?? false;
    final quality = StreamQualityInfo.fromItem(_item);
    final qualityLabel = quality.detailLabel;
    final audio = _item.mediaStreams.where((s) => s.isAudio).fold<int>(0, (m, s) => (s.channels ?? 0) > m ? s.channels! : m);
    final meta = <String>[
      if (_item.productionYear != null) '${_item.productionYear}',
      if (_item.runTime != null && !_isSeries) _runtime(_item.runTime!),
      if (_isSeries && _seasons.isNotEmpty) '${_seasons.where((s) => (s.indexNumber ?? 1) > 0).length} season${_seasons.where((s) => (s.indexNumber ?? 1) > 0).length == 1 ? '' : 's'}',
    ];

    final phone = phoneLayout;
    final details = <Widget>[
      if (_item.isEpisode && _item.seriesName != null) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('${_item.seriesName}${_item.episodeCode == null ? '' : '  ·  ${_item.episodeCode}'}', style: t.titleLarge!.copyWith(color: Ember.accent))),
      if (_isPerson && _item.hasPrimaryImage)
        Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image(image: cachedImage(api.posterUrl(_item, maxHeight: 440).toString()), height: 220, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink())),
        ),
      if (logo != null)
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: phone ? 96 : 170, maxWidth: phone ? 300 : 480),
          child: Image(image: cachedImage(logo.toString()), fit: BoxFit.contain, alignment: Alignment.centerLeft, semanticLabel: _item.name, errorBuilder: (_, _, _) => Text(_item.name.toUpperCase(), style: t.displayLarge)),
        )
      else
        Text(_item.name.toUpperCase(), style: t.displayLarge!.copyWith(fontSize: phone ? 46 : null), maxLines: 3, overflow: TextOverflow.ellipsis),
      const SizedBox(height: 18),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (meta.isNotEmpty) Text(meta.join('   ·   '), style: t.bodyLarge!.copyWith(color: Ember.white, fontWeight: FontWeight.w700)),
          if (_item.communityRating != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.star_rounded, size: 18, color: Ember.accent),
                const SizedBox(width: 3),
                Text(_item.communityRating!.toStringAsFixed(1), style: t.bodyLarge!.copyWith(color: Ember.white, fontWeight: FontWeight.w700)),
              ],
            ),
          if (_item.officialRating != null) _MetaChip(label: _item.officialRating!, textStyle: t.bodyMedium!),
          if (qualityLabel.isNotEmpty) _MetaChip(label: qualityLabel, highlighted: quality.is4K, textStyle: t.bodyMedium!),
          if (audio >= 6) _MetaChip(label: audio == 8 ? '7.1' : '5.1', textStyle: t.bodyMedium!),
        ],
      ),
      if (_item.genres.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_item.genres.take(4).join('  ·  '), style: t.bodyMedium!.copyWith(color: Ember.textMuted))),
      const SizedBox(height: 22),
      if (!_isPerson)
      Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // (on a phone Play takes the whole width, and the rest sit in a row under it)
          if (phone)
            SizedBox(width: double.infinity, child: EmberButton(label: playLabel, icon: Icons.play_arrow_rounded, primary: true, busy: _starting, onPressed: () => _play(playTarget)))
          else
            EmberButton(label: playLabel, icon: Icons.play_arrow_rounded, primary: true, autofocus: true, focusNode: _playFocus, busy: _starting, onPressed: () => _play(playTarget)),
          if (resumable) EmberButton(label: 'Start over', icon: Icons.replay_rounded, onPressed: () => _play(_item, fromStart: true)),
          if (_item.remoteTrailers.isNotEmpty || _trailers.isNotEmpty) EmberButton(label: 'Trailer', icon: Icons.movie_outlined, onPressed: () => widget.trailer(context, _item)),
          EmberButton(icon: played ? Icons.check_circle_rounded : Icons.check_rounded, tooltip: played ? 'Mark as not watched' : 'Mark as watched', onPressed: () => _toggle(() => played ? api.markUnplayed(_item.id) : api.markPlayed(_item.id))),
          EmberButton(icon: favourite ? Icons.favorite_rounded : Icons.favorite_border_rounded, tooltip: favourite ? 'Remove from favourites' : 'Add to favourites', onPressed: () => _toggle(() => api.setFavorite(_item.id, !favourite))),
        ],
      ),
      if (remaining != null && remaining > Duration.zero) ...[
        const SizedBox(height: 14),
        Row(
          children: [
            SizedBox(width: 220, child: _Progress((data?.playedPercentage ?? 0) / 100)),
            const SizedBox(width: 12),
            Text('${_runtime(remaining)} left', style: t.bodyMedium!.copyWith(color: Ember.textMuted)),
          ],
        ),
      ],
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(_error!, style: t.bodyMedium!.copyWith(color: Ember.accent, fontWeight: FontWeight.w700))),
      if (_item.overview?.isNotEmpty ?? false) ...[
        const SizedBox(height: 22),
        Text(_item.overview!, style: t.bodyLarge, maxLines: 7, overflow: TextOverflow.ellipsis),
      ],
    ];
    final below = <Widget>[
      if (_isSeries && _seasons.isNotEmpty) ...[
        const SizedBox(height: 44),
        if (_seasons.length > 1)
          SizedBox(
            height: 52,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: side - 5, vertical: 3),
              child: Row(
                children: [
                  for (final season in _seasons)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: _SeasonChip(key: season.id == _seasonId ? _seasonChip : null, label: season.name, selected: season.id == _seasonId, onPressed: () => _showSeason(season.id)),
                    ),
                ],
              ),
            ),
          )
        else
          Padding(padding: EdgeInsets.symmetric(horizontal: side), child: Text(_seasons.single.name, style: t.titleLarge)),
        const SizedBox(height: 10),
        for (final e in _episodes)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: side - 12, vertical: 2),
            child: Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 980), child: _EpisodeTile(episode: e, thumb: api.posterUrl(e, maxWidth: 400)?.toString(), upNext: e.id == _nextEpisode?.id, runtime: e.runTime == null ? null : _runtime(e.runTime!), onPressed: () => _play(e)))),
          ),
      ],
      const SizedBox(height: 36),
      MediaRow(
        key: ValueKey('related-${_item.id}'),
        title: _isPerson ? 'Appears in' : 'More like this',
        autofocusFirst: _isPerson,
        load: () => _isPerson
            ? api.items(personIds: [_item.id], includeItemTypes: const ['Movie', 'Series'], recursive: true, sortBy: const [SortBy.premiereDate], descending: true, limit: 60, fields: const []).then((r) => r.items)
            : api.similar(_item.id, limit: 14, fields: const []),
        onOpen: (item) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TitleScreen(item, play: widget.play, trailer: widget.trailer))),
      ),
      if (_seerrSimilar.isNotEmpty) ...[
        const SizedBox(height: 16),
        SeerrShelf(
          key: ValueKey('seerr-similar-${_item.id}'),
          title: 'Discover similar · Request via Seerr',
          items: _seerrSimilar,
          onPick: (it) => showSeerrRequestDialog(
            context,
            seerr: SeerrClient.forApi(api),
            item: it,
            onRequested: (_) {
              if (mounted) setState(() {});
            },
            onOpenLibrary: (libItem) => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => TitleScreen(libItem, play: widget.play, trailer: widget.trailer)),
            ),
          ),
        ),
      ],
    ];

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.backspace): () => Navigator.of(context).maybePop(),
      },
      child: Scaffold(
        body: phone
            // a phone: the artwork across the top of the page, everything else in one column under it
            ? ListView(
                padding: const EdgeInsets.only(bottom: 32),
                children: [
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (backdrop != null) Image(image: cachedImage(backdrop.toString(), maxWidth: maxBackdropW), fit: BoxFit.cover, alignment: Alignment.topCenter, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink()),
                        BakedGradient(vertical: true, colors: [Ember.ground.withValues(alpha: 0), Ember.ground.withValues(alpha: 0), Ember.ground], stops: [0, 0.5, 1]),
                      ],
                    ),
                  ),
                  Padding(padding: EdgeInsets.symmetric(horizontal: side), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: details)),
                  ...below,
                ],
              )
            : Stack(
          fit: StackFit.expand,
          children: [
            // artwork, vivid (no tint or blur), anchored top right; fades into the ground on the left and bottom
            if (backdrop != null)
              Align(
                alignment: Alignment.topRight,
                child: SizedBox(
                  width: size.width * 0.78,
                  height: size.height * 0.86,
                  child: RepaintBoundary(
                    child: Image(image: cachedImage(backdrop.toString(), maxWidth: maxBackdropW), fit: BoxFit.cover, alignment: Alignment.topCenter, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink(), frameBuilder: (_, child, frame, sync) => AnimatedOpacity(opacity: frame == null && !sync ? 0 : 1, duration: const Duration(milliseconds: 350), child: child)),
                  ),
                ),
              ),
            // (BakedGradient, not LinearGradient: see its note; these two cost ~60 ms a frame as gradients)
            BakedGradient(colors: [Ember.ground, Ember.ground, Ember.ground.withValues(alpha: 0.6), Ember.ground.withValues(alpha: 0)], stops: [0, 0.22, 0.48, 0.8]),
            BakedGradient(vertical: true, colors: [Ember.ground.withValues(alpha: 0), Ember.ground.withValues(alpha: 0), Ember.ground], stops: [0, 0.5, 0.86]),
            FocusTraversalGroup(
              child: ListView(
                // under the app's fixed top bar the page needs far less room above the title
                padding: EdgeInsets.fromLTRB(0, TopBarHost.isHosting(context) ? 28 : (size.height < 760 ? 48 : 96), 0, 56),
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 620),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: details),
                      ),
                    ),
                  ),
                  ...below,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress(this.fraction);
  final double fraction;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(value: fraction.clamp(0, 1), minHeight: 4, color: Ember.accent, backgroundColor: Ember.line),
      );
}

/// Shared focus/hover/activate plumbing for the tiles below.
class _Pressable extends StatefulWidget {
  const _Pressable({required this.onPressed, required this.builder});
  final VoidCallback onPressed;
  final Widget Function(BuildContext context, bool focused, bool hovered) builder;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _focused = false, _hovered = false;

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        shortcuts: const {SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.space): ActivateIntent()},
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed())},
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        child: GestureDetector(onTap: widget.onPressed, behavior: HitTestBehavior.opaque, child: widget.builder(context, _focused, _hovered)),
      );
}

class _SeasonChip extends StatelessWidget {
  const _SeasonChip({super.key, required this.label, required this.selected, required this.onPressed});
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => _Pressable(
        onPressed: onPressed,
        builder: (context, focused, hovered) {
          final lit = focused || hovered;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: lit ? Ember.white : (selected ? Ember.accent : Ember.raised), borderRadius: BorderRadius.circular(23)),
            child: Text(label, style: Theme.of(context).textTheme.labelLarge!.copyWith(color: lit ? Ember.groundDeep : (selected ? Ember.onAccent : Ember.white))),
          );
        },
      );
}

class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({required this.episode, required this.onPressed, this.thumb, this.runtime, this.upNext = false});
  final BaseItem episode;
  final String? thumb;
  final String? runtime;
  final bool upNext;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final data = episode.userData;
    final progress = (data?.playedPercentage ?? 0) / 100;
    return RepaintBoundary(
      child: _Pressable(
      onPressed: onPressed,
      builder: (context, focused, hovered) {
        final strong = focused ? Ember.groundDeep : Ember.white;
        final soft = focused ? Ember.groundDeep.withValues(alpha: 0.75) : Ember.textMuted;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: focused ? Ember.white : (hovered ? Ember.raised : Colors.transparent), borderRadius: BorderRadius.circular(12)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: phoneLayout ? 128 : 192,
                  height: phoneLayout ? 72 : 108,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: Ember.groundDeep),
                      if (thumb != null) Image(image: cachedImage(thumb!), fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
                      if (data?.played ?? false) Align(alignment: Alignment.topRight, child: Padding(padding: EdgeInsets.all(6), child: Icon(Icons.check_circle_rounded, size: 20, color: Ember.accent))),
                      if (progress > 0 && !(data?.played ?? false)) Align(alignment: Alignment.bottomCenter, child: _Progress(progress)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Flexible(child: Text('${episode.indexNumber == null ? '' : '${episode.indexNumber}.  '}${episode.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleLarge!.copyWith(fontSize: phoneLayout ? 15 : 18, color: strong))),
                        if (upNext) Padding(padding: const EdgeInsets.only(left: 10), child: Text('UP NEXT', style: t.bodyMedium!.copyWith(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1, color: focused ? Ember.groundDeep : Ember.accent))),
                      ],
                    ),
                    if (runtime != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(runtime!, style: t.bodyMedium!.copyWith(color: soft))),
                    if (episode.overview?.isNotEmpty ?? false) Padding(padding: const EdgeInsets.only(top: 6), child: Text(episode.overview!, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyMedium!.copyWith(color: soft))),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.label, required this.textStyle, this.highlighted = false});

  final String label;
  final TextStyle textStyle;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: highlighted ? 8 : 7, vertical: 2),
      decoration: BoxDecoration(
        color: highlighted ? Ember.accent.withValues(alpha: 0.14) : null,
        border: Border.all(color: highlighted ? Ember.accent.withValues(alpha: 0.65) : Ember.textMuted),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: textStyle.copyWith(
          color: highlighted ? Ember.accent : Ember.text,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
      ),
    );
  }
}
