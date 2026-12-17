import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/plugin/redirect_sign_in.dart';

void main() {
  test('withRedirect fills the placeholder or adds redirect_uri', () {
    const cb = 'http://127.0.0.1:4321/callback';
    expect(
      withRedirect('https://example.com/login?next={redirect}', cb),
      'https://example.com/login?next=http%3A%2F%2F127.0.0.1%3A4321%2Fcallback',
    );
    expect(
      withRedirect('https://example.com/login?app=1', cb),
      'https://example.com/login?app=1&redirect_uri=http%3A%2F%2F127.0.0.1%3A4321%2Fcallback',
    );
  });

  test('redirectSignIn returns the redirect query and cookies', () async {
    late String opened;
    final result = await redirectSignIn(
      url: 'https://example.com/login?next={redirect}',
      timeout: const Duration(seconds: 5),
      openUrl: (url) async {
        opened = url;
        final u = Uri.parse(url);
        final callback = u.queryParameters['next']!;
        final c = HttpClient();
        try {
          final req = await c.getUrl(Uri.parse('$callback?code=abc&state=1'));
          req.headers.set(HttpHeaders.cookieHeader, 'sid=xyz');
          final res = await req.close();
          await res.drain<void>();
          expect(res.statusCode, 200);
        } finally {
          c.close(force: true);
        }
      },
    );
    expect(opened, contains('next=http%3A%2F%2F127.0.0.1%3A'));
    expect(result['query'], {'code': 'abc', 'state': '1'});
    expect(result['cookies'], 'sid=xyz');
    expect('${result['url']}', startsWith('http://127.0.0.1:'));
    expect('${result['url']}', contains('code=abc'));
  });

  test('redirectSignIn rejects bad URLs and times out', () async {
    await expectLater(
      redirectSignIn(url: 'ftp://example.com/login'),
      throwsArgumentError,
    );
    await expectLater(
      redirectSignIn(
        url: 'https://example.com/login',
        timeout: const Duration(milliseconds: 100),
        openUrl: (_) async {},
      ),
      throwsA(isA<TimeoutException>()),
    );
  });
}
