import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/settings.dart';
import '../app/trailers.dart';
import '../app/form_factor.dart';
import '../theme/ember.dart';
import '../widgets/seerr_setup.dart';
import '../widgets/theme_picker.dart';
import '../widgets/top_bar.dart';
import 'approve_code.dart';
import 'change_password.dart';

/// Settings, one per row. Up and Down move between rows; Left and Right change the value of the
/// row in focus (Enter also flips a switch or steps to the next choice); Esc goes back. Every
/// change is saved as it is made. The rows marked as following the account (languages, subtitles,
/// next episode) are also sent to the server, so the TV and Jellyfin's other apps use the same choice.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  /// Languages offered for audio and subtitles: Jellyfin's three-letter code and a name.
  static const languages = <(String, String)>[
    ('eng', 'English'),
    ('spa', 'Spanish'),
    ('fre', 'French'),
    ('ger', 'German'),
    ('ita', 'Italian'),
    ('por', 'Portuguese'),
    ('jpn', 'Japanese'),
    ('kor', 'Korean'),
    ('chi', 'Chinese'),
  ];

  static String _languageName(String code) => languages.where((l) => l.$1 == code).firstOrNull?.$2 ?? code.toUpperCase();

  /// The language [step] places along from [code]; a code not in the list counts as before the first.
  static String _languageAfter(String code, int step) {
    final i = languages.indexWhere((l) => l.$1 == code);
    return languages[((i < 0 ? (step > 0 ? -1 : 0) : i) + step) % languages.length].$1;
  }

  static const _skipNames = {SegmentSkip.off: 'Off', SegmentSkip.ask: 'Ask me', SegmentSkip.auto: 'Skip'};

  static _Row _skipRow(String title, String note, SegmentSkip value, ValueChanged<SegmentSkip> set) => _Row(
    title: title,
    note: note,
    value: _skipNames[value]!,
    onStep: (step) => set(SegmentSkip.values[(value.index + step).clamp(0, SegmentSkip.values.length - 1)]),
    canStepDown: value.index > 0,
    canStepUp: value.index < SegmentSkip.values.length - 1,
  );

  /// Added to the note of a setting that is kept on the server.
  static const _everywhere = ' Applies on every device signed in to this account.';

  static String _delay(int ms) => ms == 0 ? 'None' : '${ms > 0 ? '+' : '−'}${ms.abs()} ms';

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  JellyfinClient? _api;
  SeerrClient? _seerr;
  StreamSubscription<void>? _seerrSub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final api = AppScope.of(context).client.value;
    if (!identical(api, _api)) {
      _seerrSub?.cancel();
      _seerrSub = null;
      _api = api;
      _seerr = api == null ? null : SeerrClient.forApi(api);
      if (_seerr != null) {
        _seerrSub = _seerr!.configChanges.listen((_) {
          if (mounted) setState(() {});
        });
        unawaited(_seerr!.init().then((_) {
          if (mounted) setState(() {});
        }));
      }
    }
  }

  @override
  void dispose() {
    _seerrSub?.cancel();
    super.dispose();
  }

  Future<void> _openSeerrSetup(BuildContext context, SeerrClient seerr) async {
    await showSeerrSettingsDialog(context, seerr);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.settings;
    final t = Theme.of(context).textTheme;
    final api = scope.client.value;
    final seerr = _seerr;
    final seerrConnected = seerr?.configured ?? false;
    Widget section(String title) => Padding(padding: const EdgeInsets.fromLTRB(16, 26, 16, 8), child: Text(title.toUpperCase(), style: t.bodyMedium!.copyWith(color: Ember.accent, fontWeight: FontWeight.w800, letterSpacing: 1.2, fontSize: 12)));
    _Row toggle(String title, String note, bool value, ValueChanged<bool> set, {bool autofocus = false}) =>
        _Row(title: title, note: note, value: value ? 'On' : 'Off', autofocus: autofocus, onStep: (step) => set(step > 0), onActivate: () => set(!value), isSwitch: true, switchOn: value);

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop()},
      child: Scaffold(
        body: ListenableBuilder(
          listenable: s,
          builder: (context, _) => FocusTraversalGroup(
            child: ListView(
              padding: EdgeInsets.fromLTRB(phoneLayout ? 0 : 54, phoneLayout ? 4 : (TopBarHost.isHosting(context) ? 10 : 40), phoneLayout ? 0 : 54, 48),
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(padding: const EdgeInsets.only(left: 16), child: Text('SETTINGS', style: t.displayMedium!.copyWith(fontSize: phoneLayout ? 34 : null))),
                        section('Sound'),
                        _Row(
                          title: 'Audio delay',
                          note: 'Plays the sound later (+) or earlier (−) than the picture, in steps of ${Settings.audioDelayStepMs} ms. Use it if voices and lips are out of step.',
                          value: SettingsScreen._delay(s.audioDelayMs),
                          autofocus: true,
                          onStep: (step) => s.audioDelayMs += step * Settings.audioDelayStepMs,
                          canStepDown: s.audioDelayMs > Settings.audioDelayMinMs,
                          canStepUp: s.audioDelayMs < Settings.audioDelayMaxMs,
                        ),
                        _Row(
                          title: 'Audio language',
                          note: 'The track chosen when a film has more than one.${SettingsScreen._everywhere}',
                          value: SettingsScreen._languageName(s.preferredAudioLanguage),
                          onStep: (step) => s.preferredAudioLanguage = SettingsScreen._languageAfter(s.preferredAudioLanguage, step),
                          onActivate: () => s.preferredAudioLanguage = SettingsScreen._languageAfter(s.preferredAudioLanguage, 1),
                        ),
                        section('Subtitles'),
                        toggle('Show subtitles', 'Start every film and episode with subtitles on.${SettingsScreen._everywhere}', s.subtitlesOn, (v) => s.subtitlesOn = v),
                        _Row(
                          title: 'Subtitle language',
                          note: 'The subtitles chosen when they are on.${SettingsScreen._everywhere}',
                          value: SettingsScreen._languageName(s.preferredSubtitleLanguage),
                          onStep: (step) => s.preferredSubtitleLanguage = SettingsScreen._languageAfter(s.preferredSubtitleLanguage, step),
                          onActivate: () => s.preferredSubtitleLanguage = SettingsScreen._languageAfter(s.preferredSubtitleLanguage, 1),
                        ),
                        section(phoneLayout ? 'Playback' : 'Playback and window'),
                        _Row(
                          title: 'Streaming quality',
                          note: 'Original plays every file as it is: best at home. The smaller picture sizes have the server convert the video to fit a slower connection, which needs a server strong enough to do it.',
                          value: s.qualityLabel,
                          onStep: (step) => s.maxStreamingBitrate = Settings.qualityChoices[(s.qualityIndex + step).clamp(0, Settings.qualityChoices.length - 1)].$2,
                          canStepDown: s.qualityIndex > 0,
                          canStepUp: s.qualityIndex < Settings.qualityChoices.length - 1,
                        ),
                        toggle('Play the next episode', 'When an episode ends, start the next one without asking.${SettingsScreen._everywhere}', s.autoPlayNextEpisode, (v) => s.autoPlayNextEpisode = v),
                        SettingsScreen._skipRow('Intros', 'When an episode reaches its opening titles: do nothing, show a Skip button, or skip them without asking. Needs a server that marks them.', s.skipIntros, (v) => s.skipIntros = v),
                        SettingsScreen._skipRow('End credits', 'The same for the credits at the end.', s.skipCredits, (v) => s.skipCredits = v),
                        toggle('Bumper before films', 'Play a short theatre intro before a film that starts from the beginning.', s.playBumper, (v) => s.playBumper = v),
                        // (a phone opens trailers in the YouTube app, and has no window)
                        if (!phoneLayout) toggle('Stream trailers online', canStreamOnline ? 'Play trailers from the internet. When off, only trailers stored on the server are used.' : 'Needs yt-dlp, which is not installed: only trailers stored on the server are used.', s.streamTrailersOnline, (v) => s.streamTrailersOnline = v),
                        if (isMobile) toggle('Picture in picture', 'Leaving the app while a film plays keeps it going in a small window you can move around. When off, the film pauses.', s.pictureInPicture, (v) => s.pictureInPicture = v),
                        if (!phoneLayout) toggle('Start fullscreen', 'Open Admit One filling the whole screen. F11 switches at any time.', s.startFullscreen, (v) => s.startFullscreen = v),
                        section('Theme'),
                        ThemePicker(settings: s),
                        section('Home'),
                        toggle('Hide watched in home rows', 'Leave watched films and finished shows out of My List and the genre rows. Continue watching and Next up are not affected.', s.hideWatchedInRows, (v) => s.hideWatchedInRows = v),
                        section('Integrations'),
                        toggle('Show Explore tab', 'Show the Explore tab in the top bar to discover and request movies and TV shows via Seerr.', s.showExplore, (v) => s.showExplore = v),
                        if (seerr != null)
                          _Row(
                            title: 'Seerr / Jellyseerr',
                            note: seerrConnected ? 'Connected at ${seerr.deriveUrl()}. Stored in your Jellyfin profile.' : 'Connect your Seerr or Jellyseerr server to browse and request titles.',
                            value: seerrConnected ? 'Connected' : 'Not configured',
                            onActivate: () => _openSeerrSetup(context, seerr),
                          ),
                        section('Account'),
                        if (api != null)
                          _Row(
                            title: api.userName == null ? 'Signed in' : 'Signed in as ${api.userName}',
                            note: 'Server: ${api.serverUrl}',
                            value: 'Switch user',
                            onActivate: scope.signOut,
                          ),
                        if (api != null) _Row(title: 'Sign in another device', note: 'Type the Quick Connect code a TV, phone or browser shows on its sign-in screen to sign it in to this account.', value: 'Enter code', onActivate: () => showApproveCode(context, api)),
                        if (api != null) _Row(title: 'Password', note: 'Change the password of this account. You need the current one.', value: 'Change', onActivate: () => showChangePassword(context, api)),
                        _Row(title: 'Reset settings', note: 'Put everything on this page back to how it started.', value: 'Reset', onActivate: s.reset),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One setting: title and note on the left, value on the right. White when it has focus.
class _Row extends StatefulWidget {
  const _Row({required this.title, required this.note, required this.value, this.onStep, this.onActivate, this.autofocus = false, this.canStepDown = true, this.canStepUp = true, this.isSwitch = false, this.switchOn = false});

  final String title;
  final String note;
  final String value;

  /// Left (-1) or Right (+1); null for a row that is only an action.
  final void Function(int step)? onStep;

  /// Enter, Space or a click on the row; null when only Left and Right do anything.
  final VoidCallback? onActivate;
  final bool autofocus;
  final bool canStepDown;
  final bool canStepUp;
  final bool isSwitch;
  final bool switchOn;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _focused = false, _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final strong = _focused ? Ember.groundDeep : Ember.white;
    final soft = _focused ? Ember.groundDeep.withValues(alpha: 0.72) : Ember.textMuted;
    final step = widget.onStep;
    Widget arrow(IconData icon, int direction, bool can) => Opacity(
      opacity: can ? 1 : 0.25,
      child: GestureDetector(
        onTap: can ? () => step!(direction) : null,
        behavior: HitTestBehavior.opaque,
        child: MouseRegion(cursor: can ? SystemMouseCursors.click : SystemMouseCursors.basic, child: Padding(padding: const EdgeInsets.all(6), child: Icon(icon, size: 22, color: strong))),
      ),
    );
    final Widget value;
    if (widget.isSwitch) {
      value = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.value, style: t.labelLarge!.copyWith(color: strong)),
          const SizedBox(width: 12),
          AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 46,
            height: 26,
            padding: const EdgeInsets.all(3),
            alignment: widget.switchOn ? Alignment.centerRight : Alignment.centerLeft,
            decoration: BoxDecoration(color: widget.switchOn ? Ember.accent : (_focused ? Ember.textMuted : Ember.line), borderRadius: BorderRadius.circular(13)),
            child: Container(width: 20, height: 20, decoration: BoxDecoration(color: _focused && !widget.switchOn ? Ember.groundDeep : Ember.white, shape: BoxShape.circle)),
          ),
        ],
      );
    } else if (step != null) {
      value = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          arrow(Icons.chevron_left_rounded, -1, widget.canStepDown),
          SizedBox(width: 132, child: Text(widget.value, textAlign: TextAlign.center, style: t.labelLarge!.copyWith(color: strong))),
          arrow(Icons.chevron_right_rounded, 1, widget.canStepUp),
        ],
      );
    } else {
      value = Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(border: Border.all(color: _focused ? Ember.groundDeep : Ember.line), borderRadius: BorderRadius.circular(18)),
        child: Text(widget.value, style: t.labelLarge!.copyWith(color: strong)),
      );
    }
    return Semantics(
      label: '${widget.title}: ${widget.value}',
      child: FocusableActionDetector(
        autofocus: widget.autofocus,
        mouseCursor: widget.onActivate == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
        shortcuts: {
          if (step != null && widget.canStepDown) const SingleActivator(LogicalKeyboardKey.arrowLeft): const _StepIntent(-1),
          if (step != null && widget.canStepUp) const SingleActivator(LogicalKeyboardKey.arrowRight): const _StepIntent(1),
          // at either end of a range Left and Right do nothing, rather than wander off the row
          if (step != null && !widget.canStepDown) const SingleActivator(LogicalKeyboardKey.arrowLeft): const DoNothingIntent(),
          if (step != null && !widget.canStepUp) const SingleActivator(LogicalKeyboardKey.arrowRight): const DoNothingIntent(),
          if (widget.onActivate != null) ...const {SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.space): ActivateIntent()},
        },
        actions: {
          _StepIntent: CallbackAction<_StepIntent>(onInvoke: (i) => step?.call(i.step)),
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onActivate?.call()),
        },
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onFocusChange: (has) {
          if (has) Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 160), alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
        },
        child: GestureDetector(
          onTap: widget.onActivate,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(color: _focused ? Ember.white : (_hovered ? Ember.raised : Colors.transparent), borderRadius: BorderRadius.circular(12)),
            // a phone has no room beside the words for a value with arrows: it goes under them
            child: phoneLayout && !widget.isSwitch
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title, style: t.titleLarge!.copyWith(fontSize: 17, color: strong)),
                      const SizedBox(height: 2),
                      Text(widget.note, style: t.bodyMedium!.copyWith(color: soft)),
                      const SizedBox(height: 10),
                      value,
                    ],
                  )
                : Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title, style: t.titleLarge!.copyWith(fontSize: phoneLayout ? 17 : 18, color: strong)),
                      const SizedBox(height: 2),
                      Text(widget.note, style: t.bodyMedium!.copyWith(color: soft)),
                    ],
                  ),
                ),
                SizedBox(width: phoneLayout ? 14 : 24),
                value,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StepIntent extends Intent {
  const _StepIntent(this.step);
  final int step;
}
