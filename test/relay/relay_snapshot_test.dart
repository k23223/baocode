import 'dart:convert';

import 'package:baocode/models/secret_store.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_dashboard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final time = DateTime.utc(2026, 12, 1);
  String entry(String token) => jsonEncode({
    'access_token': token,
    'expires_at': time.add(const Duration(hours: 1)).toIso8601String(),
    'model_key': 'test-model',
  });

  test('restores partial account snapshots offline and erases them at logout', () async {
    final secrets = MemorySecretStore({RelayAuth.sessionKey: entry('test-a')});
    RelayAuth open() => RelayAuth(store: secrets, now: () => time);
    final first = open();
    await first.restore();
    first.accountCache.seed(const RelayAccountOverview(balance: 1.25), time);
    first.usageCache.seed(const RelayUsageOverview(todayRequests: 0), time);
    await first.persistOverview();

    final restored = open();
    await restored.restore();
    expect(restored.accountCache.value?.balance, 1.25);
    expect(restored.usageCache.value?.todayRequests, 0);
    expect(restored.usageCache.value?.todayCost, isNull);
    expect(restored.usageCache.updatedAt, time);
    await restored.logout();
    expect(restored.accountCache.value, isNull);
    expect(await secrets.read(RelayAuth.sessionKey), isNull);

    await secrets.write(RelayAuth.sessionKey, entry('test-b'));
    await first.persistOverview(); // stale app object cannot contaminate B.
    await restored.restore();
    expect(restored.usageCache.value, isNull);
    expect(restored.accountCache.value, isNull);
  });

  test('reopens a hex-printed Keychain session and updates its snapshot', () async {
    final data = jsonDecode(entry('session')) as Map<String, dynamic>;
    data.addAll({'key_id': 1, 'group_id': 34, 'group_name': '稳定组'});
    final hex = utf8.encode(jsonEncode(data)).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final secrets = MemorySecretStore({RelayAuth.sessionKey: hex});
    final auth = RelayAuth(store: secrets, now: () => time);
    expect(await auth.restore(), time.add(const Duration(hours: 1)));
    expect(auth.groupName, '稳定组');
    auth.accountCache.seed(const RelayAccountOverview(balance: 1.25), time);
    await auth.persistOverview();
    final next = RelayAuth(store: secrets, now: () => time);
    expect(await next.restore(), isNotNull);
    expect(next.accountCache.value?.balance, 1.25);
  });

  test('invalid snapshot does not discard an otherwise valid login', () async {
    final data = jsonDecode(entry('test-a')) as Map<String, dynamic>;
    data['overview'] = {'account': {'as_of': 'bad date', 'balance': 3}, 'usage': false};
    final auth = RelayAuth(
      store: MemorySecretStore({RelayAuth.sessionKey: jsonEncode(data)}),
      now: () => time,
    );
    expect(await auth.restore(), time.add(const Duration(hours: 1)));
    expect(auth.accountCache.value, isNull);
    expect(auth.usageCache.value, isNull);
  });
}
