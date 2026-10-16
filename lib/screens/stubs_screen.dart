import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/stubs.dart';
import '../app/transitions.dart';
import '../theme/ember.dart';
import '../widgets/top_bar.dart';

/// Every film watched, as the torn-off stub of an Admit One ticket: newest first, each numbered in
/// the order it was watched, with this year's recap above them. Opened from the user menu.
class StubsScreen extends StatefulWidget {
  const StubsScreen({super.key, required this.active, required this.onTopBar, required this.onOpenItem});

  final TopBarItem active;
  final void Function(TopBarItem item) onTopBar;
  final void Function(BaseItem item) onOpenItem;

  @override
  State<StubsScreen> createState() => _StubsScreenState();
}

class _StubsScreenState extends State<StubsScreen> {
  List<Stub>? _stubs;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final api = AppScope.of(context).api;
    final settled = afterPageTransition(context);
    try {
      final (stubs, fromCache) = await api.fromCache(() => loadStubs(api));
      await settled;
      if (!mounted) return;
      setState(() => _stubs = stubs);
      if (fromCache) {
        final fresh = await loadStubs(api);
        if (mounted) setState(() => _stubs = fresh);
      }
    } catch (_) {
      if (mounted && _stubs == null) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stubs = _stubs;
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TopBar(active: widget.active, onSelect: widget.onTopBar),
          Expanded(
            child: stubs == null
                ? Center(child: Text(_failed ? "COULDN'T REACH THE LIBRARY" : '', style: Theme.of(context).textTheme.displayMedium?.copyWith(color: Ember.accent)))
                : stubs.isEmpty
                ? const _Empty()
                : _grid(context, stubs),
          ),
        ],
      ),
    );
  }

  Widget _grid(BuildContext context, List<Stub> stubs) {
    final recap = recapFor(stubs, DateTime.now().year);
    return FocusTraversalGroup(
      policy: ReadingOrderTraversalPolicy(),
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _Header(recap: recap, total: stubs.length)),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(46, 8, 46, 48),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 360, mainAxisSpacing: 26, crossAxisSpacing: 26, childAspectRatio: _StubCard.aspect),
              itemCount: stubs.length,
              itemBuilder: (context, i) => _StubCard(stub: stubs[i], autofocus: i == 0, onOpen: () => widget.onOpenItem(stubs[i].film)),
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.recap, required this.total});

  final StubRecap recap;
  final int total;

  @override
  Widget build(BuildContext context) {
    Widget figure(String value, String label) => Padding(
      padding: const EdgeInsets.only(right: 38),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Text(value.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: Ember.titleFont, fontSize: 40, height: 1, color: Ember.accent, letterSpacing: 1)),
          ),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(color: Ember.textMuted, fontSize: 14)),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(54, 6, 54, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: Text('STUBS', style: Theme.of(context).textTheme.displayMedium)),
              Text(total == 1 ? '1 film watched' : '$total films watched', style: const TextStyle(color: Ember.textMuted, fontSize: 15)),
            ],
          ),
          const SizedBox(height: 16),
          Text('${recap.year} SO FAR', style: const TextStyle(fontFamily: Ember.titleFont, fontSize: 22, color: Ember.text, letterSpacing: 2)),
          const SizedBox(height: 8),
          if (recap.films == 0)
            const Text('Nothing watched yet this year.', style: TextStyle(color: Ember.textMuted, fontSize: 15))
          else
            Wrap(
              runSpacing: 12,
              children: [
                figure('${recap.films}', recap.films == 1 ? 'film' : 'films'),
                figure('${recap.hours}', recap.hours == 1 ? 'hour' : 'hours'),
                if (recap.topGenre != null) figure(recap.topGenre!, 'top genre'),
                figure('${recap.longestStreak}', recap.longestStreak == 1 ? 'day, longest streak' : 'days in a row, longest streak'),
              ],
            ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('NO STUBS YET', style: Theme.of(context).textTheme.displayMedium?.copyWith(color: Ember.accent)),
        const SizedBox(height: 8),
        const Text('Finish a film and its ticket stub lands here.', style: TextStyle(color: Ember.textMuted, fontSize: 16)),
      ],
    ),
  );
}

/// A stable number from an item id, so each stub keeps its tilt and its torn edge between visits.
int _seed(String id) {
  var h = 0x811c9dc5;
  for (final c in id.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0x7fffffff;
  }
  return h;
}

/// One stub: the ADMIT half of the ticket, torn off along the perforation, slightly askew. Focus
/// (arrows or the pointer) straightens and lifts it; Enter or a click opens the film.
class _StubCard extends StatefulWidget {
  const _StubCard({required this.stub, required this.onOpen, this.autofocus = false});

  static const double aspect = 1.8;

  final Stub stub;
  final VoidCallback onOpen;
  final bool autofocus;

  @override
  State<_StubCard> createState() => _StubCardState();
}

class _StubCardState extends State<_StubCard> {
  bool _focused = false;
  bool _byMouse = false;
  final _node = FocusNode();

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  String get _dateLine {
    final w = widget.stub.watched;
    final runtime = widget.stub.film.runTime;
    return [
      if (w != null) '${_weekdays[w.weekday - 1]} ${w.day} ${_months[w.month - 1]} ${w.year}' else 'Date unknown',
      if (runtime != null && runtime.inMinutes > 0) '${runtime.inMinutes} min',
    ].join('   ·   ');
  }

  @override
  Widget build(BuildContext context) {
    final seed = _seed(widget.stub.film.id);
    final tilt = ((seed % 401) / 400 * 4 - 2) * math.pi / 180; // ±2°
    const ink = Ember.groundDeep;
    return Semantics(
      button: true,
      label: '${widget.stub.film.name}, ${widget.stub.serialLabel}, $_dateLine',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (_node.hasFocus) return;
          _byMouse = true;
          _node.requestFocus();
        },
        child: Focus(
          focusNode: _node,
          autofocus: widget.autofocus,
          onFocusChange: (f) {
            setState(() => _focused = f);
            if (f && !_byMouse) Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
            _byMouse = false;
          },
          onKeyEvent: (node, e) {
            if (e is KeyDownEvent && (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter || e.logicalKey == LogicalKeyboardKey.space)) {
              widget.onOpen();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: GestureDetector(
            onTap: () {
              _node.requestFocus();
              widget.onOpen();
            },
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: _focused ? 1 : 0),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              builder: (context, lift, child) => Transform.rotate(
                angle: tilt * (1 - lift),
                child: Transform.scale(scale: 1 + 0.05 * lift, child: child),
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  final h = box.maxHeight;
                  return CustomPaint(
                    painter: _StubPainter(seed: seed, outlined: _focused),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(h * 0.2, h * 0.11, h * 0.16, h * 0.1),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(child: Text('ADMIT ONE', maxLines: 1, overflow: TextOverflow.clip, softWrap: false, style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.12, height: 1, color: ink, letterSpacing: 2))),
                              const SizedBox(width: 10),
                              const Spacer(),
                              Text(widget.stub.serialLabel, maxLines: 1, softWrap: false, style: TextStyle(fontFamily: Ember.textFont, fontWeight: FontWeight.w800, fontSize: h * 0.075, color: ink.withValues(alpha: 0.8), letterSpacing: 1)),
                            ],
                          ),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                widget.stub.film.name.toUpperCase(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.2, height: 0.95, color: ink, letterSpacing: 0.5),
                              ),
                            ),
                          ),
                          Text(_dateLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: Ember.textFont, fontWeight: FontWeight.w700, fontSize: h * 0.075, color: ink.withValues(alpha: 0.85))),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The stub's paper: the ticket's orange, rounded on the left with the half-moon notch, the right
/// edge torn raggedly along the perforation (the same tear every time, from [seed]), a row of
/// perforation holes just inside the tear, and a soft shadow. [outlined] adds the white focus ring.
class _StubPainter extends CustomPainter {
  _StubPainter({required this.seed, required this.outlined});

  final int seed;
  final bool outlined;

  Path _shape(Size s) {
    final r = s.height * 0.08; // corner
    final notch = s.height * 0.13;
    final rnd = math.Random(seed);
    final tearX = s.width - s.height * 0.06;
    final p = Path()
      ..moveTo(r, 0)
      ..lineTo(tearX, 0);
    // the tear: small irregular teeth down the right side
    var y = 0.0;
    while (y < s.height) {
      final step = s.height * (0.035 + rnd.nextDouble() * 0.04);
      y = math.min(s.height, y + step);
      p.lineTo(tearX + (rnd.nextDouble() - 0.35) * s.height * 0.05, y);
    }
    p
      ..lineTo(tearX, s.height)
      ..lineTo(r, s.height)
      ..arcToPoint(Offset(0, s.height - r), radius: Radius.circular(r))
      ..lineTo(0, s.height / 2 + notch)
      ..arcToPoint(Offset(0, s.height / 2 - notch), radius: Radius.circular(notch), clockwise: false)
      ..lineTo(0, r)
      ..arcToPoint(Offset(r, 0), radius: Radius.circular(r))
      ..close();
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final shape = _shape(size);
    canvas.drawShadow(shape, Colors.black, outlined ? 10 : 5, false);
    canvas.drawPath(shape, Paint()..color = Ember.accent);
    // what is left of the perforation, just inside the tear
    final perf = size.width - size.height * 0.13;
    final hole = Paint()..color = Ember.groundDeep.withValues(alpha: 0.28);
    final holeH = size.height * 0.045, gap = size.height * 0.045;
    for (var y = gap; y + holeH < size.height - gap / 2; y += holeH + gap) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(perf, y, size.height * 0.022, holeH), const Radius.circular(1)), hole);
    }
    if (outlined) {
      canvas.drawPath(shape, Paint()
        ..color = Ember.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3);
    }
  }

  @override
  bool shouldRepaint(_StubPainter old) => old.seed != seed || old.outlined != outlined;
}
