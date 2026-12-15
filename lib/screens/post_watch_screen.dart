import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/disk_cache.dart';
import '../app/form_factor.dart';
import '../theme/ember.dart';
import '../widgets/baked_gradient.dart';
import '../widgets/drive_gauge.dart';
import '../widgets/ember_button.dart';
import '../widgets/seerr_modal.dart';
import '../widgets/seerr_shelf.dart';
import '../widgets/top_bar.dart';
import 'explore_screen.dart';
import 'title_screen.dart';

/// Post-Watch Recommendations: shown after a movie or the last episode of a series finishes
/// naturally, offering similar titles from Seerr/TMDB for 1-click Request & Add alongside the
/// live Media Drive gauge.
class PostWatchScreen extends StatefulWidget {
  const PostWatchScreen({
    super.key,
    required this.title,
    required this.mediaType,
    required this.tmdbId,
    this.backdropUrl,
    this.seerr,
  });

  final String title;
  final String mediaType; // 'movie' | 'tv'
  final int tmdbId;
  final String? backdropUrl;
  final SeerrClient? seerr;

  @override
  State<PostWatchScreen> createState() => _PostWatchScreenState();
}

class _PostWatchScreenState extends State<PostWatchScreen> {
  SeerrClient? _seerr;
  DriveStorage? _drive;
  bool _loadingDrive = true;
  bool _loading = true;
  bool _failed = false;
  List<SeerrItem> _items = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seerr == null) {
      _seerr = widget.seerr ?? SeerrClient.forApi(AppScope.of(context).api);
      unawaited(_load());
    }
  }

  Future<void> _loadDrive({bool force = false}) async {
    final seerr = _seerr;
    if (seerr == null) return;
    final drive = await seerr.storage(seerr.api, force: force);
    if (!mounted) return;
    setState(() {
      _drive = drive;
      _loadingDrive = false;
    });
  }

  Future<void> _load() async {
    final seerr = _seerr!;
    unawaited(_loadDrive(force: true));
    try {
      final list = await seerr.recommendations(widget.mediaType, widget.tmdbId);
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
        _failed = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _openExplore() {
    final onSelect = TopBarHost.selectOf(context);
    if (onSelect != null) {
      onSelect(TopBarItem.explore);
      return;
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'tab:explore'),
        builder: (_) => ExploreScreen(
          seerrClient: _seerr,
          onOpenItem: (it) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TitleScreen(it))),
          onTopBar: (tab) => TopBarHost.selectOf(context)?.call(tab),
        ),
      ),
    );
  }

  void _openDialog(SeerrItem it) {
    final seerr = _seerr;
    if (seerr == null) return;
    showSeerrRequestDialog(
      context,
      seerr: seerr,
      item: it,
      initialDrive: _drive,
      onRequested: (_) {
        if (!mounted) return;
        setState(() {});
        unawaited(_loadDrive(force: true));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final phone = phoneLayout;
    final side = gutter(54);
    final shelfTitle = _failed
        ? "Couldn't reach Seerr for suggestions right now."
        : _items.isEmpty
        ? 'No similar suggestions found for this title.'
        : (widget.mediaType == 'tv' ? 'Similar shows to watch or request' : 'Similar films to watch or request');

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.backspace): () => Navigator.of(context).maybePop(),
      },
      child: Scaffold(
        backgroundColor: Ember.groundDeep,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.backdropUrl != null)
              Image(
                image: cachedImage(widget.backdropUrl!, maxWidth: backdropPixels(context)),
                fit: BoxFit.cover,
                color: const Color(0x47FFFFFF),
                colorBlendMode: BlendMode.modulate,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            RepaintBoundary(
              child: BakedRadialGradient(
                center: const Alignment(0, -0.5),
                radius: 1.15,
                colors: [const Color(0x8C101012), Ember.groundDeep],
                stops: const [0, 0.85],
              ),
            ),
            ListView(
              padding: EdgeInsets.fromLTRB(0, phone ? 20 : 36, 0, 36),
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final stacked = phone || box.maxWidth < 880;
                      final headerText = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'UP NEXT · DISCOVER SIMILAR',
                            style: TextStyle(
                              fontFamily: Ember.textFont,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 2.2,
                              color: Ember.accent,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Because you watched ${widget.title}',
                            style: t.displayMedium!.copyWith(
                              fontFamily: Ember.textFont,
                              fontSize: phone ? 26 : 36,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0,
                              height: 1.12,
                              color: Ember.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Select any title to watch if in your library, or 1-click Request & Add via Seerr.',
                            style: t.bodyLarge!.copyWith(color: Ember.textMuted),
                          ),
                        ],
                      );
                      final gauge = DriveGauge(storage: _drive, loading: _loadingDrive);
                      if (stacked) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            headerText,
                            if (_drive != null || _loadingDrive) ...[const SizedBox(height: 16), gauge],
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: headerText),
                          if (_drive != null || _loadingDrive) ...[
                            const SizedBox(width: 24),
                            SizedBox(width: 390, child: gauge),
                          ],
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 28),
                if (_loading)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CircularProgressIndicator(color: Ember.accent)),
                  )
                else if (_items.isNotEmpty)
                  SeerrShelf(
                    title: shelfTitle,
                    items: _items,
                    horizontalPadding: 42,
                    autofocusFirst: true,
                    onPick: _openDialog,
                  )
                else
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: side, vertical: 24),
                    child: Text(shelfTitle, style: t.titleLarge!.copyWith(color: Ember.textMuted)),
                  ),
                const SizedBox(height: 28),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  child: FocusTraversalGroup(
                    child: Wrap(
                      spacing: 14,
                      runSpacing: 12,
                      children: [
                        EmberButton(
                          label: 'Done — Back to Admit One',
                          primary: _items.isEmpty,
                          autofocus: _items.isEmpty,
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                        EmberButton(
                          label: 'Open Explore',
                          icon: Icons.explore_outlined,
                          onPressed: _openExplore,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
