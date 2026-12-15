import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../app/disk_cache.dart';
import '../app/form_factor.dart';
import '../screens/title_screen.dart';
import '../theme/ember.dart';
import 'ember_button.dart';
import 'seerr_shelf.dart';

/// Opens [SeerrRequestDialog] for [item], allowing 1-click movie/TV season requesting or opening
/// an already-owned title in Jellyfin.
Future<void> showSeerrRequestDialog(
  BuildContext context, {
  required SeerrClient seerr,
  required SeerrItem item,
  DriveStorage? initialDrive,
  void Function(SeerrItem item)? onRequested,
  void Function(BaseItem libraryItem)? onOpenLibrary,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: const Color(0xD108080A),
    builder: (_) => SeerrRequestDialog(
      seerr: seerr,
      item: item,
      initialDrive: initialDrive,
      onRequested: onRequested,
      onOpenLibrary: onOpenLibrary,
    ),
  );
}

class _SeasonPick {
  _SeasonPick({required this.seasonNumber, required this.existingStatus}) : selected = existingStatus == 0;

  final int seasonNumber;
  final int existingStatus;
  bool selected;

  bool get existing => existingStatus >= 2;
}

/// Interactive preview & 1-click request dialog for a Seerr movie or TV series.
class SeerrRequestDialog extends StatefulWidget {
  const SeerrRequestDialog({
    super.key,
    required this.seerr,
    required this.item,
    this.initialDrive,
    this.onRequested,
    this.onOpenLibrary,
  });

  final SeerrClient seerr;
  final SeerrItem item;
  final DriveStorage? initialDrive;
  final void Function(SeerrItem item)? onRequested;
  final void Function(BaseItem libraryItem)? onOpenLibrary;

  @override
  State<SeerrRequestDialog> createState() => _SeerrRequestDialogState();
}

class _SeerrRequestDialogState extends State<SeerrRequestDialog> {
  SeerrDetails? _details;
  late RadarrInfo? _radarr = widget.item.isTv ? null : widget.seerr.cachedRadarrInfo;
  late DriveStorage? _drive = widget.initialDrive;
  List<_SeasonPick> _seasons = const [];
  bool _requesting = false;
  String? _requestingTarget;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final detFuture = widget.seerr.details(widget.item.mediaType, widget.item.tmdbId).then<SeerrDetails?>((d) => d, onError: (_) => null);
    final driveFuture = widget.seerr.storage(widget.seerr.api);
    final radarrFuture = widget.item.isTv ? Future<RadarrInfo?>.value(null) : widget.seerr.radarrInfo();
    final results = await Future.wait([detFuture, driveFuture, radarrFuture]);
    if (!mounted) return;
    final det = results[0] as SeerrDetails?;
    final drive = results[1] as DriveStorage?;
    final radarr = results[2] as RadarrInfo?;
    setState(() {
      if (drive != null) _drive = drive;
      if (radarr != null) _radarr = radarr;
      if (det != null) {
        _details = det;
        if (det.status > 0) widget.item.status = det.status;
        if (det.jellyfinId.isNotEmpty) widget.item.jellyfinId = det.jellyfinId;
        if (widget.item.isTv && det.seasons.isNotEmpty) {
          _seasons = [
            for (final s in det.seasons) _SeasonPick(seasonNumber: s.seasonNumber, existingStatus: det.seasonStatus[s.seasonNumber] ?? 0),
          ];
        }
      }
    });
  }

  Future<void> _doRequest({
    int? profileId,
    int? serverId,
    String? rootFolder,
    String? qualityLabel,
    String target = 'default',
  }) async {
    if (_requesting) return;
    final it = widget.item;
    if (it.isTv) {
      final chosen = [for (final s in _seasons) if (s.selected && !s.existing) s.seasonNumber];
      if (chosen.isEmpty) {
        setState(() => _error = 'Pick at least one new season first.');
        return;
      }
      setState(() {
        _requesting = true;
        _requestingTarget = target;
        _error = null;
      });
      try {
        await widget.seerr.requestTv(it.tmdbId, chosen);
        if (!mounted) return;
        _onRequestSuccess();
      } on SeerrException catch (e) {
        if (!mounted) return;
        setState(() {
          _requesting = false;
          _requestingTarget = null;
          _error = e.message;
        });
      } on Object {
        if (!mounted) return;
        setState(() {
          _requesting = false;
          _requestingTarget = null;
          _error = 'Request failed.';
        });
      }
      return;
    }

    setState(() {
      _requesting = true;
      _requestingTarget = target;
      _error = null;
    });
    try {
      await widget.seerr.requestMovie(
        it.tmdbId,
        profileId: profileId,
        serverId: serverId,
        rootFolder: rootFolder,
      );
      if (!mounted) return;
      _onRequestSuccess(qualityLabel: qualityLabel);
    } on SeerrException catch (e) {
      if (!mounted) return;
      setState(() {
        _requesting = false;
        _requestingTarget = null;
        _error = e.message;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _requesting = false;
        _requestingTarget = null;
        _error = 'Request failed.';
      });
    }
  }

  void _onRequestSuccess({String? qualityLabel}) {
    widget.item.status = 3;
    final messenger = ScaffoldMessenger.maybeOf(context);
    widget.onRequested?.call(widget.item);
    Navigator.of(context).pop();
    final tag = qualityLabel == null ? '' : ' ($qualityLabel)';
    messenger?.showSnackBar(
      SnackBar(
        content: Text('Requested "${widget.item.title}"$tag — added to Radarr/Sonarr!'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _openInLibrary(String jfId) {
    final stub = BaseItem(
      id: jfId,
      name: widget.item.title,
      type: widget.item.isTv ? 'Series' : 'Movie',
    );
    final nav = Navigator.of(context);
    nav.pop();
    if (widget.onOpenLibrary != null) {
      widget.onOpenLibrary!(stub);
    } else {
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => TitleScreen(stub))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final det = _details;
    final st = (det != null && det.status > 0) ? det.status : it.status;
    final jfId = (det != null && det.jellyfinId.isNotEmpty) ? det.jellyfinId : it.jellyfinId;
    final backdrop = it.backdropUrl ?? det?.backdropUrl;
    final poster = it.posterUrl;
    final overview = (det != null && det.overview.isNotEmpty) ? det.overview : (it.overview.isNotEmpty ? it.overview : 'Loading details…');

    final metaParts = <String>[
      if (it.year.isNotEmpty) it.year,
      if (it.rating > 0) '★ ${it.rating.toStringAsFixed(1)}',
      if (det?.runtime != null && det!.runtime! > 0) '${det.runtime} min',
      if (det?.numberOfSeasons != null && det!.numberOfSeasons! > 0) '${det.numberOfSeasons} ${det.numberOfSeasons == 1 ? 'Season' : 'Seasons'}',
      if (det != null && det.genres.isNotEmpty) det.genres.take(3).join(', '),
    ];

    final canWatch = jfId.isNotEmpty && (st == 5 || st == 4);
    final canRequest = it.isTv ? (st != 5) : (st != 5 && st != 3 && st != 2);

    final drive = _drive;
    final driveColor = switch (drive?.level) {
      DriveLevel.warn => const Color(0xFFF2A93B),
      DriveLevel.crit => const Color(0xFFE85050),
      _ => Ember.textMuted,
    };

    final t = Theme.of(context).textTheme;
    final phone = phoneLayout || MediaQuery.sizeOf(context).width < 680;

    final infoColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                it.isTv ? 'TV SERIES' : 'MOVIE',
                style: TextStyle(
                  fontFamily: Ember.textFont,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.3,
                  color: Ember.text,
                ),
              ),
            ),
            SeerrStatusBadge(status: st, hideUnrequested: true),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          it.title,
          style: t.displayMedium!.copyWith(
            fontFamily: Ember.textFont,
            fontSize: phone ? 24 : 32,
            fontWeight: FontWeight.w800,
            height: 1.12,
            letterSpacing: 0,
            color: Ember.white,
          ),
        ),
        if (metaParts.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            metaParts.join('  ·  '),
            style: TextStyle(
              fontFamily: Ember.textFont,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Ember.accent,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          overview,
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
          style: t.bodyLarge!.copyWith(color: Ember.text),
        ),
        if (_seasons.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'SELECT SEASONS TO REQUEST',
            style: TextStyle(
              fontFamily: Ember.textFont,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.5,
              color: Ember.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in _seasons)
                _SeasonSelectChip(
                  pick: s,
                  onToggle: () => setState(() {
                    _error = null;
                    s.selected = !s.selected;
                  }),
                ),
            ],
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(
            _error!,
            style: TextStyle(
              fontFamily: Ember.textFont,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: const Color(0xFFE85050),
            ),
          ),
        ],
        const SizedBox(height: 18),
        FocusTraversalGroup(
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              if (canWatch)
                EmberButton(
                  label: 'Open in Library',
                  icon: Icons.play_arrow_rounded,
                  primary: true,
                  autofocus: true,
                  onPressed: () => _openInLibrary(jfId),
                ),
              if (canRequest && it.isTv)
                EmberButton(
                  label: _requesting ? 'Requesting…' : 'Request Selected Seasons',
                  icon: Icons.add_rounded,
                  primary: !canWatch,
                  autofocus: !canWatch,
                  busy: _requesting,
                  onPressed: _requesting ? null : _doRequest,
                )
              else if (canRequest && (_radarr?.has4k ?? false)) ...[
                EmberButton(
                  label: (_requesting && _requestingTarget == '1080p') ? 'Requesting…' : 'Request 1080p',
                  icon: Icons.add_rounded,
                  primary: !canWatch,
                  autofocus: !canWatch,
                  busy: _requesting && _requestingTarget == '1080p',
                  onPressed: _requesting
                      ? null
                      : () => _doRequest(
                            profileId: _radarr!.defaultProfileId,
                            serverId: _radarr!.serverId,
                            rootFolder: _radarr!.rootFolder,
                            qualityLabel: '1080p',
                            target: '1080p',
                          ),
                ),
                EmberButton(
                  label: (_requesting && _requestingTarget == '4k') ? 'Requesting…' : 'Request 4K',
                  icon: Icons.add_rounded,
                  primary: false,
                  busy: _requesting && _requestingTarget == '4k',
                  onPressed: _requesting
                      ? null
                      : () => _doRequest(
                            profileId: _radarr!.profile4kId,
                            serverId: _radarr!.serverId,
                            rootFolder: _radarr!.rootFolder,
                            qualityLabel: '4K',
                            target: '4k',
                          ),
                ),
              ] else if (canRequest)
                EmberButton(
                  label: _requesting ? 'Requesting…' : 'Request Movie',
                  icon: Icons.add_rounded,
                  primary: !canWatch,
                  autofocus: !canWatch,
                  busy: _requesting,
                  onPressed: _requesting ? null : _doRequest,
                ),
              EmberButton(
                label: 'Close',
                autofocus: !canWatch && !canRequest,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        if (drive != null) ...[
          const SizedBox(height: 12),
          Text(
            'Media drive: ${drive.freeText} free (${drive.pct.round()}% used)',
            style: TextStyle(
              fontFamily: Ember.textFont,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: driveColor,
            ),
          ),
        ],
      ],
    );

    final posterWidget = Container(
      width: phone ? 96 : 168,
      height: phone ? 144 : 252,
      decoration: BoxDecoration(
        color: Ember.raised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 1.5),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 24, offset: const Offset(0, 10))],
      ),
      clipBehavior: Clip.antiAlias,
      child: poster != null
          ? Image(
              image: cachedImage(poster, maxHeight: artPixels(context, phone ? 144.0 : 252.0)),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Center(
                child: Text(it.title.isEmpty ? '?' : it.title[0].toUpperCase(), style: TextStyle(fontFamily: Ember.titleFont, fontSize: 40, color: Ember.textMuted)),
              ),
            )
          : Center(
              child: Text(it.title.isEmpty ? '?' : it.title[0].toUpperCase(), style: TextStyle(fontFamily: Ember.titleFont, fontSize: 40, color: Ember.textMuted)),
            ),
    );

    return Dialog(
      backgroundColor: Ember.ground,
      insetPadding: EdgeInsets.symmetric(horizontal: phone ? 16 : 40, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: SingleChildScrollView(
          child: Stack(
            children: [
              if (backdrop != null)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 220,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image(
                        image: cachedImage(backdrop, maxWidth: 900),
                        fit: BoxFit.cover,
                        color: const Color(0x6BFFFFFF),
                        colorBlendMode: BlendMode.modulate,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Ember.ground.withValues(alpha: 0.2), Ember.ground],
                            stops: const [0, 0.96],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: EdgeInsets.all(phone ? 20 : 32),
                child: phone
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(child: posterWidget),
                          const SizedBox(height: 18),
                          infoColumn,
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          posterWidget,
                          const SizedBox(width: 28),
                          Expanded(child: infoColumn),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SeasonSelectChip extends StatefulWidget {
  const _SeasonSelectChip({required this.pick, required this.onToggle});

  final _SeasonPick pick;
  final VoidCallback onToggle;

  @override
  State<_SeasonSelectChip> createState() => _SeasonSelectChipState();
}

class _SeasonSelectChipState extends State<_SeasonSelectChip> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.pick;
    final suffix = p.existingStatus == 5 ? ' ✓' : (p.existing ? ' …' : '');
    final label = 'S${p.seasonNumber}$suffix';
    final lit = !p.existing && (_focused || _hovered);

    final Color bg;
    final Color border;
    final Color fg;
    if (p.existing) {
      bg = const Color(0x3826A269);
      border = const Color(0x8026A269);
      fg = const Color(0xFF8FF0A4);
    } else if (lit) {
      bg = Ember.white;
      border = Ember.white;
      fg = Ember.groundDeep;
    } else if (p.selected) {
      bg = Ember.accent.withValues(alpha: 0.24);
      border = Ember.accent;
      fg = Ember.white;
    } else {
      bg = Colors.white.withValues(alpha: 0.08);
      border = Colors.transparent;
      fg = Ember.textMuted;
    }

    return FocusableActionDetector(
      enabled: !p.existing,
      mouseCursor: p.existing ? SystemMouseCursors.basic : SystemMouseCursors.click,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onToggle())},
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      child: GestureDetector(
        onTap: p.existing ? null : widget.onToggle,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: border, width: 1.5),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: Ember.textFont,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}
