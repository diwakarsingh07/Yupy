// Online lyrics providers.
//
// A music source plugin usually brings its own lyrics. When it has none, the
// app asks these public services with the song title, artist and length, and
// shows the first LRC text it gets back. Every provider is free and needs no
// account; the user turns them on or off in Settings → Lyrics.

import 'dart:convert';
import 'dart:io';

import '../net/proxy.dart';
import 'lrc.dart' as lrc;
import 'models.dart' as m;

/// What a provider needs to look a song up.
class LyricsQuery {
  const LyricsQuery({
    required this.title,
    required this.artist,
    this.album = '',
    this.durationMs = 0,
    this.videoId = '',
  });

  final String title, artist, album;

  /// Length in milliseconds; 0 when unknown.
  final int durationMs;

  /// YouTube video id, when the song comes from a YouTube source.
  final String videoId;

  int get seconds => (durationMs / 1000).round();
}

/// One public lyrics service, identified by [id] in prefs.
class LyricsProvider {
  const LyricsProvider(this.id, this.name, this._fetch);

  /// Stable id stored in prefs, e.g. `lrclib`.
  final String id;

  /// Name shown in Settings. Brand names stay untranslated.
  final String name;
  final Future<String?> Function(LyricsQuery q) _fetch;

  /// LRC text for [q], or null when this service has nothing usable.
  Future<m.Lyrics?> fetch(LyricsQuery q) async {
    if (q.title.trim().isEmpty) return null;
    final String? text;
    try {
      text = await _fetch(q).timeout(const Duration(seconds: 8));
    } catch (_) {
      // A provider being down or slow must not hide lyrics from the next one.
      return null;
    }
    if (text == null || text.trim().isEmpty) return null;
    // Timed lines only: untimed text can't follow the song.
    if (lrc.parseLrc(text).isEmpty) return null;
    return m.Lyrics(lrc: text);
  }
}

/// Every provider, in the order they are tried.
const lyricsProviders = [
  LyricsProvider('betterlyrics', 'BetterLyrics', _betterLyrics),
  LyricsProvider('betterlyrics-portato', 'BetterLyrics Portato', _portato),
  LyricsProvider('youlyplus', 'YouLyPlus', _youLyPlus),
  LyricsProvider('lrclib', 'LrcLib', _lrclib),
  LyricsProvider('kugou', 'KuGou', _kuGou),
  LyricsProvider('unison', 'Unison', _unison),
  LyricsProvider('simpmusic', 'SimpMusic', _simpMusic),
  LyricsProvider('megalobiz', 'Megalobiz', _megalobiz),
];

/// Providers that work without a key or a YouTube video id, on by default.
const defaultLyricsProviders = [
  'betterlyrics',
  'youlyplus',
  'lrclib',
  'kugou',
  'unison',
  'megalobiz',
];

LyricsProvider? lyricsProviderById(String id) {
  for (final p in lyricsProviders) {
    if (p.id == id) return p;
  }
  return null;
}

/// Tries [enabled] in order and returns the first lyrics it finds.
/// Providers run one after another: the answer is usually the first one.
Future<m.Lyrics?> fetchOnlineLyrics(LyricsQuery q, List<String> enabled) async {
  for (final id in enabled) {
    final l = await lyricsProviderById(id)?.fetch(q);
    if (l != null) return l;
  }
  return null;
}

// ───── HTTP ─────

const _userAgent =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

Future<String?> _http(
  String url, {
  Map<String, String> headers = const {},
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 5)
    ..userAgent = _userAgent;
  final proxy = systemProxy();
  if (proxy != null) client.findProxy = proxy.findProxy;
  try {
    final req = await client.getUrl(Uri.parse(url));
    headers.forEach(req.headers.set);
    final res = await req.close().timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return null;
    return await res.transform(utf8.decoder).join();
  } finally {
    client.close(force: true);
  }
}

Future<Object?> _httpJson(
  String url, {
  Map<String, String> headers = const {},
}) async {
  final body = await _http(url, headers: headers);
  if (body == null) return null;
  try {
    return jsonDecode(body);
  } catch (_) {
    return null;
  }
}

String _q(String s) => Uri.encodeQueryComponent(s);

// ───── Providers ─────

/// BetterLyrics API, word-timed TTML.
Future<String?> _betterLyrics(LyricsQuery q) async {
  final d = await _httpJson(
    'https://api.betterlyrics.org/getLyrics'
    '?s=${_q(q.title)}&a=${_q(q.artist)}'
    '${q.album.isEmpty ? '' : '&al=${_q(q.album)}'}'
    '${q.seconds <= 0 ? '' : '&d=${q.seconds}'}',
  );
  final ttml = d is Map ? '${d['ttml'] ?? ''}' : '';
  return ttml.isEmpty ? null : ttmlToLrc(ttml);
}

/// BetterLyrics Portato (QQ Music). Needs an API key on the server side, so it
/// only answers for songs the service already cached.
Future<String?> _portato(LyricsQuery q) async {
  final d = await _httpJson(
    'https://api.betterlyrics.org/qq/getLyrics'
    '?s=${_q(q.title)}&a=${_q(q.artist)}'
    '${q.seconds <= 0 ? '' : '&d=${q.seconds}'}',
  );
  final text = d is Map ? '${d['lyrics'] ?? ''}' : '';
  if (text.isEmpty) return null;
  final qrc = text.contains('<') || (text.contains('[') && text.contains(','));
  return qrc ? qrcToLrc(text) : text;
}

/// YouLyPlus (LyricsPlus) backend.
Future<String?> _youLyPlus(LyricsQuery q) async {
  for (final host in [
    'lyricsplus.binimum.org',
    'lyricsplus.atomix.one',
    'lyricsplus.prjktla.my.id',
  ]) {
    final d = await _httpJson(
      'https://$host/v2/lyrics/get?title=${_q(q.title)}&artist=${_q(q.artist)}'
      '${q.album.isEmpty ? '' : '&album=${_q(q.album)}'}'
      '${q.seconds <= 0 ? '' : '&duration=${q.seconds}'}',
    );
    final rows = d is Map ? d['lyrics'] : null;
    if (rows is! List) continue;
    final lines = <(int, String)>[];
    for (final r in rows) {
      if (r is! Map) continue;
      final t = r['time'];
      final text = '${r['text'] ?? ''}';
      if (t is! num || text.trim().isEmpty) continue;
      lines.add((t.toInt(), text));
    }
    if (lines.isNotEmpty) return timedLinesToLrc(lines);
  }
  return null;
}

/// LRCLIB.
Future<String?> _lrclib(LyricsQuery q) async {
  final base =
      'https://lrclib.net/api/get?track_name=${_q(q.title)}'
      '&artist_name=${_q(q.artist)}'
      '${q.album.isEmpty ? '' : '&album_name=${_q(q.album)}'}'
      '${q.seconds <= 0 ? '' : '&duration=${q.seconds}'}';
  final d = await _httpJson(base);
  String? pick(Object? r) {
    if (r is! Map) return null;
    final synced = '${r['syncedLyrics'] ?? ''}';
    if (synced.isNotEmpty) return synced;
    return null; // plain texts have no timing
  }

  final hit = pick(d);
  if (hit != null) return hit;
  final search = await _httpJson(
    'https://lrclib.net/api/search?q=${_q('${q.artist} ${q.title}')}',
  );
  if (search is List) {
    for (final r in search) {
      final hit = pick(r);
      if (hit != null) return hit;
    }
  }
  return null;
}

/// KuGou: search the song, find a lyric candidate, download LRC.
Future<String?> _kuGou(LyricsQuery q) async {
  final search = await _httpJson(
    'http://mobilecdn.kugou.com/api/v3/search/song?format=json'
    '&keyword=${_q('${q.title} ${q.artist}')}&page=1&pagesize=5&showtype=1',
  );
  final info = search is Map
      ? (search['data'] is Map ? (search['data'] as Map)['info'] : null)
      : null;
  if (info is! List) return null;
  for (final song in info.take(3)) {
    if (song is! Map) continue;
    final hash = '${song['hash'] ?? ''}';
    if (hash.isEmpty) continue;
    final found = await _httpJson(
      'https://krcs.kugou.com/search?ver=1&man=yes&client=mobi&hash=$hash',
    );
    final cands = found is Map ? found['candidates'] : null;
    if (cands is! List || cands.isEmpty) continue;
    final c = cands.first;
    if (c is! Map) continue;
    final id = '${c['id'] ?? ''}', key = '${c['accesskey'] ?? ''}';
    if (id.isEmpty || key.isEmpty) continue;
    final d = await _httpJson(
      'https://lyrics.kugou.com/download?ver=1&client=pc'
      '&id=$id&accesskey=$key&fmt=lrc&charset=utf8',
    );
    final content = d is Map ? '${d['content'] ?? ''}' : '';
    if (content.isEmpty) continue;
    try {
      return _stripBom(utf8.decode(base64Decode(content)));
    } catch (_) {
      continue;
    }
  }
  return null;
}

/// Unison (Better Lyrics). Returns LRC or TTML.
Future<String?> _unison(LyricsQuery q) async {
  final d = await _httpJson(
    'https://unison.betterlyrics.org/lyrics?song=${_q(q.title)}'
    '&artist=${_q(q.artist)}'
    '${q.album.isEmpty ? '' : '&album=${_q(q.album)}'}'
    '${q.seconds <= 0 ? '' : '&duration=${q.seconds}'}'
    '${q.videoId.isEmpty ? '' : '&v=${_q(q.videoId)}'}',
  );
  final data = d is Map ? d['data'] : null;
  if (data is! Map) return null;
  final text = '${data['lyrics'] ?? ''}';
  if (text.isEmpty) return null;
  return switch ('${data['format']}') {
    'ttml' => ttmlToLrc(text),
    'lrc' => text,
    _ => null,
  };
}

/// SimpMusic lyrics API. Only answers its own app, and only for YouTube ids.
Future<String?> _simpMusic(LyricsQuery q) async {
  if (q.videoId.isEmpty) return null;
  final d = await _httpJson(
    'https://api-lyrics.simpmusic.org/v1/${_q(q.videoId)}',
  );
  final rows = d is Map ? d['data'] : null;
  if (rows is! List) return null;
  for (final r in rows) {
    if (r is! Map) continue;
    final synced = '${r['syncedLyrics'] ?? ''}';
    if (synced.isNotEmpty) return synced;
  }
  return null;
}

/// Megalobiz.
Future<String?> _megalobiz(LyricsQuery q) async {
  final found = await _httpJson(
    'https://api.megalobiz.com/api/public/v1/search?title=${_q(q.title)}'
    '&artist=${_q(q.artist)}&limit=5'
    '${q.seconds <= 0 ? '' : '&duration=${q.seconds}'}',
  );
  final results = found is Map ? found['results'] : null;
  if (results is! List || results.isEmpty) return null;
  for (final r in results.take(3)) {
    if (r is! Map) continue;
    final id = '${r['id'] ?? ''}';
    if (id.isEmpty) continue;
    final d = await _httpJson(
      'https://api.megalobiz.com/api/public/v1/lrc/$id',
    );
    if (d is Map) {
      final raw = '${d['lrc'] ?? ''}';
      if (raw.isNotEmpty) return raw;
      // Older records carry line timings only.
      final rows = d['lines'];
      if (rows is List) {
        final out = <(int, String)>[];
        for (final r in rows) {
          if (r is! Map) continue;
          final ms = r['time_ms'], text = '${r['text'] ?? ''}';
          if (ms is! num || text.trim().isEmpty) continue;
          out.add((ms.toInt(), text));
        }
        if (out.isNotEmpty) return timedLinesToLrc(out);
      }
    }
  }
  return null;
}

String _stripBom(String s) => s.startsWith('\uFEFF') ? s.substring(1) : s;

// ───── Format conversion ─────

String _stamp(int ms) {
  final m = ms ~/ 60000, s = (ms % 60000) ~/ 1000, rest = ms % 1000;
  return '[${m.toString().padLeft(2, '0')}:'
      '${s.toString().padLeft(2, '0')}.${rest.toString().padLeft(3, '0')}]';
}

/// Builds LRC text from (start in ms, text) pairs.
String timedLinesToLrc(List<(int, String)> lines) {
  final b = StringBuffer();
  for (final (start, text) in lines) {
    if (text.trim().isEmpty) continue;
    b.writeln('${_stamp(start)}${text.trim()}');
  }
  return b.toString();
}

/// Converts Apple-style TTML (`<p begin="...">`) into LRC. Word timing inside
/// a line is dropped; the line start is kept.
String ttmlToLrc(String ttml) {
  final lines = <(int, String)>[];
  final re = RegExp(r'<p\b[^>]*\bbegin="([^"]+)"[^>]*>(.*?)</p>', dotAll: true);
  for (final m in re.allMatches(ttml)) {
    final start = _ttmlTime(m[1]!);
    if (start == null) continue;
    final text = _xmlText(m[2]!);
    if (text.isEmpty) continue;
    lines.add((start, text));
  }
  lines.sort((a, b) => a.$1.compareTo(b.$1));
  return timedLinesToLrc(lines);
}

/// Converts QRC (`[start,duration]text...`) into LRC.
String qrcToLrc(String qrc) {
  final lines = <(int, String)>[];
  for (final row in qrc.split(RegExp(r'\r?\n'))) {
    final m = RegExp(r'^\[(\d+),(\d+)\](.*)$').firstMatch(row.trim());
    if (m == null) continue;
    // QRC puts each word in its own bracket; keep the plain text parts.
    final text = m[3]!
        .split(RegExp(r'\(\d+,\d+\)'))
        .join()
        .replaceAll(RegExp(r'<\d+,\d+,\d+>'), '')
        .trim();
    if (text.isEmpty) continue;
    lines.add((int.parse(m[1]!), text));
  }
  return timedLinesToLrc(lines);
}

int? _ttmlTime(String v) {
  v = v.trim();
  if (v.isEmpty) return null;
  final parts = v.split(':');
  if (parts.length == 3) {
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final s = double.tryParse(parts[2]);
    if (h == null || m == null || s == null) return null;
    return ((h * 3600 + m * 60 + s) * 1000).round();
  }
  final s = double.tryParse(v.replaceAll('s', ''));
  return s == null ? null : (s * 1000).round();
}

/// Text inside a TTML paragraph, without tags or word timings.
String _xmlText(String xml) {
  var s = xml.replaceAll(RegExp(r'<[^>]*>'), '');
  s = s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&')
      .replaceAll(RegExp(r'[\r\n]+'), ' ')
      .trim();
  return s.replaceAll(RegExp(r'\s{2,}'), ' ');
}
