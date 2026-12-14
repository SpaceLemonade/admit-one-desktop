import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/form_factor.dart';
import '../theme/ember.dart';
import '../widgets/drive_gauge.dart';
import '../widgets/ember_button.dart';
import '../widgets/seerr_modal.dart';
import '../widgets/seerr_shelf.dart';
import '../widgets/top_bar.dart';

/// Explore ("Coming Attractions"): browse, search and request movies & TV shows via Seerr,
/// alongside a live 5 TB Media Drive storage gauge.
class ExploreScreen extends StatefulWidget {
  const ExploreScreen({
    super.key,
    required this.onOpenItem,
    required this.onTopBar,
    this.seerrClient,
    this.debounce = const Duration(milliseconds: 350),
  });

  final void Function(BaseItem item) onOpenItem;
  final void Function(TopBarItem item) onTopBar;
  final SeerrClient? seerrClient;
  final Duration debounce;

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ShelfState {
  _ShelfState(this.id, this.title);

  final String id;
  final String title;
  String? customTitle;
  List<SeerrItem> items = const [];
}

class _ExploreScreenState extends State<ExploreScreen> {
  final _text = TextEditingController();
  final _field = FocusNode();
  final _shelvesFocus = FocusNode(skipTraversal: true, debugLabel: 'explore shelves');
  Timer? _debounce;
  int _searchGen = 0;

  SeerrClient? _seerr;
  DriveStorage? _drive;
  bool _loadingDrive = true;
  bool _loading = true;
  bool _searching = false;
  String? _statusMessage;
  String _searchTerm = '';

  final _searchShelf = _ShelfState('search', 'Search results');
  late final List<_ShelfState> _shelves = [
    _searchShelf,
    _ShelfState('movies', 'Popular movies'),
    _ShelfState('tv', 'Popular TV shows'),
    _ShelfState('trending', 'Trending now'),
    _ShelfState('action', 'Action & adventure movies'),
    _ShelfState('scifi', 'Sci-Fi movies'),
    _ShelfState('comedy', 'Comedy movies'),
    _ShelfState('thriller', 'Thrillers'),
    _ShelfState('drama_tv', 'Drama TV shows'),
    _ShelfState('scifi_tv', 'Sci-Fi & fantasy series'),
    _ShelfState('upcoming', 'Coming soon'),
    _ShelfState('requests', 'Recent requests'),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seerr == null) {
      _seerr = widget.seerrClient ?? SeerrClient.forApi(AppScope.of(context).api);
      unawaited(_loadAll());
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    _field.dispose();
    _shelvesFocus.dispose();
    super.dispose();
  }

  _ShelfState _shelf(String id) => _shelves.firstWhere((s) => s.id == id);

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

  Future<void> _loadAll() async {
    final seerr = _seerr!;
    unawaited(_loadDrive(force: true));
    final ok = await seerr.init();
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _loading = false;
        _statusMessage = 'Seerr is not connected yet. Check your Jellyfin DisplayPreferences or Seerr settings.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _statusMessage = null;
    });

    Future<void> fill(String id, Future<List<SeerrItem>> Function() fn) async {
      try {
        final list = await fn();
        if (!mounted) return;
        setState(() => _shelf(id).items = list);
      } on Object {
        // Skip failing shelf quietly; handled below if every primary shelf fails.
      }
    }

    await Future.wait([
      fill('movies', seerr.movies),
      fill('tv', seerr.tv),
      fill('trending', seerr.trending),
      fill('upcoming', seerr.upcoming),
      fill('requests', seerr.requests),
    ]);
    if (!mounted) return;

    final anyVisible = _shelves.any((s) => s.id != 'search' && s.items.isNotEmpty);
    setState(() {
      _loading = false;
      if (!anyVisible) {
        _statusMessage = "Couldn't load titles from Seerr (${seerr.deriveUrl()}).";
      }
    });

    // Background-load genre shelves so initial paint stays instant.
    unawaited(Future.wait([
      fill('action', () => seerr.movieGenre(28)),
      fill('scifi', () => seerr.movieGenre(878)),
      fill('comedy', () => seerr.movieGenre(35)),
      fill('thriller', () => seerr.movieGenre(53)),
      fill('drama_tv', () => seerr.tvGenre(18)),
      fill('scifi_tv', () => seerr.tvGenre(10765)),
    ]));
  }

  void _onSearchChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      _clearSearch();
      return;
    }
    if (q == _searchTerm) return;
    _debounce = Timer(widget.debounce, () => _runSearch(q));
  }

  void _clearSearch() {
    _searchGen++;
    _debounce?.cancel();
    if (_text.text.isNotEmpty) _text.clear();
    setState(() {
      _searchTerm = '';
      _searching = false;
      _searchShelf.customTitle = null;
      _searchShelf.items = const [];
    });
  }

  Future<void> _runSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) {
      _clearSearch();
      return;
    }
    final seerr = _seerr;
    if (seerr == null) return;
    final mine = ++_searchGen;
    setState(() {
      _searching = true;
      _searchTerm = q;
    });
    try {
      final list = await seerr.search(q);
      if (!mounted || mine != _searchGen) return;
      setState(() {
        _searching = false;
        _searchShelf.customTitle = 'Results for "$q"';
        _searchShelf.items = list;
      });
      if (list.isEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('No results for "$q"'), behavior: SnackBarBehavior.floating),
        );
      }
    } on SeerrException catch (e) {
      if (!mounted || mine != _searchGen) return;
      setState(() => _searching = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(e.message), behavior: SnackBarBehavior.floating),
      );
    } on Object {
      if (!mounted || mine != _searchGen) return;
      setState(() => _searching = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Search failed.'), behavior: SnackBarBehavior.floating),
      );
    }
  }

  void _escape() {
    if (_text.text.isNotEmpty || _searchTerm.isNotEmpty) {
      _clearSearch();
      _field.requestFocus();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      widget.onTopBar(TopBarItem.home);
    }
  }

  void _openItemDialog(SeerrItem item) {
    final seerr = _seerr;
    if (seerr == null) return;
    showSeerrRequestDialog(
      context,
      seerr: seerr,
      item: item,
      initialDrive: _drive,
      onOpenLibrary: widget.onOpenItem,
      onRequested: (_) {
        if (!mounted) return;
        setState(() {});
        unawaited(_loadDrive(force: true));
        unawaited(seerr.requests().then(
          (list) {
            if (mounted) setState(() => _shelf('requests').items = list);
          },
          onError: (_) {},
        ));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final phone = phoneLayout;
    final visibleShelves = [
      for (final s in _shelves)
        if (s.items.isNotEmpty) s,
    ];
    final hasQuery = _text.text.trim().isNotEmpty || _searchTerm.isNotEmpty;

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
      child: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TopBar(active: TopBarItem.explore, onSelect: widget.onTopBar),
            Padding(
              padding: EdgeInsets.fromLTRB(gutter(54), phone ? 10 : 8, gutter(54), phone ? 10 : 16),
              child: LayoutBuilder(
                builder: (context, box) {
                  final stacked = phone || box.maxWidth < 880;
                  final searchRow = Row(
                    children: [
                      if (!phone) ...[
                        Text('EXPLORE', style: t.displayMedium),
                        const SizedBox(width: 24),
                      ],
                      Expanded(child: _searchField(t)),
                      if (hasQuery) ...[
                        const SizedBox(width: 10),
                        EmberButton(label: 'Clear', onPressed: _clearSearch),
                      ],
                      if (_searching) ...[
                        const SizedBox(width: 12),
                        SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: Ember.accent)),
                      ],
                    ],
                  );

                  final gauge = DriveGauge(storage: _drive, loading: _loadingDrive);

                  if (stacked) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        searchRow,
                        if (_drive != null || _loadingDrive) ...[
                          const SizedBox(height: 10),
                          gauge,
                        ],
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: searchRow),
                      if (_drive != null || _loadingDrive) ...[
                        const SizedBox(width: 24),
                        SizedBox(width: 390, child: gauge),
                      ],
                    ],
                  );
                },
              ),
            ),
            Expanded(
              child: _loading && visibleShelves.isEmpty
                  ? Center(child: CircularProgressIndicator(color: Ember.accent))
                  : (_statusMessage != null && visibleShelves.isEmpty)
                  ? Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: gutter(54)),
                        child: Text(
                          _statusMessage!,
                          textAlign: TextAlign.center,
                          style: t.bodyLarge!.copyWith(color: Ember.textMuted, fontSize: 18),
                        ),
                      ),
                    )
                  : Focus(
                      focusNode: _shelvesFocus,
                      child: ListView.builder(
                        padding: const EdgeInsets.only(bottom: 40),
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: visibleShelves.length,
                        itemBuilder: (context, i) {
                          final s = visibleShelves[i];
                          return SeerrShelf(
                            key: ValueKey('explore-shelf-${s.id}'),
                            title: s.customTitle ?? s.title,
                            items: s.items,
                            autofocusFirst: i == 0 && !_field.hasFocus,
                            onPick: _openItemDialog,
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchField(TextTheme t) {
    OutlineInputBorder border(Color c, double w) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
          borderSide: BorderSide(color: c, width: w),
        );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _shelvesFocus.traversalDescendants.firstOrNull?.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => Actions.maybeInvoke(context, const DirectionalFocusIntent(TraversalDirection.up)),
      },
      child: TextField(
        controller: _text,
        focusNode: _field,
        autocorrect: false,
        enableSuggestions: false,
        cursorColor: Ember.accent,
        textInputAction: TextInputAction.search,
        style: t.bodyLarge!.copyWith(color: Ember.white, fontSize: 16),
        onChanged: _onSearchChanged,
        onSubmitted: (v) {
          _debounce?.cancel();
          if (v.trim().isNotEmpty) _runSearch(v.trim());
        },
        decoration: InputDecoration(
          hintText: 'Search Seerr for movies & TV shows to add…',
          hintStyle: TextStyle(color: Ember.textMuted),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 13),
          prefixIcon: const Icon(Icons.search_rounded, size: 22),
          prefixIconColor: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.focused) ? Ember.white : Ember.textMuted),
          filled: true,
          fillColor: Ember.groundDeep.withValues(alpha: 0.6),
          enabledBorder: border(Ember.line, 1),
          focusedBorder: border(Ember.white, 2),
        ),
      ),
    );
  }
}
