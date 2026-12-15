import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/disk_cache.dart';
import '../app/form_factor.dart';
import '../app/stubs.dart';
import '../app/transitions.dart';
import '../theme/ember.dart';
import '../widgets/baked_gradient.dart';
import '../widgets/top_bar.dart';

/// Every film watched, as a collector's commemorative Admit One ticket stub: newest first,
/// vintage genre-tinted paper stock, mini movie poster, printed barcode, rubber ink stamps,
/// trophy-case yearly stats, and an ambient backdrop following the focused film.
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
  BaseItem? _focusedFilm;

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
      setState(() {
        _stubs = stubs;
        _focusedFilm ??= stubs.isNotEmpty ? stubs.first.film : null;
      });
      if (fromCache) {
        final fresh = await loadStubs(api);
        if (mounted) {
          setState(() {
            _stubs = fresh;
            _focusedFilm ??= fresh.isNotEmpty ? fresh.first.film : null;
          });
        }
      }
    } catch (_) {
      if (mounted && _stubs == null) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    final stubs = _stubs;
    final bgUrl = _focusedFilm == null ? null : api.backdropUrl(_focusedFilm!, maxWidth: 1280);
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (bgUrl != null)
            RepaintBoundary(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 500),
                child: Image(
                  key: ValueKey(bgUrl.toString()),
                  image: cachedImage(bgUrl.toString(), maxWidth: 1280),
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                  color: const Color(0x38FFFFFF),
                  colorBlendMode: BlendMode.modulate,
                  gaplessPlayback: true,
                ),
              ),
            ),
          RepaintBoundary(
            child: BakedRadialGradient(
              center: const Alignment(0, -0.2),
              radius: 1.15,
              colors: [Ember.ground.withValues(alpha: 0.48), Ember.ground.withValues(alpha: 0.94)],
            ),
          ),
          Column(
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
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 460,
                mainAxisSpacing: phoneLayout ? 16 : 24,
                crossAxisSpacing: 24,
                childAspectRatio: _StubCard.aspect,
              ),
              itemCount: stubs.length,
              itemBuilder: (context, i) => _StubCard(
                stub: stubs[i],
                autofocus: i == 0 && !phoneLayout,
                onFocus: () {
                  if (_focusedFilm?.id != stubs[i].film.id) {
                    setState(() => _focusedFilm = stubs[i].film);
                  }
                },
                onOpen: () => widget.onOpenItem(stubs[i].film),
              ),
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
    Widget badge(String value, String label) => Container(
          padding: EdgeInsets.symmetric(horizontal: phoneLayout ? 12 : 16, vertical: phoneLayout ? 8 : 10),
          decoration: BoxDecoration(
            color: Ember.groundDeep.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 12, offset: const Offset(0, 4))],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 3,
                height: phoneLayout ? 26 : 32,
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(color: Ember.accent, borderRadius: BorderRadius.circular(2)),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      value.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: Ember.titleFont, fontSize: phoneLayout ? 24 : 28, height: 1, color: Ember.white, letterSpacing: 1),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(label.toUpperCase(), style: TextStyle(color: Ember.textMuted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
                ],
              ),
            ],
          ),
        );

    return Padding(
      padding: EdgeInsets.fromLTRB(gutter(54), phoneLayout ? 10 : 8, gutter(54), 16),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Text(
            'STUBS · ${recap.year}',
            style: Theme.of(context).textTheme.displayMedium!.copyWith(
              fontSize: phoneLayout ? 34 : 46,
              shadows: [Shadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: 16, offset: const Offset(0, 3))],
            ),
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              badge('${recap.films}', recap.films == 1 ? 'film' : 'films'),
              badge('${recap.hours}h', 'watched'),
              if (recap.topGenre != null) badge(recap.topGenre!, 'top genre'),
              if (recap.longestStreak > 0) badge('${recap.longestStreak} ${recap.longestStreak == 1 ? 'day' : 'days'}', 'streak'),
              badge('$total', 'all time'),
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

int _seed(String id) {
  var h = 0x811c9dc5;
  for (final c in id.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0x7fffffff;
  }
  return h;
}

class _TicketStock {
  const _TicketStock(this.paper, this.paperRight, this.trim);

  final Color paper;
  final Color paperRight;
  final Color trim;
}

const _ink = Color(0xFF221B12);
const _stockClassic = _TicketStock(Color(0xFFF3E7CC), Color(0xFFEDE0C2), Color(0xFF8F6F3D));
const _stockRose = _TicketStock(Color(0xFFF2D7D5), Color(0xFFEBCAC8), Color(0xFFA63636));
const _stockSky = _TicketStock(Color(0xFFD8E6F0), Color(0xFFCEDEEB), Color(0xFF2A5B82));
const _stockGold = _TicketStock(Color(0xFFF5E5B8), Color(0xFFEEDBA6), Color(0xFF9A6510));
const _stockAmber = _TicketStock(Color(0xFFF4DCC5), Color(0xFFECD0B5), Color(0xFFAE4719));
const _stockMint = _TicketStock(Color(0xFFD8EBE0), Color(0xFFCCE3D6), Color(0xFF266B4E));

_TicketStock _stockFor(List<String> genres) {
  for (final raw in genres) {
    final g = raw.toLowerCase();
    if (g.contains('horror') || g.contains('thriller') || g.contains('mystery') || g.contains('crime')) return _stockRose;
    if (g.contains('sci-fi') || g.contains('science fiction') || g.contains('fantasy')) return _stockSky;
    if (g.contains('animation') || g.contains('documentary') || g.contains('history')) return _stockMint;
    if (g.contains('action') || g.contains('adventure') || g.contains('war') || g.contains('western')) return _stockAmber;
    if (g.contains('comedy') || g.contains('family') || g.contains('music')) return _stockGold;
  }
  return _stockClassic;
}

String _seatFor(String id) {
  const rows = 'ABCDEFGHJKLM';
  final h = _seed('$id:seat');
  final scr = (h % 8) + 1;
  final row = rows[(h >> 3) % rows.length];
  final seat = ((h >> 7) % 24) + 1;
  return 'SCREEN $scr · ROW $row · SEAT $seat';
}

String _shortGenre(List<String> genres) {
  if (genres.isEmpty) return '';
  final g = genres.first;
  if (g.toLowerCase().contains('science fiction')) return 'SCI-FI';
  return g.toUpperCase();
}

/// Collector's ticket stub: vintage genre-colored stock, mini movie poster, printed inner border,
/// watch time, theatre seat, rubber ink stamp (favorite / rewatched), and tear-off barcode tab.
class _StubCard extends StatefulWidget {
  const _StubCard({required this.stub, required this.onOpen, this.onFocus, this.autofocus = false});

  static const double aspect = 2.5;
  static const double tear = 0.76;

  final Stub stub;
  final VoidCallback onOpen;
  final VoidCallback? onFocus;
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

  static const _weekdays = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  static const _months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];

  String get _dateLine {
    final w = widget.stub.watched;
    if (w == null) return 'DATE UNKNOWN';
    final base = '${_weekdays[w.weekday - 1]} ${w.day} ${_months[w.month - 1]} ${w.year}';
    if (w.hour == 0 && w.minute == 0 && w.second == 0) return base;
    final h12 = w.hour % 12 == 0 ? 12 : w.hour % 12;
    final min = w.minute.toString().padLeft(2, '0');
    final ap = w.hour >= 12 ? 'PM' : 'AM';
    return '$base · $h12:$min $ap';
  }

  String get _metaLine {
    final f = widget.stub.film;
    final mins = f.runTime?.inMinutes ?? 0;
    return [
      if (f.productionYear != null) '${f.productionYear}',
      if (f.officialRating != null && f.officialRating!.isNotEmpty) f.officialRating!,
      if (mins > 0) mins >= 60 ? '${mins ~/ 60}h ${mins % 60}m' : '${mins}m',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    final film = widget.stub.film;
    final seed = _seed(film.id);
    final tilt = ((seed % 401) / 400 * 4 - 2) * math.pi / 180;
    final stock = _stockFor(film.genres);
    final posterUrl = api.posterUrl(film, maxWidth: 160);
    final genreTag = _shortGenre(film.genres);
    final isFav = film.userData?.isFavorite ?? false;
    final playCount = film.userData?.playCount ?? 0;
    final stampText = (isFav && playCount > 1)
        ? '★ FAV · $playCount×'
        : isFav
        ? '★ FAVORITE'
        : playCount > 1
        ? 'SEEN $playCount×'
        : null;

    return RepaintBoundary(
      child: Semantics(
      button: true,
      label: '${film.name}, ${widget.stub.serialLabel}, $_dateLine',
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
            if (f) {
              widget.onFocus?.call();
              if (!_byMouse) Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
            }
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
              child: RepaintBoundary(
                child: LayoutBuilder(
                  builder: (context, box) {
                  final h = box.maxHeight;
                  return CustomPaint(
                    painter: _StubPainter(outlined: _focused, stock: stock),
                    child: Stack(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              flex: (_StubCard.tear * 100).round(),
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(h * 0.17, h * 0.085, h * 0.05, h * 0.085),
                                child: Row(
                                  children: [
                                    // Framed mini movie poster
                                    AspectRatio(
                                      aspectRatio: 2 / 3,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: _ink.withValues(alpha: 0.14),
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: _ink.withValues(alpha: 0.28), width: 1.5),
                                        ),
                                        clipBehavior: Clip.antiAlias,
                                        child: posterUrl != null
                                            ? Image(
                                                image: cachedImage(posterUrl.toString(), maxWidth: 160),
                                                fit: BoxFit.cover,
                                                gaplessPlayback: true,
                                                errorBuilder: (_, _, _) => Center(child: Text(film.name.isEmpty ? '★' : film.name[0].toUpperCase(), style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.26, color: _ink.withValues(alpha: 0.35)))),
                                              )
                                            : Center(child: Text(film.name.isEmpty ? '★' : film.name[0].toUpperCase(), style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.26, color: _ink.withValues(alpha: 0.35)))),
                                      ),
                                    ),
                                    SizedBox(width: h * 0.07),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text('ADMIT ONE', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.09, height: 1, color: stock.trim, letterSpacing: 1)),
                                              ),
                                              if (genreTag.isNotEmpty) ...[
                                                SizedBox(width: h * 0.04),
                                                Flexible(
                                                  child: Text(
                                                    genreTag,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    textAlign: TextAlign.right,
                                                    style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.085, height: 1, color: stock.trim.withValues(alpha: 0.85), letterSpacing: 0.8),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          SizedBox(height: h * 0.015),
                                          Text(
                                            film.name.toUpperCase(),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.155, height: 0.98, color: _ink),
                                          ),
                                          if (_metaLine.isNotEmpty) ...[
                                            SizedBox(height: h * 0.015),
                                            Text(_metaLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: Ember.textFont, fontWeight: FontWeight.w700, fontSize: h * 0.072, height: 1.1, color: _ink.withValues(alpha: 0.68))),
                                          ],
                                          SizedBox(height: h * 0.012),
                                          Text(_dateLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: Ember.textFont, fontWeight: FontWeight.w700, fontSize: h * 0.072, height: 1.1, color: _ink.withValues(alpha: 0.88))),
                                          SizedBox(height: h * 0.012),
                                          Text(_seatFor(film.id), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: Ember.textFont, fontWeight: FontWeight.w700, fontSize: h * 0.058, height: 1.1, letterSpacing: 0.6, color: _ink.withValues(alpha: 0.52))),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Expanded(
                              flex: ((1 - _StubCard.tear) * 100).round(),
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(h * 0.04, h * 0.12, h * 0.18, h * 0.12),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      widget.stub.serialLabel.toUpperCase(),
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontFamily: Ember.titleFont, fontSize: h * 0.11, height: 1, color: stock.trim, letterSpacing: 0.6),
                                    ),
                                    Expanded(
                                      child: Padding(
                                        padding: EdgeInsets.only(top: h * 0.05),
                                        child: CustomPaint(size: Size.infinite, painter: _BarcodePainter()),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (stampText != null)
                          Positioned(
                            right: box.maxWidth * (1 - _StubCard.tear) + h * 0.05,
                            bottom: h * 0.12,
                            child: IgnorePointer(
                              child: Transform.rotate(
                                angle: -0.19,
                                child: Container(
                                  padding: EdgeInsets.symmetric(horizontal: h * 0.045, vertical: h * 0.015),
                                  decoration: BoxDecoration(
                                    color: (isFav ? const Color(0xFFFFF5F0) : const Color(0xFFF0F5FF)).withValues(alpha: 0.62),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: isFav ? const Color(0xFFB81D24) : const Color(0xFF2D3F73), width: 2),
                                  ),
                                  child: Text(
                                    stampText,
                                    style: TextStyle(
                                      fontFamily: Ember.titleFont,
                                      fontSize: h * 0.095,
                                      height: 1.05,
                                      letterSpacing: 1.4,
                                      color: isFav ? const Color(0xFFB81D24) : const Color(0xFF2D3F73),
                                    ),
                                  ),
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
      ),
    ),
    );
  }
}

class _BarcodePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = _ink.withValues(alpha: 0.72);
    const pattern = [2.5, 2.0, 1.0, 3.0, 3.5, 2.0, 1.5, 3.5, 2.0, 2.5];
    var y = 0.0;
    var i = 0;
    while (y < size.height) {
      final h = pattern[i % pattern.length];
      if (i.isEven) canvas.drawRect(Rect.fromLTWH(0, y, size.width, math.min(h, size.height - y)), p);
      y += h;
      i++;
    }
  }

  @override
  bool shouldRepaint(_BarcodePainter old) => false;
}

class _StubPainter extends CustomPainter {
  _StubPainter({required this.outlined, required this.stock});

  final bool outlined;
  final _TicketStock stock;
  final palette = Ember.palette;

  static final Map<Size, Path> _shapeCache = {};

  Path _shape(Size s) => _shapeCache.putIfAbsent(s, () {
        final corner = s.height * 0.075;
        final notch = s.height * 0.11;
        final body = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(corner)));
        final bites = Path()
          ..addOval(Rect.fromCircle(center: Offset(0, s.height / 2), radius: notch))
          ..addOval(Rect.fromCircle(center: Offset(s.width, s.height / 2), radius: notch));
        final p = Path.combine(PathOperation.difference, body, bites);
        if (_shapeCache.length > 32) _shapeCache.clear();
        return p;
      });

  @override
  void paint(Canvas canvas, Size size) {
    final shape = _shape(size);
    // Paper drop shadow (subtle at rest, elevated + theme glow on focus)
    canvas.drawPath(
      shape.shift(Offset(outlined ? 0 : 2, outlined ? 8 : 4)),
      Paint()
        ..color = Colors.black.withValues(alpha: outlined ? 0.52 : 0.32)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, outlined ? 12 : 6),
    );
    if (outlined) {
      canvas.drawPath(
        shape,
        Paint()
          ..color = Ember.accent.withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
      );
    }

    // Two-tone vintage ticket paper
    final tearX = size.width * _StubCard.tear;
    canvas.save();
    canvas.clipPath(shape);
    canvas.drawRect(Rect.fromLTWH(0, 0, tearX, size.height), Paint()..color = stock.paper);
    canvas.drawRect(Rect.fromLTWH(tearX, 0, size.width - tearX, size.height), Paint()..color = stock.paperRight);
    canvas.restore();

    // Vintage printed inner frame
    final insetX = size.height * 0.14;
    final insetY = size.height * 0.055;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTRB(insetX, insetY, size.width - insetX, size.height - insetY), const Radius.circular(4)),
      Paint()
        ..color = stock.trim.withValues(alpha: 0.36)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    // Tear perforation
    final dash = Paint()
      ..color = stock.trim.withValues(alpha: 0.85)
      ..strokeWidth = 1.6;
    for (var y = size.height * 0.08; y < size.height * 0.92; y += 8) {
      canvas.drawLine(Offset(tearX, y), Offset(tearX, math.min(y + 4.5, size.height * 0.92)), dash);
    }

    if (outlined) {
      canvas.drawPath(
        shape,
        Paint()
          ..color = Ember.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8,
      );
    }
  }

  @override
  bool shouldRepaint(_StubPainter old) => old.outlined != outlined || old.stock != stock || !identical(old.palette, palette);
}
