import 'dart:async';

import 'package:baocode/models/model_provider.dart';
import 'package:baocode/models/model_providers.dart';
import 'package:baocode/models/secret_store.dart';
import 'package:baocode/models/upstream.dart';
import 'package:baocode/relay/relay_providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('scopes the key to the session relay without changing other upstreams', () async {
    final active = ValueNotifier(false);
    final values = <String, Object?>{};
    final store = RelayProviders(
      signedIn: active,
      sessionKey: () => 'test-only',
      read: (k) => values[k],
      write: (k, v) async => values[k] = v,
      secrets: MemorySecretStore(),
      listModels: (p, key) async {
        expect(p.baseUrl, 'https://mxouai.com/v1');
        expect(p.protocol, ProviderProtocol.openaiResponses);
        expect(key, 'test-only');
        return [const RemoteModel('available-model')];
      },
    );
    const other = ModelProvider(id: 'mxouai-relay', name: 'other', baseUrl: 'https://other.invalid');
    await store.save(other);
    await store.setKey(other.id, 'other-test-key');
    active.value = true;
    await Future<void>.delayed(Duration.zero);
    final id = store.relay!.id;
    expect(id, isNot(other.id));
    expect(store.showBuiltinPickerGroup, isFalse);
    expect(store.showProviderPickerHeading(id), isFalse);
    expect(store.showProviderPickerHeading(other.id), isTrue);
    // Even identically named upstreams keep their prefix unless managed.
    expect(store.modelDisplayLabel(id, '1元中转', 'GPT'), 'GPT');
    expect(store.modelDisplayLabel(other.id, '1元中转', 'GPT'), '1元中转 · GPT');
    expect(store.resolve(store.defaultModel)?.$2.id, 'available-model');
    expect(await store.key(id), 'test-only');
    expect(await store.key(other.id), 'other-test-key');
    expect(store.providers.map((p) => p.id), [other.id]);
    expect(values[ModelProviders.providersKey].toString(), isNot(contains('test-only')));
    expect(await store.duplicate(id, 'copy'), isNull);
    // Even an externally supplied entry using the active id must not get
    // the session credential, nor be overwritten by the managed entry.
    await store.save(ModelProvider(id: id, name: 'edited', baseUrl: 'https://different.invalid'));
    expect(store.relay, isNull);
    expect(await store.key(id), isNull);
    active.value = false;
    expect(store.provider(id)?.name, 'edited');
    expect(await store.key(other.id), 'other-test-key');
    store.dispose();
  });

  test('changing group drops stale models, errors and requests', () async {
    final requests = <Completer<List<RemoteModel>>>[];
    final active = ValueNotifier(true);
    final store = RelayProviders(
      signedIn: active,
      sessionKey: () => 'same-key',
      read: (_) => null,
      write: (_, _) async {},
      secrets: MemorySecretStore(),
      listModels: (_, _) {
        final pending = Completer<List<RemoteModel>>();
        requests.add(pending);
        return pending.future;
      },
    );
    addTearDown(active.dispose);
    addTearDown(store.dispose);
    final id = store.relay!.id;
    requests.single.complete([const RemoteModel('original')]);
    await Future<void>.delayed(Duration.zero);
    expect(store.enabled.single.enabledModels.single.id, 'original');
    store.reportError(id, 'old group error');
    final stale = store.refresh();
    final switched = store.groupChanged();
    expect(store.loading, isTrue);
    expect(store.enabled, isEmpty);
    expect(store.error(id), isNull);
    requests.last.complete([const RemoteModel('new')]);
    await switched;
    requests[1].complete([const RemoteModel('old')]);
    await stale;
    expect(store.enabled.single.enabledModels.single.id, 'new');
    expect(store.loading, isFalse);
    expect(store.listFailed, isFalse);
  });

  test('logout invalidates both the key and an outstanding model refresh', () async {
    final active = ValueNotifier(true);
    final response = Completer<List<RemoteModel>>();
    final store = RelayProviders(
      signedIn: active,
      sessionKey: () => 'test-only',
      read: (_) => null,
      write: (_, _) async {},
      secrets: MemorySecretStore(),
      listModels: (_, _) => response.future,
    );
    final id = store.relay!.id;
    active.value = false;
    response.complete([const RemoteModel('stale')]);
    await Future<void>.delayed(Duration.zero);
    expect(store.provider(id), isNull);
    expect(await store.key(id), isNull);
    expect(store.enabled, isEmpty);
    store.dispose();
  });
}
