import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/ember.dart';

/// The Admit One logo: a cinema marquee, ADMIT ONE inside a ring of bulbs. Drawn rather than
/// pictured, so it stays sharp at any size and its bulbs can run (see [SplashCurtain]).
class MarqueeLogo extends StatelessWidget {
  const MarqueeLogo({super.key, required this.height, this.reveal = 1, this.chase, this.words = 1});

  /// The sign's height; its width follows ([aspect] times as wide).
  final double height;

  /// How many of the bulbs are switched on, 0 to 1, in order round the sign from the top left.
  final double reveal;

  /// When set, the running lights: every third bulb is dark, and the dark ones step clockwise
  /// once for each whole number. Null leaves every bulb lit.
  final double? chase;

  /// How strongly ADMIT ONE shows, 0 to 1.
  final double words;

  /// Width over height.
  static const aspect = 1000 / 280;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Admit One',
      image: true,
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size(height * aspect, height),
            painter: _MarqueePainter(reveal: reveal, chase: chase, words: words),
          ),
        ),
      ),
    );
  }
}

class _MarqueePainter extends CustomPainter {
  _MarqueePainter({required this.reveal, required this.chase, required this.words});

  final double reveal;
  final double? chase;
  final double words;

  /// The theme it was drawn in: a new theme draws it again.
  final palette = Ember.palette;

  static const _lit = Color(0xFFFFC27A);
  static const _dark = Color(0xFF5C4B32);

  // Bebas Neue's capitals are 0.7 of its em.
  static const _capPerEm = 0.7;

  static final List<Offset> _smallBulbs = _track(inset: 32, spacing: 72);
  static final List<Offset> _largeBulbs = _track(inset: 28, spacing: 40);
  static TextPainter? _wordCache;
  static Object? _wordPalette;
  static double? _wordAlpha;

  static TextPainter _painterFor(double alpha) {
    final p = Ember.palette;
    if (_wordCache != null && identical(_wordPalette, p) && _wordAlpha == alpha) {
      return _wordCache!;
    }
    const cap = 124.0;
    final tp = TextPainter(
      text: TextSpan(
        text: 'ADMIT ONE',
        style: TextStyle(
          fontFamily: Ember.titleFont,
          fontSize: cap / _capPerEm,
          letterSpacing: 10,
          height: 1,
          color: Ember.text.withValues(alpha: alpha),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    _wordPalette = p;
    _wordAlpha = alpha;
    _wordCache = tp;
    return tp;
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Laid out on a 1000 x 280 sign, then scaled to fit.
    final k = size.height / 280;
    canvas.scale(k);
    final sign = RRect.fromLTRBR(3, 3, 997, 277, const Radius.circular(28));
    canvas.drawRRect(sign, Paint()..color = Ember.ground);
    canvas.drawRRect(sign, Paint()
      ..color = Ember.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6);

    // Small signs get fewer, bigger bulbs, so they still read as bulbs and not as dust.
    final small = size.height < 90;
    final bulbs = small ? _smallBulbs : _largeBulbs;
    final r = small ? 13.0 : 7.0;
    Paint? glow;
    final on = Paint()..color = _lit;
    final off = Paint()..color = _dark;
    final step = chase?.floor() ?? 0;
    for (var i = 0; i < bulbs.length; i++) {
      final shown = i < reveal * bulbs.length;
      final lit = shown && (chase == null || (i - step) % 3 != 0);
      if (lit && chase != null) {
        glow ??= Paint()
          ..color = _lit.withValues(alpha: 0.45)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 1.2);
        canvas.drawCircle(bulbs[i], r * 1.6, glow);
      }
      canvas.drawCircle(bulbs[i], r, lit ? on : off);
    }

    if (words <= 0) return;
    const cap = 124.0;
    final text = _painterFor(words.clamp(0, 1).toDouble());
    // The capitals sit in the middle of the sign: baseline half a cap height below centre.
    // (The tracking after the last letter is taken off so the words centre on their ink.)
    final baseline = text.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    text.paint(canvas, Offset(500 - (text.width - 10) / 2, 140 + cap / 2 - baseline));
  }

  /// Bulb centres, clockwise from the top left, evenly spaced along each side of a rectangle
  /// [inset] in from the sign's edge.
  static List<Offset> _track({required double inset, required double spacing}) {
    final x0 = inset + 3, y0 = inset + 3, x1 = 997 - inset, y1 = 277 - inset;
    final nx = math.max(1, ((x1 - x0) / spacing).round());
    final ny = math.max(1, ((y1 - y0) / spacing).round());
    final dx = (x1 - x0) / nx, dy = (y1 - y0) / ny;
    return [
      for (var i = 0; i < nx; i++) Offset(x0 + i * dx, y0),
      for (var j = 0; j < ny; j++) Offset(x1, y0 + j * dy),
      for (var i = nx; i > 0; i--) Offset(x0 + i * dx, y1),
      for (var j = ny; j > 0; j--) Offset(x0, y0 + j * dy),
    ];
  }

  @override
  bool shouldRepaint(_MarqueePainter old) => old.reveal != reveal || old.chase != chase || old.words != words || !identical(old.palette, palette);
}

/// The splash: the marquee on the olive ground as the app opens. Its bulbs switch on round the
/// sign, then run, then the whole thing fades into the app, which has been starting underneath.
/// About a second and a half; skipped when the system asks for less motion.
class SplashCurtain extends StatefulWidget {
  const SplashCurtain({super.key, required this.child});

  final Widget child;

  @override
  State<SplashCurtain> createState() => _SplashCurtainState();
}

class _SplashCurtainState extends State<SplashCurtain> with SingleTickerProviderStateMixin {
  static const _length = Duration(milliseconds: 1500);
  late final _clock = AnimationController(vsync: this, duration: _length);
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _clock.addStatusListener((s) {
      if (s == AnimationStatus.completed) setState(() => _done = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_done || _clock.isAnimating) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _done = true;
    } else {
      _clock.forward();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        IgnorePointer(
          child: AnimatedBuilder(
            animation: _clock,
            builder: (context, _) {
              final ms = _clock.value * _length.inMilliseconds;
              double span(double from, double to) => ((ms - from) / (to - from)).clamp(0.0, 1.0);
              final fade = 1 - Curves.easeIn.transform(span(1100, 1500));
              final curtain = ColoredBox(
                color: Ember.ground,
                child: LayoutBuilder(
                  builder: (context, box) {
                    final width = math.min(box.maxWidth * 0.8, 600.0);
                    return Center(
                      child: MarqueeLogo(
                        height: width / MarqueeLogo.aspect,
                        reveal: span(0, 450),
                        chase: ms / 90, // a step every 90 ms
                        words: Curves.easeOut.transform(span(150, 500)),
                      ),
                    );
                  },
                ),
              );
              return fade >= 1 ? curtain : FadeTransition(opacity: AlwaysStoppedAnimation(fade), child: curtain);
            },
          ),
        ),
      ],
    );
  }
}
