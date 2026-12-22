import 'dart:convert';

import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_keys.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> item({String name = relayKeyName, int group = 34, String status = 'active'}) => {
  'id': 42, 'name': name, 'group_id': group, 'status': status, 'key': 'fake-model-key',
};

(int, String) ok(Object data) => (200, jsonEncode({'code': 0, 'data': data}));
Map<String, Object?> list(List<Object> items, {int total = 0, int page = 1}) => {
  'items': items, 'page': page, 'pages': (total + 19) ~/ 20, 'page_size': 20, 'total': total,
};

void main() {
  test('searches past fuzzy and unusable results; reuses only an exact match', () async {
    var calls = 0;
    final key = await ensureRelayKey('test-session', (method, url, token, body) async {
      calls++;
      expect(method, 'GET');
      expect(token, 'test-session');
      expect(url.host, 'mxouai.com');
      expect(url.queryParameters['search'], relayKeyName);
      expect(url.queryParameters['page'], '$calls');
      return ok(calls == 1
          ? list([item(status: 'inactive'), ...List.filled(19, item(name: '${relayKeyName}2'))], total: 21)
          : list([item()], total: 21, page: 2));
    });
    expect(calls, 2);
    expect(key.value, 'fake-model-key');
  });

  test('creates only after complete search finds no exact name', () async {
    final calls = <String>[];
    expect((await ensureRelayKey('session', (method, url, token, body) async {
      calls.add(method);
      if (method == 'GET') return ok(list([]));
      expect(body, {'name': '1元中转客户端', 'group_id': 34});
      return ok(item());
    })).value, 'fake-model-key');
    expect(calls, ['GET', 'POST']);
  });

  test('does not create on search failure, malformed pages or a conflicting key', () async {
    for (final result in [(403, 'secret'), (200, 'broken'), ok(list([], total: 21)), ok(list([item(status: 'inactive')], total: 1))]) {
      final methods = <String>[];
      await expectLater(ensureRelayKey('session', (method, _, _, _) async {
        methods.add(method);
        return result;
      }), throwsA(isA<RelayAuthException>()));
      expect(methods, ['GET']);
    }
  });

  test('only reuses a group key with the exact name and group', () async {
    const name = '$relayKeyName-65';
    final valid = item(name: name, group: 65);
    for (final entry in [
      valid,
      item(name: name),
      {...valid, 'key': 'sk-***'},
      {...valid, 'expires_at': '2020-01-01T00:00:00Z'},
    ]) {
      final methods = <String>[];
      final pending = ensureRelayKey('session', (method, uri, _, _) async {
        methods.add(method);
        expect(uri.queryParameters['search'], name);
        return ok(list([item(), entry], total: 2));
      }, groupId: 65);
      if (entry == valid) {
        expect((await pending).groupId, 65);
      } else {
        await expectLater(pending, throwsA(isA<RelayAuthException>()));
      }
      expect(methods, ['GET']);
    }
  });
}
