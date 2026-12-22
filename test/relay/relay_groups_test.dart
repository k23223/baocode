import 'dart:async';
import 'dart:convert';

import 'package:baocode/images/image_tools.dart';
import 'package:baocode/models/model_provider.dart';
import 'package:baocode/models/secret_store.dart';
import 'package:baocode/models/upstream.dart';
import 'package:baocode/relay/relay_providers.dart';
import 'package:baocode/relay/relay_session.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_keys.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late MemorySecretStore store;
  late RelayAuth auth;
  late int group;
  late List<String> calls;
  Completer<void>? put;
  Completer<void>? search;
  bool created = false;
  bool wrongResult = false;
  setUp(() async {
    calls = [];
    put = null;
    search = null;
    created = false;
    wrongResult = false;
    group = 39;
    store = MemorySecretStore({RelayAuth.sessionKey: jsonEncode({
      'expires_at': DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
      'access_token': 'session', 'model_key': 'existing',
    })});
    Map key() => {'id': 42, 'name': relayKeyName, 'group_id': group, 'key': 'existing', 'status': 'active'};
    Map imageKey() => {...key(), 'id': 123, 'name': '$relayKeyName-65', 'group_id': 65, 'key': 'image-key'};
    auth = RelayAuth(store: store, keys: (method, uri, token, body) async {
      calls.add('$method ${uri.path}');
      expect(token, 'session');
      final Object data;
      if (uri.path.endsWith('available')) {
        expect(uri.queryParameters['timezone'], 'Asia/Shanghai');
        data = [
          {'id': 65, 'name': 'Target', 'status': 'active', 'platform': 'openai'},
          {'id': 70, 'name': 'Inactive', 'status': 'disabled', 'platform': 'openai'},
          {'id': 71, 'name': 'Unsupported', 'status': 'active', 'platform': 'unknown'},
        ];
      } else if (method == 'POST') {
        expect(body, {'name': '$relayKeyName-65', 'group_id': 65});
        created = true;
        data = imageKey();
      } else if (uri.queryParameters['search'] == '$relayKeyName-65') {
        if (search != null) await search!.future;
        data = {'items': [if (created) imageKey()], 'total': created ? 1 : 0, 'page_size': 20, 'page': 1, 'pages': created ? 1 : 0};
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

  test(
    'provisions a missing group once without changing the login key',
    () async {
      await auth.availableGroups();
      calls.clear();
      await expectLater(
        auth.keyForGroup(70),
        throwsA(isA<RelayAuthException>()),
      );
      final keys = await Future.wait([
        auth.keyForGroup(65),
        auth.keyForGroup(65),
      ]);
      expect(keys.map((key) => key.value), ['image-key', 'image-key']);
      expect(calls, ['GET /api/v1/keys', 'POST /api/v1/keys']);
      expect(auth.modelKey, 'existing');
      expect(auth.groupId, 39);
      expect(
        await store.read(RelayAuth.sessionKey),
        isNot(contains('image-key')),
      );
    },
  );

  test('logout during lookup prevents group creation', () async {
    await auth.availableGroups();
    search = Completer<void>();
    final result = expectLater(
      auth.keyForGroup(65),
      throwsA(isA<RelayAuthException>()),
    );
    await auth.logout();
    search!.complete();
    await result;
    expect(calls.where((c) => c.startsWith('POST')), isEmpty);
  });

  test(
    'image-only group keeps its own key and settings across sessions',
    () async {
      final session = RelaySession(auth)..value = true;
      addTearDown(session.dispose);
      final values = <String, Object?>{};
      final providers = RelayProviders(
        read: (k) => values[k],
        write: (k, v) async => values[k] = v,
        signedIn: session,
        sessionKey: () => auth.modelKey,
        secrets: MemorySecretStore(),
        listModels: (_, key) async => switch (key) {
          'existing' => [const RemoteModel('gpt-5')],
          'image-key' => [const RemoteModel('gpt-image-2')],
          _ => throw StateError('Unexpected credential'),
        },
      );
      addTearDown(providers.dispose);
      await Future<void>.delayed(Duration.zero);
      final chat = providers.enabled.single;
      final image = ImageTools.imageModels(providers).single;
      final id = image.provider.id;
      expect(await providers.key(chat.id), 'existing');
      expect(await providers.key(id), 'image-key');
      expect(image.provider.enabledModels, isEmpty);
      expect(providers.providers, isEmpty);
      await providers.setImageModel(modelRef(id, image.model.id));
      await providers.save(
        image.provider.copyWith(
          enabled: false,
          endpointUrl: () => 'https://different.invalid',
          models: [
            image.model.copyWith(
              endpointUrl: () => 'https://different.invalid',
            ),
          ],
        ),
      );
      expect(ImageTools.imageModels(providers), isEmpty);
      await providers.reorder([id, chat.id]);
      expect(jsonEncode(values), isNot(contains('image-key')));
      expect(jsonEncode(values), isNot(contains('existing')));
      expect(jsonEncode(values), isNot(contains('different.invalid')));
      session.value = false;
      expect(await providers.key(id), isNull);
      session.value = true;
      await Future<void>.delayed(Duration.zero);
      expect(providers.groups.first.id, id);
      expect(providers.groups.first.enabled, isFalse);
      await providers.save(providers.groups.first.copyWith(enabled: true));
      expect(ImageTools.imageModels(providers).single.provider.id, id);
      search = Completer<void>();
      final refresh = providers.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(ImageTools.imageModels(providers), isEmpty);
      expect(await providers.key(id), isNull);
      search!.complete();
      await refresh;
      expect(ImageTools.imageModels(providers).single.provider.id, id);
      expect(calls.where((c) => c.startsWith('POST')), hasLength(1));
      await session.logout();
      expect(ImageTools.imageModels(providers), isEmpty);
      expect(await providers.key(id), isNull);
      await providers.save(image.provider);
      expect(providers.providers, isEmpty);
    },
  );
}
