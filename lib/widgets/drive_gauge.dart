import 'package:flutter/material.dart';

import '../api/seerr_client.dart';
import '../theme/ember.dart';

/// Live 5 TB Media Drive storage gauge bar (amber > 82%, red > 92%).
class DriveGauge extends StatelessWidget {
  const DriveGauge({super.key, required this.storage, this.loading = false});

  final DriveStorage? storage;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final s = storage;
    if (s == null && !loading) return const SizedBox.shrink();

    final level = s?.level ?? DriveLevel.ok;
    const amber = Color(0xFFF2A93B);
    const red = Color(0xFFE85050);

    final labelColor = switch (level) {
      DriveLevel.ok => Ember.accent,
      DriveLevel.warn => amber,
      DriveLevel.crit => red,
    };

    final fillGradient = switch (level) {
      DriveLevel.ok => LinearGradient(colors: [Ember.accent, Ember.accent]),
      DriveLevel.warn => LinearGradient(colors: [Ember.accent, amber]),
      DriveLevel.crit => const LinearGradient(colors: [amber, red]),
    };

    final statsText = s == null ? 'Checking storage…' : '${s.freeText} free  ·  ${s.usedText} / ${s.totalText} (${s.pct.round()}%)';
    final frac = s == null ? 0.0 : (s.pct / 100.0).clamp(0.02, 1.0);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.28), blurRadius: 16, offset: const Offset(0, 6))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'MEDIA DRIVE',
                style: TextStyle(
                  fontFamily: Ember.textFont,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.6,
                  color: labelColor,
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  statsText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: Ember.textFont,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Ember.text,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 7,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: Colors.white.withValues(alpha: 0.12)),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AnimatedFractionallySizedBox(
                      duration: const Duration(milliseconds: 450),
                      curve: Curves.easeOut,
                      widthFactor: frac,
                      heightFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: fillGradient,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
