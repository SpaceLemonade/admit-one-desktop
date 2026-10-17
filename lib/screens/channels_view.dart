import 'dart:async';

import 'package:flutter/material.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/channels.dart';
import '../app/disk_cache.dart';
import '../app/genres.dart';
import '../app/programme.dart';
import '../app/form_factor.dart';
import '../theme/ember.dart';
import '../widgets/ember_button.dart';
import '../widgets/poster_card.dart';

/// Channels: one per genre. Picking one plays its films and shows one after another, unwatched
/// first, without stopping (see [Channel]); Esc in the player leaves it. Coming back, a line
/// says what was on, with a button to carry on watching that channel from where it was left.
///
/// Fills the space it is given and scrolls itself. [onOpenItem] opens a title's page (from the
/// "what was on" line).
class ChannelsView extends StatefulWidget {
  const ChannelsView({super.key, required this.onOpenItem});

  final void Function(BaseItem item) onOpenItem;

  @override
  State<ChannelsView> createState() => _ChannelsViewState();
}

class _ChannelsViewState extends State<ChannelsView> {
  late final JellyfinClient _api = AppScope.of(context).api;
  late final Future<List<BaseItem>> _genres = _loadGenres();

  Channel? _channel; // the channel last watched, kept so it can carry on where it was
  BaseItem? _lastOn; // what was playing on it when the programme was left
  BaseItem? _tuning; // the genre being started, while its first title loads
  String? _problem;

  Future<List<BaseItem>> _loadGenres() async {
    final (views, _) = await _api.fromCache(_api.userViews);
    final (genres, fromCache) = await _api.fromCache(() => loadGenres(_api, views));
    if (fromCache) unawaited(loadGenres(_api, views).then<void>((_) {}, onError: (_) {}));
    return genres;
  }

  /// Start [genre]'s channel, or carry on with the last one ([carryOn]: the title that was on
  /// plays again from where it was left, then the channel goes on).
  Future<void> _watch(BaseItem genre, {bool carryOn = false}) async {
    if (_tuning != null) return;
    final channel = carryOn && _channel?.genre.id == genre.id ? _channel! : Channel(_api, genre);
    setState(() {
      _tuning = genre;
      _problem = null;
    });
    List<ProgrammeStep> first;
    try {
      final last = _lastOn;
      first = carryOn && last != null ? [FilmStep(last, resume: true, bumper: false)] : await channel.nextBlock();
    } on Object {
      first = const [];
    }
    if (!mounted) return;
    if (first.isEmpty) {
      setState(() {
        _tuning = null;
        _problem = "Nothing to play on ${genre.name}.";
      });
      return;
    }
    setState(() => _tuning = null);
    final last = await playProgramme(context, first, more: channel.nextBlock, onNowPlaying: (it) => _lastOn = it);
    if (!mounted) return;
    setState(() {
      _channel = channel;
      _lastOn = last ?? _lastOn;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return FutureBuilder<List<BaseItem>>(
      future: _genres,
      builder: (context, snap) {
        final genres = snap.data;
        if (genres == null) {
          return Center(child: snap.hasError ? Text("Couldn't load the channels.", style: t.bodyLarge) : const CircularProgressIndicator(color: Ember.accent));
        }
        if (genres.isEmpty) return Center(child: Text('No genres on this server, so no channels.', style: t.bodyLarge));
        final channel = _channel, lastOn = _lastOn;
        return LayoutBuilder(
          builder: (context, box) {
            // (a phone: three across, the channel's name on its art instead of a caption)
            final side = phoneLayout ? gutter(0) - 6 : 42.0;
            final columns = (box.maxWidth / (phoneLayout ? 130 : 190)).floor().clamp(3, 8);
            final cardWidth = (box.maxWidth - 2 * side) / columns - 12;
            final cardHeight = cardWidth * 3 / 2;
            final captionRoom = phoneLayout ? 0 : 44;
            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(gutter(54), phoneLayout ? 14 : 8, gutter(54), 14),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(phoneLayout ? 'Pick a channel: its films and shows play one after another, unwatched first.' : 'Pick a channel: its films and shows play one after another, unwatched first. Esc leaves.', style: t.bodyLarge?.copyWith(color: Ember.textMuted)),
                        if (channel != null && lastOn != null) ...[
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('Last on ${channel.genre.name}: ${_titleOf(lastOn)}', style: t.titleLarge),
                              EmberButton(label: 'Carry on watching', icon: Icons.play_arrow_rounded, primary: true, autofocus: true, onPressed: () => _watch(channel.genre, carryOn: true)),
                              EmberButton(label: 'More Info', onPressed: () => widget.onOpenItem(lastOn.isEpisode && lastOn.seriesId != null ? BaseItem(id: lastOn.seriesId!, name: lastOn.seriesName ?? '', type: 'Series') : lastOn)),
                            ],
                          ),
                        ],
                        if (_problem != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_problem!, style: t.bodyLarge?.copyWith(color: Ember.accent, fontWeight: FontWeight.w700))),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, 0, side, 40),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, childAspectRatio: (cardWidth + 12) / (cardHeight + 12 + captionRoom)),
                    delegate: SliverChildBuilderDelegate(
                      childCount: genres.length,
                      (context, i) {
                        final g = genres[i];
                        final tuning = _tuning?.id == g.id;
                        return PosterCard(
                          item: g,
                          height: cardHeight,
                          captionMode: phoneLayout ? CaptionMode.never : CaptionMode.focused,
                          autofocus: i == 0 && lastOn == null,
                          imageUrl: _api.posterUrl(g, maxHeight: artPixels(context, cardHeight)),
                          caption: g.name,
                          overlayLabel: tuning ? 'Tuning in…' : (g.type == 'Genre' || phoneLayout ? g.name : null),
                          subcaption: tuning ? 'Tuning in…' : 'Channel',
                          onOpen: () => _watch(g),
                        );
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  static String _titleOf(BaseItem it) => it.isEpisode ? '${it.seriesName ?? ''} ${it.episodeCode ?? ''}'.trim() : it.name;
}
