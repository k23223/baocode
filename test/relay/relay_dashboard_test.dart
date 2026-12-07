import 'dart:async';
import 'dart:convert';

import 'package:baocode/models/secret_store.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_keys.dart';
import 'package:flutter_test/flutter_test.dart';

Future<RelayAuth> _signedIn(RelayKeyTransport request) async {
  final auth = RelayAuth(
    keys: request,
    store: MemorySecretStore({
      RelayAuth.sessionKey: jsonEncode({
        'access_token': 'test-session',
        'model_key': 'test-model',
        'expires_at': DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String(),
      }),
    }),
  );
  await auth.restore();
  return auth;
}

void main() {
  test('reads account profile and actual account-wide costs separately', () async {
    final auth = await _signedIn((method, url, token, body) async {
      expect(method, 'GET');
      expect(url.origin, 'https://mxouai.com');
      expect(url.queryParameters, {'timezone': 'Asia/Shanghai'});
      expect(token, 'test-session');
      expect(body, isNull);
      final data = switch (url.path) {
        '/api/v1/auth/me' => {'email': 'sample@example.invalid', 'balance': 0, 'total_recharged': 1234},
        '/api/v1/usage/dashboard/stats' => {
          'today_requests': 12, 'today_actual_cost': 0.125, 'today_cost': 1.5,
          'today_tokens': 100, 'total_tokens': 987654, 'average_duration_ms': 42.5,
        },
        _ => fail('unexpected endpoint'),
      };
      return (200, jsonEncode({'code': 0, 'data': data}));
    });
    final profile = await auth.accountOverview();
    expect(profile.email, 'sample@example.invalid');
    expect(profile.balance, 0);
    final usage = await auth.usageOverview();
    expect(usage.todayRequests, 12);
    expect(usage.todayCost, 0.125);
    expect(usage.todayTokens, 100);
    expect(usage.totalTokens, 987654);
    expect(usage.averageResponseMs, 42.5);
  });

  test('never fabricates zeroes or treats standard cost as actual cost', () async {
    final auth = await _signedIn((_, _, _, _) async => (200,
      '{"code":0,"data":{"today_requests":0,"today_cost":4,"today_tokens":-3,"total_tokens":"50"}}',
    ));
    final usage = await auth.usageOverview();
    expect(usage.todayRequests, 0);
    expect(usage.todayCost, isNull);
    expect(usage.todayTokens, isNull);
    expect(usage.totalTokens, isNull);
    expect(usage.averageResponseMs, isNull);
  });

  test('does not deliver dashboard data to a logged-out session', () async {
    final pending = Completer<(int, String)>();
    final auth = await _signedIn((_, _, _, _) => pending.future);
    final response = auth.accountOverview();
    await auth.logout();
    pending.complete((200, '{"code":0,"data":{"balance":30}}'));
    await expectLater(response, throwsA(isA<RelayAuthException>()));
  });
}
