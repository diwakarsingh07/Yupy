import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/music/lyrics_providers.dart';
import 'package:yesplaymusic/music/lrc.dart' as lrc;

void main() {
  test('timedLinesToLrc writes LRC timestamps', () {
    final out = timedLinesToLrc([
      (6047, 'Hello, it\'s me'),
      (10344, '  I was  '),
    ]);
    expect(out, "[00:06.047]Hello, it's me\n[00:10.344]I was\n");
    expect(lrc.parseLrc(out).length, 2);
  });

  test('ttmlToLrc keeps line starts and drops word timing', () {
    const ttml =
        '<tt><body><div>'
        '<p begin="00:00:06.047" end="00:00:10.344">'
        '<span begin="00:00:06.047">Hello, </span><span begin="00:00:08.899">me</span>'
        '</p>'
        '<p begin="00:00:10.500">Second &amp; last</p>'
        '<p begin="00:00:12.000">   </p>'
        '</div></body></tt>';
    final out = ttmlToLrc(ttml);
    final lines = lrc.parseLrc(out);
    expect(lines.length, 2);
    expect(lines[0].start, 6047);
    expect(lines[0].text, 'Hello, me');
    expect(lines[1].start, 10500);
    expect(lines[1].text, 'Second & last');
  });

  test('ttmlToLrc accepts bare seconds', () {
    final lines = lrc.parseLrc(ttmlToLrc('<p begin="12.5">Hi</p>'));
    expect(lines.single.start, 12500);
    expect(lines.single.text, 'Hi');
  });

  test('qrcToLrc converts QRC word timings', () {
    const qrc =
        '[6000,3000]Hello(6000,500) it\'s(6500,400) me(6900,900)\n'
        '[10000,2000]Second line(10000,2000)\n'
        'not a lyric line';
    final lines = lrc.parseLrc(qrcToLrc(qrc));
    expect(lines.length, 2);
    expect(lines[0].start, 6000);
    expect(lines[0].text, "Hello it's me");
    expect(lines[1].start, 10000);
    expect(lines[1].text, 'Second line');
  });

  test('untimed text is rejected by a provider', () {
    expect(lyricsProviderById('lrclib')!.name, 'LrcLib');
    expect(lyricsProviderById('nope'), isNull);
  });

  test('default providers are known ids', () {
    for (final id in defaultLyricsProviders) {
      expect(lyricsProviderById(id), isNotNull, reason: id);
    }
  });
}
