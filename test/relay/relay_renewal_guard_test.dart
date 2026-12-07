import 'dart:async';
import 'dart:convert';

import 'package:baocode/models/secret_store.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_keys.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String entry(String token) => jsonEncode({
    'access_token': token, 'refresh_token': 'rt-$token', 'remembered_password': 'fixture',
    'email': '$token@example.invalid', 'key_id': 1, 'group_id': 2, 'model_key': 'fixture-key',
    'expires_at': DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
  });
  test('password rejection removes remembered secrets across restart', () async {
    final store = MemorySecretStore({RelayAuth.sessionKey: entry('one')});
    var attempts = 0;
    final auth = RelayAuth(store: store, refresh: (_) async => (401, ''),
      request: (_, _) async { attempts++; return (403, ''); });
    await auth.restore();
    await expectLater(auth.renew(), throwsA(isA<RelayRenewalDenied>()));
    expect(attempts, 1);
    expect(auth.remembersPassword, isFalse);
    final saved = jsonDecode((await store.read(RelayAuth.sessionKey))!) as Map;
    expect(saved.containsKey('refresh_token'), isFalse);
    expect(saved.containsKey('remembered_password'), isFalse);
    final reopened = RelayAuth(store: store);
    await reopened.restore();
    expect(reopened.remembersPassword, isFalse);
    expect(reopened.modelKey, 'fixture-key');
  });
  test('late rejection cannot remove another account credentials', () async {
    final store = MemorySecretStore({RelayAuth.sessionKey: entry('one')});
    final started = Completer<void>();
    final result = Completer<(int, String)>();
    final auth = RelayAuth(store: store, refresh: (_) async => (401, ''),
      request: (_, _) { started.complete(); return result.future; });
    await auth.restore();
    final pending = expectLater(auth.renew(), throwsA(isA<RelayAuthException>()));
    await started.future;
    await store.write(RelayAuth.sessionKey, entry('two'));
    await auth.restore();
    result.complete((403, ''));
    await pending;
    expect(auth.remembersPassword, isTrue);
    expect(jsonDecode((await store.read(RelayAuth.sessionKey))!)['refresh_token'], 'rt-two');
  });
  test('late group read retains rotated access and refresh tokens', () async {
    final store = MemorySecretStore({RelayAuth.sessionKey: entry('one')});
    final started = Completer<void>();
    final resume = Completer<void>();
    final auth = RelayAuth(store: store, refresh: (_) async => (200, jsonEncode({
      'code': 0, 'data': {'access_token': 'rotated', 'refresh_token': 'next', 'expires_in': 7200},
    })), keys: (_, uri, token, _) async {
      if (uri.path.endsWith('/available')) return (200, '{"code":0,"data":[]}');
      started.complete();
      await resume.future;
      return (200, jsonEncode({'code': 0, 'data': {'id': 1, 'group_id': 3,
        'key': 'fixture-key', 'name': relayKeyName, 'status': 'active'}}));
    });
    await auth.restore();
    final reading = auth.availableGroups();
    await started.future;
    final expiry = await auth.renew();
    resume.complete();
    await reading;
    final saved = jsonDecode((await store.read(RelayAuth.sessionKey))!);
    expect(saved['group_id'], 3);
    expect(saved['access_token'], 'rotated');
    expect(saved['refresh_token'], 'next');
    expect(saved['expires_at'], expiry.toIso8601String());
  });
}
