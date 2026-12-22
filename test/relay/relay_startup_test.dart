import 'dart:async';
import 'dart:convert';

import 'package:baocode/chat/panels/health_banner.dart';
import 'package:baocode/kernel/kernel_types.dart';
import 'package:baocode/l10n/l10n.dart';
import 'package:baocode/models/model_provider.dart';
import 'package:baocode/models/model_providers.dart';
import 'package:baocode/models/model_welcome.dart';
import 'package:baocode/models/secret_store.dart';
import 'package:baocode/models/upstream.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_keys.dart';
import 'package:baocode/relay/relay_providers.dart';
import 'package:baocode/relay/relay_session.dart';
import 'package:baocode/settings/pages/models_page.dart';
import 'package:baocode/settings/settings_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

(int, String) ok(Object data) => (200, jsonEncode({'code': 0, 'data': data}));

void main() {
  final now = DateTime.utc(2090);
  const groups = [
    {'id': 34, 'name': '标准', 'platform': 'openai', 'status': 'active'},
    {'id': 65, 'name': '生图', 'platform': 'openai', 'status': 'active'},
  ];
  const saved = {
    'id': 101,
    'name': relayKeyName,
    'group_id': 34,
    'key': 'saved-key',
    'status': 'active',
  };
  late MemorySecretStore secrets;
  late List<String> created;
  late Completer<(int, String)> renewal;
  int keyStatus = 200;

  RelaySession restoreFixture({bool expired = false, bool legacy = false}) {
    created = [];
    renewal = Completer();
    secrets = MemorySecretStore({
      RelayAuth.sessionKey: jsonEncode({
        'expires_at':
            (expired ? DateTime.utc(2000) : now.add(const Duration(hours: 1)))
                .toIso8601String(),
        'access_token': 'previous',
        'model_key': 'saved-key',
        if (!legacy) 'group_id': 34,
        if (!legacy) 'key_id': 101,
        'remembered_password': 'fixture',
        'email': 'test@example.invalid',
        'refresh_token': 'renew',
      }),
    });
    final keys = <String, Map<String, Object?>>{};
    final auth = RelayAuth(
      store: secrets,
      now: () => now,
      request: (_, _) async => throw StateError('Unexpected password login'),
      refresh: (_) => renewal.future,
      keys: (method, uri, token, body) async {
        if (uri.path.endsWith('/available')) return ok(groups);
        if (uri.path.endsWith('/keys/101')) {
          return keyStatus == 200 ? ok(saved) : (keyStatus, '');
        }
        if (uri.path != '/api/v1/keys') return (503, '');
        if (method == 'POST') {
          final name = body!['name']! as String;
          created.add(name);
          final key = {
            ...body,
            'id': 101 + created.length,
            'key': 'key-${body['group_id']}',
            'status': 'active',
          };
          keys[name] = key;
          return ok(key);
        }
        final entry = keys[uri.queryParameters['search']];
        return ok({
          'page': 1,
          'page_size': 20,
          'total': entry == null ? 0 : 1,
          'pages': 1,
          'items': [?entry],
        });
      },
    );
    final session = RelaySession(auth);
    addTearDown(session.dispose);
    return session;
  }

  RelayProviders connect(RelaySession session) {
    final store = RelayProviders(
      read: (_) => null,
      write: (_, _) async {},
      signedIn: session,
      sessionKey: () => session.auth.modelKey,
      secrets: secrets,
      listModels: (_, key) async => switch (key) {
        'saved-key' when keyStatus == 200 => [const RemoteModel('gpt-5')],
        'key-34' => [const RemoteModel('gpt-5')],
        'key-65' => [const RemoteModel('gpt-image-2')],
        _ => throw StateError('Unavailable model key'),
      },
    );
    addTearDown(store.dispose);
    return store;
  }

  setUp(() => keyStatus = 200);

  test(
    'Anthropic and OpenAI groups use separate keys, protocols and model URLs',
    () async {
      final secrets = MemorySecretStore();
      final created = <String>[];
      var keyPlatform = 'anthropic';
      final auth = RelayAuth(
        store: secrets,
        request: (_, _) async =>
            ok({'access_token': 'fixture', 'expires_in': 3600}),
        keys: (method, uri, token, body) async {
          if (uri.path.endsWith('/available')) {
            return ok([
              groups.first,
              {
                'id': 71,
                'name': 'Claude',
                'platform': 'anthropic',
                'status': 'active',
              },
              {
                'id': 72,
                'name': 'Disabled',
                'platform': 'anthropic',
                'status': 'disabled',
              },
            ]);
          }
          if (uri.path.endsWith('/keys/101')) return ok(saved);
          if (uri.path != '/api/v1/keys') return (503, '');
          final anthropic = {
            'id': 102,
            'key': 'anthropic-key',
            'group_id': 71,
            'name': '$relayKeyName-71',
            'status': 'active',
            'group': {'id': 71, 'platform': keyPlatform},
          };
          if (method == 'POST') {
            created.add('${body!['name']}:${body['group_id']}');
            return ok(anthropic);
          }
          final items = [
            if (uri.queryParameters['search'] == relayKeyName)
              saved
            else if (created.isNotEmpty)
              anthropic,
          ];
          return ok({
            'page': 1,
            'page_size': 20,
            'total': items.length,
            'pages': 1,
            'items': items,
          });
        },
      );
      final session = RelaySession(auth);
      addTearDown(session.dispose);
      await session.login('fixture@example.invalid', 'fixture');
      final store = RelayProviders(
        signedIn: session,
        sessionKey: () => auth.modelKey,
        secrets: secrets,
        read: (_) => null,
        write: (_, _) async {},
        listModels: (p, key) async => key == 'anthropic-key'
            ? parseModelList({
                'data': [
                  {
                    'id': 'claude-fable-5',
                    'created_at': '2024-01-01T00:00:00Z',
                  },
                  {
                    'id': 'claude-fable-5-2',
                    'created_at': '2024-01-01T00:00:00Z',
                  },
                  // Even if a relay adds OpenAI metadata, keep version order.
                  {'id': 'claude-opus-4-8', 'created': 1796947200},
                ],
              })
            : [const RemoteModel('gpt-5')],
      );
      addTearDown(store.dispose);
      await Future<void>.delayed(Duration.zero);
      expect(store.groups, hasLength(2));
      expect(store.groups.first.protocol, ProviderProtocol.openaiResponses);
      expect(store.groups.first.baseUrl, 'https://mxouai.com/v1');
      final claude = store.groups.last;
      expect(claude.protocol, ProviderProtocol.anthropic);
      expect(claude.baseUrl, 'https://mxouai.com');
      expect(UpstreamUrls.models(claude).first.path, '/v1/models');
      expect(
        UpstreamUrls.messages(claude).toString(),
        'https://mxouai.com/v1/messages',
      );
      expect(await store.key(claude.id), 'anthropic-key');
      expect(claude.enabledModels.map((m) => m.id), [
        'claude-fable-5-2',
        'claude-fable-5',
        'claude-opus-4-8',
      ]);
      await store.save(claude.copyWith(name: 'Custom'));
      await store.refresh();
      expect(store.groups.last.name, 'Custom');
      expect(store.groups.last.protocol, ProviderProtocol.anthropic);
      expect(created, ['$relayKeyName-71:71']);
      final restored = RelayAuth(store: secrets);
      await restored.restore();
      expect(restored.cachedGroups.last.platform, RelayPlatform.anthropic);

      keyPlatform = 'openai';
      await store.refresh();
      expect(await store.key(claude.id), isNull);
      expect(store.enabled.single.protocol, ProviderProtocol.openaiResponses);
      expect(created, ['$relayKeyName-71:71']);
    },
  );

  test(
    'saved Anthropic login key retains its protocol without a group listing',
    () async {
      final secrets = MemorySecretStore({
        RelayAuth.sessionKey: jsonEncode({
          'expires_at': now.toIso8601String(),
          'access_token': 'fixture',
          'model_key': 'saved-key',
          'group_id': 71,
          'key_id': 101,
          'group_platform': 'anthropic',
        }),
      });
      final auth = RelayAuth(
        store: secrets,
        keys: (_, _, _, _) async => (503, ''),
      );
      final session = RelaySession(auth);
      addTearDown(session.dispose);
      await session.restore();
      final providers = RelayProviders(
        signedIn: session,
        sessionKey: () => auth.modelKey,
        read: (_) => null,
        write: (_, _) async {},
        secrets: secrets,
        listModels: (_, _) async => [const RemoteModel('claude-test')],
      );
      addTearDown(providers.dispose);
      await Future<void>.delayed(Duration.zero);
      expect(providers.enabled.single.protocol, ProviderProtocol.anthropic);
      expect(providers.enabled.single.baseUrl, 'https://mxouai.com');
    },
  );

  testWidgets(
    'expired saved login loads all groups after delayed renewal without another login',
    (tester) async {
      final session = restoreFixture(expired: true);
      await session.restore();
      final store = connect(session);
      await tester.pump(Duration.zero);
      expect(session.value, isTrue);
      expect(created, isEmpty);
      renewal.complete(ok({'access_token': 'fresh', 'expires_in': 3600}));
      await tester.pump();
      expect(created, ['$relayKeyName-65']);
      expect(store.enabled.single.name, '标准');
      expect(store.imageModels.single.provider.name, '生图');
      expect(store.listFailed, isFalse);
      await session.logout();
    },
  );

  test(
    'a deleted login key is rechecked and provisioned once on restore',
    () async {
      keyStatus = 404;
      final session = restoreFixture();
      await session.restore();
      final store = connect(session);
      await Future<void>.delayed(Duration.zero);
      expect(created, [relayKeyName, '$relayKeyName-65']);
      expect(session.auth.modelKey, 'key-34');
      expect(store.enabled.single.name, '标准');
      expect(store.imageModels.single.provider.name, '生图');
      expect(store.loading, isFalse);
      expect(
        jsonDecode((await secrets.read(RelayAuth.sessionKey))!)['model_key'],
        'key-34',
      );
    },
  );

  test('legacy session with no key id recovers a missing key after a complete search', () async {
    final session = restoreFixture(legacy: true);
    await session.restore();
    final store = connect(session);
    await Future<void>.delayed(Duration.zero);
    expect(created, [relayKeyName, '$relayKeyName-65']);
    expect(session.auth.modelKey, 'key-34');
    expect(store.enabled.single.name, '标准');
    expect(store.listFailed, isFalse);
  });

  test('a key service outage does not provision a replacement', () async {
    keyStatus = 503;
    final session = restoreFixture();
    await session.restore();
    final store = connect(session);
    await Future<void>.delayed(Duration.zero);
    expect(created, isEmpty);
    expect(store.listFailed, isTrue);
    expect(session.auth.modelKey, 'saved-key');
  });

  testWidgets(
    'Set Up Model goes straight to managed groups and ignores stale manual reveals',
    (tester) async {
      final store = connect(restoreFixture());
      final previous = ModelProviders.current;
      ModelProviders.current = store;
      addTearDown(() {
        ModelProviders.current = previous;
        ModelsSettingsPage.reveal.value = null;
      });
      final opened = <SettingsSection>[];
      late BuildContext host;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsOpener(
            open: opened.add,
            child: Builder(
              builder: (context) {
                host = context;
                return Scaffold(
                  body: HealthBanner(
                    health: const KernelHealth(
                      KernelHealthStatus.failed,
                      noModel: true,
                    ),
                    kernelName: 'Test',
                    onRetry: () {},
                    onSetUpModel: () => unawaited(showModelWelcome(context)),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('设置模型'));
      await tester.pump();
      expect(find.byType(ModelWelcome), findsNothing);
      expect(find.textContaining('添加一个上游'), findsNothing);
      expect(opened, [SettingsSection.models]);
      expect(store.providers, isEmpty);
      await showModelWelcome(host, openSettings: opened.add);
      expect(opened, [SettingsSection.models, SettingsSection.models]);
      const old = ModelProvider(id: 'old', name: '新上游');
      await store.save(old);
      ModelsSettingsPage.reveal.value = old.id;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ModelsSettingsPage(providers: store)),
        ),
      );
      await tester.pump();
      expect(find.byType(ProviderSettingsPage), findsNothing);
      expect(store.providers.single.name, old.name);
    },
  );
}
