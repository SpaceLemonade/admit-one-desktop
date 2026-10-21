import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/stubs.dart';
import '../app/transitions.dart';
import '../app/form_factor.dart';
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
            padding: EdgeInsets.fromLTRB(gutter(46), 8, gutter(46), 48),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 420, mainAxisSpacing: phoneLayout ? 16 : 24, crossAxisSpacing: 24, childAspectRatio: _StubCard.aspect),
              itemCount: stubs.length,
              itemBuilder: (context, i) => _StubCard(stub: stubs[i], autofocus: i == 0 && !phoneLayout, onOpen: () => widget.onOpenItem(stubs[i].film)),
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
      padding: EdgeInsets.only(right: phoneLayout ? 26 : 38),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Text(value.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: Ember.titleFont, fontSize: phoneLayout ? 34 : 40, height: 1, color: Ember.accent, letterSpacing: 1)),
          ),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: Ember.textMuted, fontSize: 14)),
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter(54), phoneLayout ? 10 : 6, gutter(54), 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: Text('STUBS', style: Theme.of(context).textTheme.displayMedium!.copyWith(fontSize: phoneLayout ? 34 : null))),
              Text(total == 1 ? '1 film watched' : '$total films watched', style: TextStyle(color: Ember.textMuted, fontSize: 15)),
            ],
          ),
          const SizedBox(height: 16),
          Text('${recap.year} SO FAR', style: TextStyle(fontFamily: Ember.titleFont, fontSize: 22, color: Ember.text, letterSpacing: 2)),
          const SizedBox(height: 8),
          if (recap.films == 0)
            Text('Nothing watched yet this year.', style: TextStyle(color: Ember.textMuted, fontSize: 15))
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
        Text('Finish a film and its ticket stub lands here.', style: TextStyle(color: Ember.textMuted, fontSize: 16)),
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

/// The ticket's paper and ink (the same as the TV app's stubs).
const _cream = Color(0xFFF3E7CC);
const _ink = Color(0xFF2A2417);

/// One stub: a cream Admit One ticket with a half-moon bitten out of each side, its film on the
/// left and its serial number on the short end past the orange perforation, slightly askew. Focus
/// (arrows or the pointer) straightens and lifts it; Enter or a click opens the film.
class _StubCard extends StatefulWidget {
  const _StubCard({required this.stub, required this.onOpen, this.autofocus = false});

  static const double aspect = 2.5;

  /// Where the perforation runs, as a share of the ticket's width.
  static const double tear = 0.74;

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
    final minutes = widget.stub.film.runTime?.inMinutes ?? 0;
    return [
      if (w != null) '${_weekdays[w.weekday - 1]} ${w.day} ${_months[w.month - 1]} ${w.year}' else 'Date unknown',
      if (minutes > 0) minutes >= 60 ? '${minutes ~/ 60}h ${minutes % 60}m' : '${minutes}m',
    ].join('  ·  ');
  }

  @override
  Widget build(BuildContext context) {
    final seed = _seed(widget.stub.film.id);
    final tilt = ((seed % 401) / 400 * 4 - 2) * math.pi / 180; // ±2°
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
                child: Transform.scale(scale: 1 + 0.06 * lift, child: child),
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  final h = box.maxHeight;
                  return CustomPaint(
                    painter: _StubPainter(outlined: _focused),
                    child: Row(
                      children: [
                        Expanded(
                          flex: (_StubCard.tear * 100).round(),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(h * 0.2, h * 0.08, h * 0.1, h * 0.08),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text('ADMIT ONE', style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.11, height: 1.1, color: Ember.accent, letterSpacing: 1)),
                                Text(
                                  widget.stub.film.name.toUpperCase(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.21, height: 1, color: _ink),
                                ),
                                SizedBox(height: h * 0.02),
                                Text(_dateLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: Ember.textFont, fontWeight: FontWeight.w500, fontSize: h * 0.1, color: _ink.withValues(alpha: 0.75))),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          flex: ((1 - _StubCard.tear) * 100).round(),
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: h * 0.04),
                            child: Center(
                              child: Text(
                                // "No. 000123" over two lines on the short end
                                widget.stub.serialLabel.replaceFirst(' ', '\n'),
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.13, height: 1.05, color: Ember.accent, letterSpacing: 0.5),
                              ),
                            ),
                          ),
                        ),
                      ],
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

/// The ticket's paper: cream, rounded, with a half-moon bitten out of each side, an orange dashed
/// perforation before the short end. [outlined] adds the white focus ring and a shadow.
class _StubPainter extends CustomPainter {
  _StubPainter({required this.outlined});

  final bool outlined;

  /// The theme it was drawn in (the tear line is the accent): a new theme draws it again.
  final palette = Ember.palette;

  Path _shape(Size s) {
    final corner = s.height * 0.08;
    final notch = s.height * 0.11;
    final body = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(corner)));
    final bites = Path()
      ..addOval(Rect.fromCircle(center: Offset(0, s.height / 2), radius: notch))
      ..addOval(Rect.fromCircle(center: Offset(s.width, s.height / 2), radius: notch));
    return Path.combine(PathOperation.difference, body, bites);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final shape = _shape(size);
    // flat paper, as on the TV; only the selected stub lifts off the page (any shadow at rest
    // darkens the bitten-out notches)
    if (outlined) {
      canvas.drawPath(shape.shift(const Offset(0, 6)), Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    }
    canvas.drawPath(shape, Paint()..color = _cream);
    final x = size.width * _StubCard.tear;
    final dash = Paint()
      ..color = Ember.accent
      ..strokeWidth = 1.6;
    for (var y = size.height * 0.08; y < size.height * 0.92; y += 9) {
      canvas.drawLine(Offset(x, y), Offset(x, math.min(y + 5, size.height * 0.92)), dash);
    }
    if (outlined) {
      canvas.drawPath(shape, Paint()
        ..color = Ember.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3);
    }
  }

  @override
  bool shouldRepaint(_StubPainter old) => old.outlined != outlined || !identical(old.palette, palette);
}
