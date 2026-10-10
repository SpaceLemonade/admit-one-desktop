import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// A straight left-to-right or top-to-bottom gradient, drawn once into a thin strip of pixels and
/// then stretched over its box like any picture.
///
/// Why not a plain [LinearGradient]: on Linux the graphics engine works a gradient with several
/// colour stops out again for every pixel of every frame, and a full-window one cost about 60 ms a
/// frame here while a page was sliding (measured: the stutter on opening a title vanished with the
/// page's two gradients removed). A stretched strip looks the same and costs next to nothing.
class BakedGradient extends StatelessWidget {
  const BakedGradient({super.key, required this.colors, required this.stops, this.vertical = false});

  final List<Color> colors;
  final List<double> stops;

  /// Top to bottom; otherwise left to right.
  final bool vertical;

  static final Map<String, ui.Image> _strips = {};
  static const int _steps = 512;

  ui.Image _strip() {
    final key = '$vertical ${colors.map((c) => c.toARGB32()).join(',')} ${stops.join(',')}';
    return _strips.putIfAbsent(key, () {
      final recorder = ui.PictureRecorder();
      final w = vertical ? 1.0 : _steps.toDouble(), h = vertical ? _steps.toDouble() : 1.0;
      final shader = ui.Gradient.linear(Offset.zero, vertical ? Offset(0, h) : Offset(w, 0), colors, Float64List.fromList(stops).toList());
      Canvas(recorder).drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..shader = shader);
      return recorder.endRecording().toImageSync(w.toInt(), h.toInt());
    });
  }

  @override
  Widget build(BuildContext context) => RawImage(image: _strip(), fit: BoxFit.fill, filterQuality: FilterQuality.low);
}
