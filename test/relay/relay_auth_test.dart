import 'dart:convert';

import 'package:baocode/models/secret_store.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps only the access session and clears it on expiry', () async {
    final store = MemorySecretStore();
    var now = DateTime.utc(2026);
    final auth = RelayAuth(
      store: store,
      now: () => now,
      keys: (method, _, token, _) async {
        expect(method, 'GET');
        expect(token, 'access');
        return (200, jsonEncode({
          'code': 0,
          'data': {
            'page': 1, 'pages': 1, 'total': 1, 'page_size': 20,
            'items': [{'name': '1元中转客户端', 'group_id': 34, 'id': 42,
              'status': 'active', 'key': 'sk-test-model-key'}],
          },
        }));
      },
      request: (email, password) async {
        expect(email, 'test@example.invalid');
        expect(password, ' password with spaces ');
        return (200, jsonEncode({
          'code': 0,
          'data': {
            'access_token': 'access',
            'refresh_token': 'not-persisted',
            'expires_in': 60,
          },
        }));
      },
    );
    expect(await auth.restore(), isNull);
    final expiry = await auth.login(' test@example.invalid ', ' password with spaces ');
    expect(await auth.restore(), expiry);
    expect(jsonDecode((await store.read(RelayAuth.sessionKey))!), {
      'access_token': 'access',
      'model_key': 'sk-test-model-key', 'key_id': 42, 'group_id': 34,
      'email': 'test@example.invalid',
      'expires_at': expiry.toIso8601String(),
    });
    now = expiry;
    expect(await auth.restore(), isNull);
    expect(await store.read(RelayAuth.sessionKey), isNull);
  });

  test('upgrades a previously logged-in account once, then restores offline', () async {
    final expiry = DateTime.now().toUtc().add(const Duration(hours: 1));
    final store = MemorySecretStore({RelayAuth.sessionKey: jsonEncode({
      'access_token': 'session-only', 'expires_at': expiry.toIso8601String(),
    })});
    var calls = 0;
    final auth = RelayAuth(store: store, keys: (method, _, token, _) async {
      calls++;
      expect(token, 'session-only');
      expect(method, 'GET');
      return (200, jsonEncode({'code': 0, 'data': {
        'items': [{'id': 42, 'name': '1元中转客户端', 'group_id': 39, 'status': 'active', 'key': 'model-only'}],
        'page': 1, 'pages': 1, 'total': 1, 'page_size': 20,
      }}));
    });
    expect(await auth.restore(), expiry);
    expect(auth.modelKey, 'model-only');
    expect(await auth.restore(), expiry);
    expect(calls, 1);
    await auth.logout();
    expect(auth.modelKey, isNull);
  });

  test('remembered credentials remain available to refill login after logout', () async {
    final store = MemorySecretStore();
    final auth = RelayAuth(
      store: store,
      request: (_, _) async => (200, jsonEncode({'code': 0, 'data': {
        'access_token': 'access', 'refresh_token': 'refresh', 'expires_in': 3600,
      }})),
      keys: (_, _, _, _) async => (200, jsonEncode({'code': 0, 'data': {
        'items': [{'name': '1元中转客户端', 'group_id': 34, 'id': 42,
          'status': 'active', 'key': 'sk-test-model-key'}],
        'page': 1, 'pages': 1, 'total': 1, 'page_size': 20,
      }})),
    );
    await auth.loginRemembered('person@example.invalid', 'test-password');
    await auth.logout();
    expect(await store.read(RelayAuth.sessionKey), isNull);
    expect(await auth.readRememberedCredentials(), ('person@example.invalid', 'test-password'));
  });

  test('a provisioning failure leaves no newly authenticated session', () async {
    final store = MemorySecretStore();
    final auth = RelayAuth(
      store: store,
      request: (_, _) async => (200, '{"code":0,"data":{"access_token":"session","expires_in":60}}'),
      keys: (_, _, _, _) async => (403, ''),
    );
    await expectLater(auth.login('a', 'b'), throwsA(isA<RelayAuthException>()));
    expect(auth.modelKey, isNull);
    expect(await store.read(RelayAuth.sessionKey), isNull);
  });

  test('never unlocks from malformed, refused or partial responses', () async {
    final store = MemorySecretStore({RelayAuth.sessionKey: 'not JSON'});
    for (final response in [
      (401, ''),
      (302, ''),
      (200, 'not JSON'),
      (200, '{"code":0,"data":{"access_token":"access"}}'),
      (200, '{"code":1,"data":{"access_token":"access","expires_in":60}}'),
    ]) {
      final auth = RelayAuth(store: store, request: (_, _) async => response);
      expect(await auth.restore(), isNull);
      await expectLater(auth.login('a', 'b'), throwsA(isA<RelayAuthException>()));
      expect(await store.read(RelayAuth.sessionKey), isNull);
    }
  });
}
