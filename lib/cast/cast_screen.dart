import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_scope.dart';
import '../app/disk_cache.dart';
import '../theme/ember.dart';
import '../widgets/baked_gradient.dart';
import '../widgets/ember_button.dart';
import '../player/sleep_timer.dart';
import 'cast_controller.dart';

/// The remote control for what is playing on the cast device: where it is, play and pause, skip
/// back and forward, stop, and the device's volume. Leaving this screen leaves the video playing.
class CastScreen extends StatefulWidget {
  const CastScreen({super.key});

  @override
  State<CastScreen> createState() => _CastScreenState();
}

class _CastScreenState extends State<CastScreen> {
  CastController? _cast;
  double? _dragging; // seconds, while the position slider is held
  bool _sawActive = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final cast = AppScope.of(context).cast;
    if (cast != _cast) {
      _cast?.removeListener(_changed);
      _cast = cast..addListener(_changed);
      _sawActive = cast.active;
    }
  }

  @override
  void dispose() {
    _cast?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final cast = _cast!;
    if (cast.active) _sawActive = true;
    // the video ended (or was stopped) without an error to show: nothing left to control
    if (_sawActive && !cast.active && !cast.switching && !cast.loading && cast.error == null && mounted) {
      _sawActive = false;
      Navigator.of(context).maybePop();
    }
  }

  /// The list of subtitle tracks for what is playing: pick one, or turn them off.
  Future<void> _chooseSubtitles(BuildContext context, CastController cast) => _choose(context, 'Subtitles on the TV', [
        ('Off', cast.activeSubtitle == null, () => cast.setSubtitle(null)),
        for (final s in cast.subtitles) (s.label.isEmpty ? 'Track ${s.streamIndex}' : s.label, s == cast.activeSubtitle, () => cast.setSubtitle(s)),
      ]);

  /// The sleep timer's choices: stop after a while, or at the end of what is playing.
  Future<void> _chooseSleep(BuildContext context, CastController cast) {
    final current = cast.sleep?.choice ?? SleepChoice.off;
    final episode = cast.item?.isEpisode ?? false;
    return _choose(context, 'Sleep timer', [
      for (final c in SleepChoice.values) (c.label(episode: episode), c == current, () => cast.setSleep(c)),
    ]);
  }

  /// A small list to pick one from: (label, is the current one, what picking it does).
  Future<void> _choose(BuildContext context, String title, List<(String, bool, VoidCallback)> choices) {
    final t = Theme.of(context).textTheme;
    Widget row(String label, bool selected, VoidCallback onTap, {bool autofocus = false}) => Material(
          color: Colors.transparent,
          child: ListTile(
            autofocus: autofocus,
            onTap: () {
              onTap();
              Navigator.of(context, rootNavigator: true).pop();
            },
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            focusColor: const Color(0x33FFFFFF),
            hoverColor: const Color(0x1AFFFFFF),
            leading: Icon(selected ? Icons.check_rounded : null, color: Ember.accent),
            title: Text(label, style: t.labelLarge?.copyWith(color: Ember.white, fontSize: 16)),
          ),
        );
    return showDialog<void>(
      context: context,
      barrierColor: const Color(0xAA000000),
      builder: (_) => Dialog(
        backgroundColor: Ember.raised,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420, maxHeight: 520),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 22, 12, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Text(title, style: t.titleLarge)),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [for (final (label, selected, pick) in choices) row(label, selected, pick, autofocus: selected)],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _clock(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}' : '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final cast = scope.cast;
    final t = Theme.of(context).textTheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.backspace): () => Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.keyK): cast.togglePlay,
      },
      child: Scaffold(
        body: ListenableBuilder(
          listenable: cast,
          builder: (context, _) {
            final item = cast.item;
            final backdrop = item == null ? null : scope.client.value?.backdropUrl(item, maxWidth: 1920);
            final total = cast.duration;
            final position = cast.position;
            final seconds = _dragging ?? position.inMilliseconds / 1000;
            final max = total == null ? 0.0 : total.inMilliseconds / 1000;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (backdrop != null)
                  Opacity(opacity: 0.28, child: Image(image: cachedImage(backdrop.toString()), fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink())),
                BakedGradient(vertical: true, colors: [Ember.ground.withValues(alpha: 0.4), Ember.ground], stops: [0, 0.92]),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.cast_connected_rounded, size: 18, color: Ember.accent),
                              const SizedBox(width: 8),
                              Text(
                                (cast.connected ? 'Casting to ${cast.device?.name ?? 'your TV'}' : 'Not connected').toUpperCase(),
                                style: t.labelLarge?.copyWith(color: Ember.accent, letterSpacing: 2.2, fontSize: 13),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Text(
                            cast.title ?? (cast.error != null ? "That didn't play" : 'Nothing is playing'),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontFamily: Ember.titleFont, fontSize: 56, height: 1.0, color: Ember.white),
                          ),
                          if (cast.subtitle != null) ...[
                            const SizedBox(height: 8),
                            Text(cast.subtitle!, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleLarge?.copyWith(color: Ember.text, fontWeight: FontWeight.w500)),
                          ],
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 24,
                            child: Text(
                              cast.error ?? (cast.buffering ? 'Getting it ready on the TV…' : (cast.active && !cast.playing ? 'Paused' : '')),
                              style: t.bodyLarge?.copyWith(color: cast.error != null ? Ember.accent : Ember.textMuted),
                            ),
                          ),
                          const SizedBox(height: 18),
                          SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: Ember.accent,
                              inactiveTrackColor: Ember.line,
                              thumbColor: Ember.white,
                              overlayColor: Ember.accent.withValues(alpha: 0.2),
                              trackHeight: 5,
                            ),
                            child: Slider(
                              value: max <= 0 ? 0 : seconds.clamp(0, max).toDouble(),
                              max: max <= 0 ? 1 : max,
                              onChanged: !cast.active || max <= 0 ? null : (v) => setState(() => _dragging = v),
                              onChangeEnd: (v) {
                                setState(() => _dragging = null);
                                unawaited(cast.seekTo(Duration(milliseconds: (v * 1000).round())));
                              },
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 22),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(_clock(Duration(milliseconds: (seconds * 1000).round())), style: t.bodyLarge?.copyWith(color: Ember.textMuted)),
                                Text(total == null ? '' : _clock(total), style: t.bodyLarge?.copyWith(color: Ember.textMuted)),
                              ],
                            ),
                          ),
                          const SizedBox(height: 22),
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            alignment: WrapAlignment.center,
                            children: [
                              EmberButton(icon: Icons.replay_10_rounded, tooltip: 'Back 10 seconds', onPressed: cast.active ? () => cast.seekBy(const Duration(seconds: -10)) : null),
                              EmberButton(
                                autofocus: true,
                                primary: true,
                                icon: cast.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                label: cast.playing ? 'Pause' : 'Play',
                                busy: cast.buffering,
                                onPressed: cast.active ? cast.togglePlay : null,
                              ),
                              EmberButton(icon: Icons.forward_30_rounded, tooltip: 'Forward 30 seconds', onPressed: cast.active ? () => cast.seekBy(const Duration(seconds: 30)) : null),
                              if (cast.next != null) EmberButton(icon: Icons.skip_next_rounded, label: cast.next!.episodeCode ?? 'Next', tooltip: 'Next episode: ${cast.next!.name}', onPressed: cast.playNext),
                              if (cast.subtitles.isNotEmpty)
                                EmberButton(
                                  icon: cast.activeSubtitle == null ? Icons.subtitles_off_outlined : Icons.subtitles_rounded,
                                  label: cast.activeSubtitle == null ? 'Subtitles' : 'Subtitles: ${cast.activeSubtitle!.language?.toUpperCase() ?? 'on'}',
                                  onPressed: () => _chooseSubtitles(context, cast),
                                ),
                              EmberButton(
                                icon: cast.sleep == null ? Icons.bedtime_outlined : Icons.bedtime_rounded,
                                label: cast.sleepLabel ?? 'Sleep timer',
                                tooltip: cast.sleep == null ? null : 'Sleep timer',
                                onPressed: cast.active ? () => _chooseSleep(context, cast) : null,
                              ),
                              EmberButton(icon: Icons.stop_rounded, label: 'Stop', onPressed: cast.active ? cast.stop : null),
                              EmberButton(
                                icon: Icons.cast_rounded,
                                label: 'Disconnect',
                                onPressed: () async {
                                  await cast.disconnect();
                                  if (context.mounted) await Navigator.of(context).maybePop();
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 26),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 380),
                            child: Row(
                              children: [
                                Icon(Icons.volume_down_rounded, color: Ember.textMuted),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(activeTrackColor: Ember.text, inactiveTrackColor: Ember.line, thumbColor: Ember.white, trackHeight: 3),
                                    child: Slider(value: cast.volume.clamp(0, 1), onChanged: cast.connected ? cast.setVolume : null),
                                  ),
                                ),
                                Icon(Icons.volume_up_rounded, color: Ember.textMuted),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
