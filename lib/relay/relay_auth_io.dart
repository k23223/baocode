import 'dart:convert';
import 'dart:io';

import '../models/secret_store.dart';
import '../models/secret_store_io.dart';

SecretStore relayStore() => systemSecretStore();

Future<(int, String)> requestRegistration(String path, Map<String, String> body) {
  if (path != '/api/v1/auth/send-verify-code' && path != '/api/v1/auth/register') {
    throw ArgumentError('Unexpected registration endpoint');
  }
  return _send('POST', Uri.https('mxouai.com', path), null, body, readError: true);
}

Future<(int, String)> requestLogin(String email, String password) => _send(
  'POST',
  Uri.https('mxouai.com', '/api/v1/auth/login'),
  null,
  {'email': email, 'password': password},
);

Future<(int, String)> requestRefresh(String token) => _send(
  'POST',
  Uri.https('mxouai.com', '/api/v1/auth/refresh'),
  null,
  {'refresh_token': token},
);

Future<(int, String)> requestKey(
  String method,
  Uri url,
  String accessToken,
  Map<String, Object?>? body,
) {
  final allowed = switch (method) {
    'GET' =>
      const {
            '/api/v1/keys',
            '/api/v1/groups/available',
            '/api/v1/auth/me',
            '/api/v1/usage/dashboard/stats',
          }.contains(url.path) ||
          RegExp(r'^/api/v1/(keys|payment/orders)/[1-9]\d*$').hasMatch(url.path),
    'POST' => url.path == '/api/v1/keys' || url.path == '/api/v1/payment/orders',
    'PUT' => RegExp(r'^/api/v1/keys/[1-9]\d*$').hasMatch(url.path),
    _ => false,
  };
  if (url.origin != 'https://mxouai.com' || !allowed) {
    throw ArgumentError('Unexpected key endpoint');
  }
  return _send(method, url, accessToken, body);
}

Future<(int, String)> _send(
  String method,
  Uri url,
  String? accessToken,
  Map<String, Object?>? body, {
  bool readError = false,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  Future<(int, String)> send() async {
    final request = await client.openUrl(method, url);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (accessToken != null) {
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $accessToken',
      );
      request.headers.set('X-User-UI-Request', '1');
    }
    if (body != null) request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close();
    if (!readError && (response.statusCode < 200 || response.statusCode >= 300)) {
      return (response.statusCode, '');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 1024 * 1024) {
        throw const FormatException('Oversized login response');
      }
      bytes.addAll(chunk);
    }
    return (response.statusCode, utf8.decode(bytes));
  }

  try {
    return await send().timeout(const Duration(seconds: 20));
  } finally {
    client.close(force: true);
  }
}
