// User downloads: songs saved to a folder with their lyrics, kept until the user removes them.
// They are separate from the caches: clearing a cache or changing the cache limit never touches them.
//
// Layout: <dir>/<Artist - Title [hash]>.<ext> for the audio, the same name with .lrc for the lyrics,
// and index.json listing each saved song (track data, file names, stream info) so the app can play it
// offline. Writes go to a .tmp file first and then rename, so a failed download leaves no half file.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../music/models.dart' as m;
import '../net/proxy.dart';

/// One saved song: the audio file, optional lyrics file and the info needed to play it.
class DownloadEntry {
  DownloadEntry({
    required this.key,
    required this.track,
    required this.at,
    required this.file,
    required this.size,
    required this.lyricsFile,
    required this.lyricsSize,
    required this.stream,
  });

  /// [Track.key] of the saved song.
  final String key;
  final m.Track track;
  final DateTime at;

  /// Audio file name inside the downloads folder.
  final String file;
  final int size;

  /// Lyrics file name inside the downloads folder; empty when the song has no saved lyrics.
  String lyricsFile;
  int lyricsSize;

  /// Stream info from the download (type, quality, bitRate, ReplayGain).
  final m.AudioStream stream;

  bool get hasLyrics => lyricsFile.isNotEmpty;
  int get bytes => size + lyricsSize;

  Map<String, Object?> toJson() => {
    'key': key,
    'track': track.toJson(),
    'at': at.millisecondsSinceEpoch,
    'file': file,
    'size': size,
    'lyricsFile': lyricsFile,
    'lyricsSize': lyricsSize,
    'type': stream.type,
    'quality': stream.quality,
    'bitRate': stream.bitRate,
    'peak': stream.peak,
    'gain': stream.gain,
    'albumPeak': stream.albumPeak,
    'albumGain': stream.albumGain,
  };
}

class DownloadStore {
  DownloadStore({
    required this.dir,
    this.idleTimeout = const Duration(seconds: 60),
    DateTime Function()? now,
    HttpClient? http,
  }) : _now = now ?? DateTime.now,
       _http = http ?? _createHttp();

  /// Folder holding the audio files, lyrics files and index.json.
  String dir;

  /// Longest wait for response headers or between two chunks.
  final Duration idleTimeout;
  final DateTime Function() _now;
  final HttpClient _http;

  bool _disposed = false;
  bool _loaded = false;
  bool _saving = false;
  bool _savePending = false;
  final Map<String, DownloadEntry> _entries = {};
  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// Fires after the list of downloads changes (saved, lyrics added, removed).
  Stream<void> get changes => _changes.stream;

  static HttpClient _createHttp() {
    final c = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      // No maxConnectionsPerHost: through a proxy to https, queued requests can hang (see image_cache.dart).
      ..userAgent =
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
          'AppleWebKit/537.36 (KHTML, like Gecko) '
          'Chrome/131.0.0.0 Safari/537.36';
    final proxy = systemProxy();
    if (proxy != null) c.findProxy = proxy.findProxy;
    return c;
  }

  /// Saved songs, newest first.
  List<DownloadEntry> get entries =>
      _entries.values.toList()..sort((a, b) => b.at.compareTo(a.at));

  int get count => _entries.length;
  int get totalBytes => _entries.values.fold(0, (s, e) => s + e.bytes);

  bool has(String key) => _entries.containsKey(key);
  DownloadEntry? entry(String key) => _entries[key];

  /// Reads index.json (once). Missing or broken entries are dropped.
  Future<void> load() async {
    if (_loaded || _disposed) return;
    _loaded = true;
    try {
      final f = File(p.join(dir, 'index.json'));
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || j['v'] != 1 || j['entries'] is! List) return;
      for (final raw in j['entries'] as List) {
        if (raw is! Map) continue;
        final key = raw['key'];
        final file = raw['file'];
        final track = raw['track'];
        final at = raw['at'];
        if (key is! String ||
            key.isEmpty ||
            file is! String ||
            file.isEmpty ||
            p.basename(file) != file ||
            track is! Map ||
            at is! int) {
          continue;
        }
        final audio = File(p.join(dir, file));
        if (!await audio.exists()) continue;
        final lf = raw['lyricsFile'];
        var lyricName = lf is String && p.basename(lf) == lf ? lf : '';
        var lyricSize = 0;
        if (lyricName.isNotEmpty) {
          final lyrics = File(p.join(dir, lyricName));
          if (await lyrics.exists()) {
            lyricSize = await lyrics.length();
          } else {
            lyricName = '';
          }
        }
        final size = raw['size'] is int
            ? raw['size'] as int
            : await audio.length();
        _entries[key] = DownloadEntry(
          key: key,
          track: m.Track.fromJson(Map<String, dynamic>.from(track)),
          at: DateTime.fromMillisecondsSinceEpoch(at),
          file: file,
          size: size,
          lyricsFile: lyricName,
          lyricsSize: lyricSize,
          stream: m.AudioStream(
            url: '',
            type: '${raw['type'] ?? ''}',
            quality: '${raw['quality'] ?? ''}',
            bitRate: (raw['bitRate'] as num?)?.toInt() ?? 0,
            size: size,
            peak: (raw['peak'] as num?)?.toDouble() ?? 0,
            gain: (raw['gain'] as num?)?.toDouble() ?? 0,
            albumPeak: (raw['albumPeak'] as num?)?.toDouble() ?? 0,
            albumGain: (raw['albumGain'] as num?)?.toDouble() ?? 0,
          ),
        );
      }
    } catch (e) {
      debugPrint('downloads load: $e');
    }
    _emit();
  }

  /// Local audio stream for a saved song, or null when it isn't downloaded (or the file is gone).
  Future<m.AudioStream?> audio(String key) async {
    final e = _entries[key];
    if (e == null || _disposed) return null;
    final f = File(p.join(dir, e.file));
    try {
      if (!await f.exists()) {
        await remove(key);
        return null;
      }
      final ext = p.extension(e.file).replaceFirst('.', '').toLowerCase();
      return m.AudioStream(
        url: Uri.file(f.path).toString(),
        type: e.stream.type.isNotEmpty ? e.stream.type : ext,
        quality: e.stream.quality,
        bitRate: e.stream.bitRate,
        size: e.size,
        peak: e.stream.peak,
        gain: e.stream.gain,
        albumPeak: e.stream.albumPeak,
        albumGain: e.stream.albumGain,
      );
    } catch (_) {
      return null;
    }
  }

  /// Saved lyrics text (LRC) for a song, or null when none is downloaded.
  Future<String?> lyrics(String key) async {
    final e = _entries[key];
    if (e == null || e.lyricsFile.isEmpty) return null;
    try {
      final f = File(p.join(dir, e.lyricsFile));
      if (!await f.exists()) return null;
      final text = await f.readAsString();
      return text.trim().isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }

  /// Downloads [stream]'s audio file and saves the song in the index. [lyrics] is the LRC text to
  /// save beside it (skipped when empty). Returns true when the audio file was saved.
  Future<bool> add(
    m.Track track,
    m.AudioStream stream, {
    String lyrics = '',
    void Function(int received, int total)? onProgress,
  }) async {
    if (_disposed) return false;
    final key = track.key;
    if (_entries.containsKey(key)) return true;
    final uri = Uri.tryParse(stream.url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final hash = sha1.convert(utf8.encode(key)).toString().substring(0, 8);
    final tmp = File(p.join(dir, '.$hash.tmp'));
    try {
      await Directory(dir).create(recursive: true);
      final fetched = await _fetch(stream, tmp, onProgress);
      if (fetched == null || _disposed) {
        await _deleteSafe(tmp);
        return false;
      }
      final base = _baseName(track, hash);
      final name = '$base.${fetched.$1}';
      final dest = File(p.join(dir, name));
      await tmp.rename(dest.path);

      var lyricName = '';
      var lyricSize = 0;
      if (lyrics.trim().isNotEmpty) {
        final lf = File(p.join(dir, '$base.lrc'));
        try {
          await lf.writeAsString(lyrics, flush: true);
          lyricName = '$base.lrc';
          lyricSize = await lf.length();
        } catch (_) {
          lyricName = '';
          lyricSize = 0;
        }
      }

      _entries[key] = DownloadEntry(
        key: key,
        track: track,
        at: _now(),
        file: name,
        size: fetched.$2,
        lyricsFile: lyricName,
        lyricsSize: lyricSize,
        stream: m.AudioStream(
          url: '',
          type: stream.type,
          quality: stream.quality,
          bitRate: stream.bitRate,
          size: fetched.$2,
          peak: stream.peak,
          gain: stream.gain,
          albumPeak: stream.albumPeak,
          albumGain: stream.albumGain,
        ),
      );
      await _saveIndex();
      _emit();
      return true;
    } catch (e) {
      debugPrint('download: $e');
      await _deleteSafe(tmp);
      return false;
    }
  }

  /// Saves lyrics for an already downloaded song. Returns true when written.
  Future<bool> setLyrics(String key, String text) async {
    final e = _entries[key];
    if (e == null || _disposed || text.trim().isEmpty) return false;
    final name = '${p.basenameWithoutExtension(e.file)}.lrc';
    try {
      final f = File(p.join(dir, name));
      await f.writeAsString(text, flush: true);
      e.lyricsFile = name;
      e.lyricsSize = await f.length();
      await _saveIndex();
      _emit();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Deletes the audio file, lyrics file and index record of a saved song.
  Future<void> remove(String key) async {
    final e = _entries.remove(key);
    if (e == null) return;
    await _deleteSafe(File(p.join(dir, e.file)));
    if (e.lyricsFile.isNotEmpty) {
      await _deleteSafe(File(p.join(dir, e.lyricsFile)));
    }
    await _saveIndex();
    _emit();
  }

  /// Moves every saved song to [newDir] and uses it from now on. Returns true when the folder changed.
  Future<bool> setDir(String newDir) async {
    if (_disposed) return false;
    final normalized = p.normalize(newDir.trim());
    if (normalized.isEmpty || p.equals(dir, normalized)) return false;
    try {
      await Directory(normalized).create(recursive: true);
      for (final e in _entries.values) {
        await _moveFile(
          File(p.join(dir, e.file)),
          File(p.join(normalized, e.file)),
        );
        if (e.lyricsFile.isNotEmpty) {
          await _moveFile(
            File(p.join(dir, e.lyricsFile)),
            File(p.join(normalized, e.lyricsFile)),
          );
        }
      }
      await _deleteSafe(File(p.join(dir, 'index.json')));
      dir = normalized;
      await _saveIndex();
      _emit();
      return true;
    } catch (e) {
      debugPrint('downloads dir: $e');
      return false;
    }
  }

  static Future<void> _moveFile(File from, File to) async {
    try {
      if (!await from.exists()) return;
      await to.parent.create(recursive: true);
      if (await to.exists()) await to.delete();
      try {
        await from.rename(to.path);
      } on FileSystemException {
        // Different drive or mount: copy, then remove the old file.
        await from.copy(to.path);
        await from.delete();
      }
    } on FileSystemException {
      // A locked or missing file: the next load drops the missing entry.
    }
  }

  /// Deletes all saved songs and their lyrics.
  Future<void> clear() async {
    final list = _entries.values.toList();
    _entries.clear();
    for (final e in list) {
      await _deleteSafe(File(p.join(dir, e.file)));
      if (e.lyricsFile.isNotEmpty) {
        await _deleteSafe(File(p.join(dir, e.lyricsFile)));
      }
    }
    await _saveIndex();
    _emit();
  }

  void dispose() {
    _disposed = true;
    _http.close(force: true);
    _changes.close();
  }

  // ── Download ──

  /// Downloads the audio to [tmp]. Returns (extension, byte count) or null on failure.
  Future<(String, int)?> _fetch(
    m.AudioStream s,
    File tmp, [
    void Function(int received, int total)? onProgress,
  ]) async {
    IOSink? sink;
    void closeSink() {
      final out = sink;
      sink = null;
      if (out != null) out.close().ignore();
    }

    try {
      final uri = Uri.parse(s.url);
      final req = await _http.getUrl(uri);
      for (final e in s.headers.entries) {
        req.headers.set(e.key, e.value);
      }
      final res = await req.close().timeout(idleTimeout);
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>();
        return null;
      }
      final mime = res.headers.contentType?.mimeType.toLowerCase() ?? '';
      if (_unsupportedMime(mime)) {
        await res.drain<void>();
        return null;
      }
      final ext = _ext(s, uri, mime);
      await tmp.parent.create(recursive: true);
      final out = tmp.openWrite();
      sink = out;
      var written = 0;
      final total = res.contentLength > 0 ? res.contentLength : 0;
      final done = Completer<void>();
      final body = res.timeout(idleTimeout);
      body.listen(
        (chunk) {
          written += chunk.length;
          out.add(chunk);
          onProgress?.call(written, total);
        },
        onError: (Object e, StackTrace st) {
          if (!done.isCompleted) done.completeError(e, st);
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      await done.future;
      await out.flush();
      await out.close();
      sink = null;
      if (_disposed || written <= 0) return null;
      if (res.contentLength > 0 && written != res.contentLength) return null;
      return (ext, written);
    } catch (e) {
      debugPrint('download fetch: $e');
      return null;
    } finally {
      closeSink();
    }
  }

  static bool _unsupportedMime(String mime) =>
      mime == 'text/html' ||
      mime == 'text/plain' ||
      mime == 'application/json' ||
      mime == 'application/vnd.apple.mpegurl' ||
      mime == 'application/x-mpegurl' ||
      mime == 'audio/mpegurl' ||
      mime == 'application/dash+xml';

  static String _ext(m.AudioStream s, Uri uri, String mime) {
    String clean(String raw) {
      final v = raw.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
      return RegExp(r'^[a-z0-9]{1,8}$').hasMatch(v) ? v : '';
    }

    final fromType = clean(s.type);
    if (fromType.isNotEmpty) return fromType;
    final fromPath = clean(p.extension(uri.path));
    if (fromPath.isNotEmpty) return fromPath;
    return switch (mime) {
      'audio/mpeg' => 'mp3',
      'audio/flac' || 'audio/x-flac' => 'flac',
      'audio/mp4' || 'audio/x-m4a' => 'm4a',
      'audio/ogg' => 'ogg',
      'audio/wav' || 'audio/x-wav' => 'wav',
      'audio/aac' => 'aac',
      'audio/opus' => 'opus',
      'audio/webm' => 'webm',
      _ => 'audio',
    };
  }

  /// "Artist - Title [hash]", safe for Windows, macOS and Linux file names.
  static String _baseName(m.Track t, String hash) {
    final artist = t.artistNames.trim();
    final title = t.name.trim();
    var name = [
      if (artist.isNotEmpty) artist,
      if (title.isNotEmpty) title,
    ].join(' - ');
    name = name
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    while (name.endsWith('.') || name.endsWith(' ')) {
      name = name.substring(0, name.length - 1);
    }
    if (name.length > 70) {
      // Keep the last code point whole when cutting a surrogate pair
      final cut = name.codeUnitAt(69);
      name = (cut >= 0xD800 && cut <= 0xDBFF)
          ? name.substring(0, 69).trim()
          : name.substring(0, 70).trim();
    }
    if (name.isEmpty) name = 'track';
    return '$name [$hash]';
  }

  // ── Index ──

  Future<void> _saveIndex() async {
    if (_disposed) return;
    if (_saving) {
      _savePending = true;
      return;
    }
    _saving = true;
    try {
      do {
        _savePending = false;
        await Directory(dir).create(recursive: true);
        final text = jsonEncode({
          'v': 1,
          'entries': [for (final e in _entries.values) e.toJson()],
        });
        final tmp = File(p.join(dir, 'index.json.tmp'));
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(p.join(dir, 'index.json'));
      } while (_savePending && !_disposed);
    } catch (e) {
      debugPrint('downloads index: $e');
    } finally {
      _saving = false;
    }
  }

  void _emit() {
    if (!_disposed && !_changes.isClosed) _changes.add(null);
  }

  Future<void> _deleteSafe(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // Already deleted or locked; the next load drops the missing entry
    }
  }
}
