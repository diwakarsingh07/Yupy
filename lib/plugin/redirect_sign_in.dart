// Sign-in through the system browser: opens the service's login page, waits
// for the service to redirect back to a temporary local address, and returns
// what the redirect carried (query parameters and the Cookie header if any).
// The system browser already has the user's accounts, so no new login is
// needed when the service supports a loopback redirect.

import 'dart:async';
import 'dart:io';

import '../system.dart';

/// Adds [callback] to a sign-in [url]: replaces `{redirect}` with the
/// URL-encoded callback address, or sets `redirect_uri` when there is no
/// placeholder.
String withRedirect(String url, String callback) {
  if (url.contains('{redirect}')) {
    return url.replaceAll('{redirect}', Uri.encodeQueryComponent(callback));
  }
  final u = Uri.parse(url);
  return u
      .replace(
        queryParameters: {...u.queryParameters, 'redirect_uri': callback},
      )
      .toString();
}

const _callbackPage = '''<!doctype html>
<html><head><meta charset="utf-8"><title>Yupy</title></head>
<body style="font-family:sans-serif;text-align:center;padding:48px">
<h2>Sign-in received</h2>
<p>You can close this tab and go back to Yupy.</p>
<p>已收到登录信息，可以关闭此标签页并返回 Yupy。</p>
</body></html>
''';

/// Opens [url] in the system browser and waits until the browser requests the
/// local callback address. Returns `{url, query, cookies}`. Throws
/// [TimeoutException] when no redirect arrives within [timeout].
Future<Map<String, Object?>> redirectSignIn({
  required String url,
  Duration timeout = const Duration(minutes: 10),
  Future<void> Function(String url)? openUrl,
}) async {
  final parsed = Uri.tryParse(url);
  if (parsed == null ||
      (parsed.scheme != 'http' && parsed.scheme != 'https') ||
      parsed.host.isEmpty) {
    throw ArgumentError.value(url, 'url', 'must be an http(s) address');
  }
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final callback = 'http://127.0.0.1:${server.port}/callback';
  final target = withRedirect(url, callback);
  final done = Completer<Map<String, Object?>>();
  final sub = server.listen((req) async {
    if (done.isCompleted) {
      req.response.statusCode = HttpStatus.gone;
      await req.response.close();
      return;
    }
    final result = <String, Object?>{
      'url': 'http://127.0.0.1:${server.port}${req.uri}',
      'query': <String, Object?>{...req.uri.queryParameters},
      'cookies': req.headers.value(HttpHeaders.cookieHeader) ?? '',
    };
    req.response.headers.contentType = ContentType.html;
    req.response.write(_callbackPage);
    try {
      await req.response.close();
    } catch (_) {}
    if (!done.isCompleted) done.complete(result);
  });
  try {
    await (openUrl ?? (String link) async => openExternal(link))(target);
    return await done.future.timeout(timeout);
  } finally {
    await sub.cancel();
    await server.close(force: true);
  }
}
