import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/cache/downloads.dart';
import 'package:yesplaymusic/music/models.dart';

void main() {
  late Directory tmp;
  late HttpServer server;
  late String baseUrl;
  late Uint8List payload;
  late int statusCode;
  late String contentType;

  String dlDir() => p.join(tmp.path, 'downloads');

  DownloadStore makeStore() => DownloadStore(
    dir: dlDir(),
    http: HttpClient(),
    now: () => DateTime(2026, 12, 15),
  );

  final track = const Track(
    id: 'a1',
    name: 'Song / Name',
    source: 'demo',
    artists: [Artist(id: 'x', name: 'Artist')],
    duration: 1000,
  );

  AudioStream stream() =>
      AudioStream(url: '$baseUrl/song', type: 'mp3', bitRate: 320);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('ypm_downloads_');
    payload = Uint8List.fromList(List.generate(2048, (i) => i % 251));
    statusCode = HttpStatus.ok;
    contentType = 'audio/mpeg';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://127.0.0.1:${server.port}';
    server.listen((req) async {
      req.response.statusCode = statusCode;
      req.response.headers.set(HttpHeaders.contentTypeHeader, contentType);
      if (statusCode == HttpStatus.ok) {
        req.response.contentLength = payload.length;
        req.response.add(payload);
      }
      await req.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    tmp.deleteSync(recursive: true);
  });

  test(
    'saves the audio file and lyrics, plays back and reloads from disk',
    () async {
      final store = makeStore();
      await store.load();
      expect(
        await store.add(track, stream(), lyrics: '[00:01.00]Hello\n'),
        isTrue,
      );
      expect(store.has(track.key), isTrue);
      expect(store.count, 1);

      final a = await store.audio(track.key);
      expect(a, isNotNull);
      expect(a!.url.startsWith('file:'), isTrue);
      final audioFile = File.fromUri(Uri.parse(a.url));
      expect(audioFile.readAsBytesSync(), payload);
      expect(p.basename(audioFile.path), startsWith('Artist - Song _ Name ['));
      expect(p.basename(audioFile.path), endsWith('.mp3'));
      expect(await store.lyrics(track.key), '[00:01.00]Hello\n');
      expect(store.totalBytes, payload.length + 16);
      store.dispose();

      final again = makeStore();
      await again.load();
      expect(again.has(track.key), isTrue);
      expect(again.count, 1);
      expect((await again.audio(track.key)), isNotNull);
      expect(await again.lyrics(track.key), '[00:01.00]Hello\n');

      await again.remove(track.key);
      expect(again.count, 0);
      expect(audioFile.existsSync(), isFalse);
      expect(await again.audio(track.key), isNull);
      expect(await again.lyrics(track.key), isNull);
      again.dispose();
    },
  );

  test('a failed download saves nothing', () async {
    statusCode = HttpStatus.internalServerError;
    final store = makeStore();
    await store.load();
    expect(await store.add(track, stream(), lyrics: 'x'), isFalse);
    expect(store.count, 0);
    expect(store.has(track.key), isFalse);
    expect(await store.audio(track.key), isNull);
    final dir = Directory(dlDir());
    if (dir.existsSync()) {
      expect(
        dir.listSync().where(
          (e) => !p.basename(e.path).startsWith('index.json'),
        ),
        isEmpty,
      );
    }
    store.dispose();
  });

  test('an HTML error page is not saved as audio', () async {
    contentType = 'text/html';
    final store = makeStore();
    await store.load();
    expect(await store.add(track, stream()), isFalse);
    expect(store.count, 0);
    store.dispose();
  });
}
