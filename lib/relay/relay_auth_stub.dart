import '../models/secret_store.dart';

Future<(int, String)> requestRefresh(String token) =>
    throw UnsupportedError('Relay requires macOS');

Future<(int, String)> requestKey(
  String method, Uri url, String accessToken, Map<String, Object?>? body,
) => throw UnsupportedError('Relay requires macOS');

SecretStore relayStore() => throw UnsupportedError('Relay requires macOS');

Future<(int, String)> requestRegistration(String path, Map<String, String> body) =>
    throw UnsupportedError('Relay registration requires a desktop platform');

Future<(int, String)> requestLogin(String email, String password) =>
    throw UnsupportedError('Relay requires macOS');
