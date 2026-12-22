import 'dart:async';

import 'package:baocode/models/model_provider.dart';
import 'package:baocode/models/model_providers.dart';
import 'package:baocode/models/secret_store.dart';
import 'package:baocode/models/upstream.dart';
import 'package:baocode/relay/relay_providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'OpenAI groups sort by created across families and refresh timestamps',
    () async {
      final active = ValueNotifier(true);
      final values = <String, Object?>{};
      var reviewTime = 1776902400;
      final store = RelayProviders(
        signedIn: active,
        sessionKey: () => 'fixture',
        read: (k) => values[k],
        write: (k, v) async => values[k] = v,
        secrets: MemorySecretStore(),
        listModels: (_, _) async => parseModelList({
          'data': [
            {'id': 'codex-auto-review', 'created': reviewTime},
            {'id': 'gpt-6.1-sol', 'created': 1790640000},
            {'id': 'gpt-6.1-terra', 'created': 1792972800},
            {'id': 'gpt-6.3-astra', 'created': 1796947200},
            {'id': 'gpt-6.2-sol', 'created': 1794873600},
            {'id': 'gpt-6.2-astra', 'created': 1794873600},
            {'id': 'gpt-7', 'created': 0},
            {'id': 'gpt-8', 'created': 'invalid'},
            {'id': 'gpt-9'},
            {'id': 'gpt-image-2.6', 'created': 1780876800},
            {'id': 'gpt-image-2', 'created': 1788480000},
          ],
        }),
      );
      addTearDown(active.dispose);
      addTearDown(store.dispose);
      await Future<void>.delayed(Duration.zero);
      final group = store.groups.single;
      expect(group.enabledModels.map((m) => m.id), [
        'gpt-6.3-astra',
        'gpt-6.2-astra',
        'gpt-6.2-sol',
        'gpt-6.1-terra',
        'gpt-6.1-sol',
        'codex-auto-review',
        'gpt-9',
        'gpt-8',
        'gpt-7',
      ]);
      expect(store.imageModels.map((m) => m.model.id), [
        'gpt-image-2',
        'gpt-image-2.6',
      ]);
      await store.save(group.copyWith(name: 'Custom'));
      expect(store.groups.single.sortedModels, group.sortedModels);
      reviewTime = 1796947300;
      await store.refresh();
      expect(store.groups.single.enabledModels.first.id, 'codex-auto-review');
      final manual = store.groups.single.sortedModels.reversed.toList();
      await store.save(group.copyWith(models: manual, modelsOrdered: true));
      await store.refresh();
      expect(store.groups.single.sortedModels, manual);
    },
  );

  test(
    'managed models sort by numeric version until manually reordered',
    () async {
      final active = ValueNotifier(true);
      final values = <String, Object?>{};
      const remote = [
        RemoteModel('gpt-5.9', label: 'A'),
        RemoteModel('claude-opus-4-5-20251101'),
        RemoteModel('gpt-5-2026-01-02'),
        RemoteModel('gpt-5.10', label: 'Z'),
        RemoteModel('claude-sonnet-4-6'),
        RemoteModel('claude-opus-4-5-20251201'),
        RemoteModel('gpt-5.2'),
        RemoteModel('gpt-5-2025-12-30'),
        RemoteModel('gpt-image-2'),
        RemoteModel('gpt-image-2.6'),
        RemoteModel('gpt-6'),
        RemoteModel('gpt-latest'),
      ];
      final store = RelayProviders(
        signedIn: active,
        sessionKey: () => 'fixture',
        read: (k) => values[k],
        write: (k, v) async => values[k] = v,
        secrets: MemorySecretStore(),
        listModels: (_, _) async => remote,
      );
      addTearDown(active.dispose);
      addTearDown(store.dispose);
      await Future<void>.delayed(Duration.zero);
      final group = store.groups.single;
      expect(group.enabledModels.map((m) => m.id), [
        'claude-sonnet-4-6',
        'claude-opus-4-5-20251201',
        'claude-opus-4-5-20251101',
        'gpt-6',
        'gpt-5.10',
        'gpt-5.9',
        'gpt-5.2',
        'gpt-5-2026-01-02',
        'gpt-5-2025-12-30',
        'gpt-latest',
      ]);
      expect(store.imageModels.map((entry) => entry.model.id), [
        'gpt-image-2.6',
        'gpt-image-2',
      ]);
      final manual = group.sortedModels.reversed.toList();
      await store.save(group.copyWith(models: manual, modelsOrdered: true));
      await store.refresh();
      expect(store.groups.single.sortedModels, manual);
      active.value = false;
      active.value = true;
      await Future<void>.delayed(Duration.zero);
      expect(store.groups.single.sortedModels, manual);
    },
  );

  test('scopes the key to the session relay without changing other upstreams', () async {
    final active = ValueNotifier(false);
    final changes = ValueNotifier(0);
    addTearDown(changes.dispose);
    final values = <String, Object?>{};
    final store = RelayProviders(
      signedIn: active,
      changes: changes,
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
    expect(store.showBuiltinPickerGroup, isTrue);
    expect(store.showProviderPickerHeading(id), isFalse);
    expect(store.showProviderPickerHeading(other.id), isTrue);
    // Even identically named upstreams keep their prefix unless managed.
    expect(store.modelDisplayLabel(id, '1元中转', 'GPT'), 'GPT');
    expect(store.modelDisplayLabel(other.id, '1元中转', 'GPT'), '1元中转 · GPT');
    expect(store.defaultModel, isNull);
    expect(store.resolve(store.firstModel)?.$2.id, 'available-model');
    await store.setDefaultModel(store.firstModel);
    expect(store.defaultModel, modelRef(id, 'available-model'));
    expect(await store.key(id), 'test-only');
    expect(await store.key(other.id), 'other-test-key');
    expect(store.providers.map((p) => p.id), [other.id]);
    expect(values[ModelProviders.providersKey].toString(), isNot(contains('test-only')));
    expect(await store.duplicate(id, 'copy'), isNull);
    // Even an externally supplied entry using the active id must not get
    // the session credential, nor be overwritten by the managed entry.
    final external = ModelProvider(id: id, name: 'edited', baseUrl: 'https://different.invalid');
    await store.save(external);
    expect(store.relay!.baseUrl, 'https://mxouai.com/v1');
    values[ModelProviders.providersKey] = [other.toJson(), external.toJson()];
    changes.value++;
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
