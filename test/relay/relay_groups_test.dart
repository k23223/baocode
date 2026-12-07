import 'dart:async';
import 'dart:convert';

import 'package:baocode/models/secret_store.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_keys.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late MemorySecretStore store;
  late RelayAuth auth;
  late int group;
  late List<String> calls;
  Completer<void>? put;
  bool wrongResult = false;
  setUp(() async {
    calls = [];
    put = null;
    wrongResult = false;
    group = 39;
    store = MemorySecretStore({RelayAuth.sessionKey: jsonEncode({
      'expires_at': DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
      'access_token': 'session', 'model_key': 'existing',
    })});
    Map key() => {'id': 42, 'name': relayKeyName, 'group_id': group, 'key': 'existing', 'status': 'active'};
    auth = RelayAuth(store: store, keys: (method, uri, token, body) async {
      calls.add('$method ${uri.path}');
      expect(token, 'session');
      final Object data;
      if (uri.path.endsWith('available')) {
        expect(uri.queryParameters['timezone'], 'Asia/Shanghai');
        data = [
          {'id': 65, 'name': 'Target', 'status': 'active', 'platform': 'openai'},
          {'id': 70, 'name': 'Inactive', 'status': 'disabled', 'platform': 'openai'},
          {'id': 71, 'name': 'Unsupported', 'status': 'active', 'platform': 'anthropic'},
        ];
      } else if (uri.path.endsWith('/keys')) {
        expect(method, 'GET');
        data = {'items': [{...key(), 'id': 78, 'key': 'another'}, key()], 'total': 2, 'page_size': 20, 'page': 1, 'pages': 1};
      } else {
        expect(uri.path, '/api/v1/keys/42');
        if (method == 'PUT') {
          expect(body, {'group_id': 65});
          if (put != null) await put!.future;
          if (!wrongResult) group = 65;
        }
        data = key();
      }
      return (200, jsonEncode({'code': 0, 'data': data}));
    });
    await auth.restore();
  });
  test('migrates only the exact existing key; verifies reads and writes', () async {
    expect(auth.groupId, isNull);
    expect((await auth.availableGroups()).map((g) => g.id), [65]);
    expect(auth.groupId, 39);
    await expectLater(auth.switchGroup(70), throwsA(isA<RelayAuthException>()));
    await auth.switchGroup(65);
    expect(auth.groupId, 65);
    expect(auth.groupName, 'Target');
    expect(jsonDecode((await store.read(RelayAuth.sessionKey))!)['group_id'], 65);
    group = 67;
    await auth.availableGroups();
    expect(auth.groupId, 67);
    expect(calls.where((c) => c.startsWith('POST')), isEmpty);
  });
  test('reopening reuses the group snapshot and shares in-flight reads', () async {
    final first = auth.availableGroups();
    final second = auth.availableGroups();
    expect(identical(first, second), isTrue);
    expect(await first, same(auth.cachedGroups));
    expect(calls.where((c) => c.endsWith('/available')), hasLength(1));
    final refresh = auth.availableGroups();
    expect(auth.cachedGroups.single.id, 65);
    await refresh;
    await auth.logout();
    expect(auth.cachedGroups, isEmpty);
  });
  test('restores the group list offline, preserves it on failed refresh, and clears on logout', () async {
    await auth.availableGroups();
    final offline = RelayAuth(store: store, keys: (_, _, _, _) async => throw StateError('offline'));
    await offline.restore();
    expect(offline.cachedGroups.single.name, 'Target');
    expect((await offline.groupsForPage()).single.id, 65);
    await expectLater(offline.availableGroups(), throwsA(isA<RelayAuthException>()));
    expect(offline.cachedGroups.single.name, 'Target');
    await offline.logout();
    expect(await offline.restore(), isNull);
    expect(offline.cachedGroups, isEmpty);
  });
  test('does not report success for a partial or incorrect update', () async {
    await auth.availableGroups();
    wrongResult = true;
    await expectLater(auth.switchGroup(65), throwsA(isA<RelayAuthException>()));
    expect(auth.groupId, 39);
    expect(calls.last, 'GET /api/v1/keys/42');
  });
  test('a switching response arriving after logout cannot restore the account', () async {
    await auth.availableGroups();
    put = Completer<void>();
    final switched = expectLater(auth.switchGroup(65), throwsA(isA<RelayAuthException>()));
    await auth.logout();
    put!.complete();
    await switched;
    expect(auth.groupId, isNull);
    expect(await store.read(RelayAuth.sessionKey), isNull);
  });
}
