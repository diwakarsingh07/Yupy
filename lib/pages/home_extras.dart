// Built-in sections on the Home page: recently played, similar songs and viral music.
// They work with every music source that provides the data (local music included).

import 'package:flutter/widgets.dart';

import '../cache/requests.dart';
import '../data.dart';
import '../l10n/l10n.dart';
import '../music/models.dart' as m;
import '../state.dart';
import 'home_sections.dart' show Shelf;

class HomeExtras extends StatefulWidget {
  const HomeExtras({super.key, required this.source, required this.browse});

  final String source;
  final m.Browse browse;

  @override
  State<HomeExtras> createState() => _HomeExtrasState();
}

class _HomeExtrasState extends State<HomeExtras> {
  String _viralKey = '';
  List<m.Track> _viral = const [];

  static final _viralWord = RegExp(
    r'viral|trending|trend|hot|chart|top|热门|热歌|飙升|流行|排行',
    caseSensitive: false,
  );

  /// The section that holds viral or trending music: a charts section, or one whose title says so.
  m.Section? _viralSection() {
    for (final s in widget.browse.sections) {
      if (s.style == 'charts' &&
          (s.playlists.isNotEmpty || s.tracks.isNotEmpty)) {
        return s;
      }
    }
    for (final s in widget.browse.sections) {
      if (_viralWord.hasMatch(s.title) &&
          (s.tracks.isNotEmpty || s.playlists.isNotEmpty)) {
        return s;
      }
    }
    return null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadViral();
  }

  @override
  void didUpdateWidget(HomeExtras oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.browse != widget.browse ||
        oldWidget.source != widget.source) {
      _loadViral();
    }
  }

  void _loadViral() {
    final s = _viralSection();
    if (s == null) {
      _viralKey = '';
      _viral = const [];
      return;
    }
    if (s.tracks.isNotEmpty) {
      _viralKey = '';
      _viral = s.tracks;
      return;
    }
    // Chart cards: the first chart playlist's tracks are the top entries.
    final p = s.playlists.first;
    final key = '${widget.source}:${p.id}';
    if (key == _viralKey) return;
    _viralKey = key;
    _viral = const [];
    context.appRead.getData(DataReq.playlist(widget.source, p.id)).then((pl) {
      if (!mounted || _viralKey != key) return;
      setState(() => _viral = pl.tracks);
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final recent = [for (final t in app.recentPlayed) ?t.ref];
    final current = app.track;
    final similar = [
      if (app.canSimilar && current.ref != null)
        for (final t in app.similarTo(current) ?? const <Track>[]) ?t.ref,
    ];
    final viral = _viral;
    final sections = <Widget>[];
    if (recent.isNotEmpty) {
      sections.add(
        Shelf(
          src: widget.source,
          section: m.Section(title: l.homeRecentlyPlayed, tracks: recent),
        ),
      );
    }
    if (similar.isNotEmpty) {
      sections.add(
        Shelf(
          src: widget.source,
          section: m.Section(
            title: l.homeSimilarSongs,
            subtitle: l.npSimilarTo(current.title),
            tracks: similar,
          ),
        ),
      );
    }
    if (viral.isNotEmpty) {
      sections.add(
        Shelf(
          src: widget.source,
          section: m.Section(title: l.homeViral, tracks: viral),
        ),
      );
    }
    if (sections.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final s in sections)
          Padding(padding: const EdgeInsets.only(top: 48), child: s),
      ],
    );
  }
}
