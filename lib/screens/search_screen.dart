import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/form_factor.dart';
import '../theme/ember.dart';
import '../widgets/media_row.dart';
import '../widgets/top_bar.dart';

/// Search across the whole library. Results appear while typing, in rows: Movies, Shows, Episodes,
/// Genres, People (rows with nothing in them are left out). The field has focus on open; Down moves
/// into the results, Up to the top bar, Enter on a result opens it, Esc clears the text and, when
/// it is already empty, goes back.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, required this.onOpenItem, required this.onTopBar, this.debounce = const Duration(milliseconds: 300)});

  final void Function(BaseItem item) onOpenItem;
  final void Function(TopBarItem item) onTopBar;

  /// How long typing must pause before the server is asked.
  final Duration debounce;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

/// One row of results.
class _Group {
  const _Group(this.title, this.items, {this.wide = false});
  final String title;
  final List<BaseItem> items;
  final bool wide;
}

class _SearchScreenState extends State<SearchScreen> {
  final _text = TextEditingController();
  final _field = FocusNode();
  final _results = FocusNode(skipTraversal: true, debugLabel: 'search results');
  Timer? _debounce;
  int _request = 0;

  String _term = ''; // what the rows on screen answer
  List<_Group> _groups = const [];
  bool _searching = false;
  bool _failed = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    _field.dispose();
    _results.dispose();
    super.dispose();
  }

  void _changed(String value) {
    setState(() {}); // the clear button comes and goes with the text
    _debounce?.cancel();
    final term = value.trim();
    if (term.isEmpty) {
      _request++;
      setState(() {
        _term = '';
        _groups = const [];
        _searching = false;
        _failed = false;
      });
      return;
    }
    if (term == _term && !_failed) return;
    setState(() => _searching = true);
    _debounce = Timer(widget.debounce, () => _search(term));
  }

  Future<void> _search(String term) async {
    final mine = ++_request;
    final api = AppScope.of(context).api;
    // one request per row, so a flood of people or episodes can't crowd out the films
    Future<List<BaseItem>> of(List<String> types, int limit) => api.items(searchTerm: term, includeItemTypes: types, recursive: true, limit: limit, fields: const []).then((r) => r.items);
    List<_Group> groups = const [];
    var failed = false;
    try {
      final r = await Future.wait([
        of(const ['Movie'], 30),
        of(const ['Series'], 30),
        of(const ['Episode'], 30),
        of(const ['BoxSet'], 20),
        of(const ['Person'], 30),
      ]);
      groups = [_Group('Movies', r[0]), _Group('Shows', r[1]), _Group('Episodes', r[2], wide: true), _Group('Genres', r[3]), _Group('People', r[4])].where((g) => g.items.isNotEmpty).toList();
    } on Object {
      failed = true;
    }
    if (!mounted || mine != _request) return; // a newer search has taken over
    setState(() {
      _term = term;
      _groups = groups;
      _searching = false;
      _failed = failed;
    });
  }

  void _escape() {
    if (_text.text.isNotEmpty) {
      _text.clear();
      _changed('');
      _field.requestFocus();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      widget.onTopBar(TopBarItem.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final typed = _text.text.trim();
    final String? note = typed.isEmpty
        ? 'Type to search films, shows, episodes, genres and people.'
        : _failed
        ? "Couldn't search: the server isn't answering."
        : (!_searching && _groups.isEmpty && _term == typed ? 'Nothing found for "$typed".' : null);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
      child: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TopBar(active: TopBarItem.search, onSelect: widget.onTopBar),
            Padding(
              padding: EdgeInsets.fromLTRB(gutter(54), phoneLayout ? 10 : 6, gutter(54), phoneLayout ? 12 : 18),
              child: Row(
                children: [
                  // (a phone has the tab bar's label, and needs the room for the field)
                  if (!phoneLayout) ...[Text('SEARCH', style: t.displayMedium), const SizedBox(width: 28)],
                  Flexible(
                    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: _fieldBox(t)),
                  ),
                  if (_searching) SizedBox(width: phoneLayout ? 12 : 18),
                  if (_searching) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: Ember.accent)),
                ],
              ),
            ),
            Expanded(
              child: note != null
                  ? Padding(
                      padding: EdgeInsets.fromLTRB(gutter(54), 8, gutter(54), 0),
                      child: Text(note, style: t.bodyLarge!.copyWith(color: Ember.textMuted)),
                    )
                  : Focus(
                      focusNode: _results,
                      child: ListView(
                        padding: const EdgeInsets.only(bottom: 40),
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                        children: [
                          for (final g in _groups)
                            MediaRow(
                              key: ValueKey('$_term/${g.title}'), // a new search builds new rows
                              title: g.title,
                              wide: g.wide,
                              height: g.wide ? 150 : 210,
                              load: () async => g.items,
                              onOpen: widget.onOpenItem,
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fieldBox(TextTheme t) {
    OutlineInputBorder border(Color c, double w) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(24),
      borderSide: BorderSide(color: c, width: w),
    );
    // a one-line field has no use for up and down: they leave it
    return CallbackShortcuts(
      bindings: {
        // down lands on the first result, wherever it sits under the field
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _results.traversalDescendants.firstOrNull?.requestFocus(),
        // up goes through the app's own arrow-key handling, which knows the way to the fixed top bar
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => Actions.maybeInvoke(context, const DirectionalFocusIntent(TraversalDirection.up)),
      },
      child: TextField(
        controller: _text,
        focusNode: _field,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        cursorColor: Ember.accent,
        textInputAction: TextInputAction.search,
        style: t.bodyLarge!.copyWith(color: Ember.white, fontSize: 17),
        onChanged: _changed,
        onSubmitted: (v) {
          // Enter: search now, and keep the field for more typing
          _debounce?.cancel();
          if (v.trim().isNotEmpty) _search(v.trim());
          _field.requestFocus();
        },
        decoration: InputDecoration(
          hintText: 'Search',
          hintStyle: const TextStyle(color: Ember.textMuted),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 13),
          prefixIcon: const Icon(Icons.search_rounded, size: 22),
          prefixIconColor: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.focused) ? Ember.white : Ember.textMuted),
          suffixIcon: _text.text.isEmpty
              ? null
              : ExcludeFocus(
                  child: IconButton(tooltip: 'Clear', icon: const Icon(Icons.close_rounded, size: 20), color: Ember.textMuted, onPressed: _escape),
                ),
          filled: true,
          fillColor: Ember.groundDeep.withValues(alpha: 0.6),
          enabledBorder: border(Ember.line, 1),
          focusedBorder: border(Ember.white, 2),
        ),
      ),
    );
  }
}
