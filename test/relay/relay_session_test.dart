import 'dart:async';

import 'package:baocode/models/secret_store.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_session.dart';
import 'package:flutter_test/flutter_test.dart';

class _ExpiredRemembered extends RelayAuth {
  _ExpiredRemembered() : super(store: MemorySecretStore());
  @override
  bool get remembersPassword => true;
  int attempts = 0;
  @override
  Future<DateTime?> restore() async => DateTime.now().subtract(const Duration(minutes: 1));
  @override
  Future<DateTime> renew() async {
    if (++attempts == 1) throw const RelayAuthException('offline');
    throw const RelayRenewalDenied();
  }
}

void main() {
  testWidgets('expired remembered session retries offline, locks only on denial', (tester) async {
    final auth = _ExpiredRemembered();
    final session = RelaySession(auth);
    await session.restore();
    await tester.pump(Duration.zero);
    expect(auth.attempts, 1);
    expect(session.value, isTrue);
    await tester.pump(const Duration(seconds: 15));
    expect(auth.attempts, 2);
    expect(session.value, isFalse);
    session.dispose();
  });

  test('another window cannot begin a second sign-in while one is pending', () async {
    final pending = Completer<(int, String)>();
    final started = <String>[];
    final session = RelaySession(RelayAuth(
      store: MemorySecretStore(),
      request: (email, _) {
        started.add(email);
        return pending.future;
      },
    ));
    final first = session.login('first@example.invalid', 'test');
    await expectLater(session.login('second@example.invalid', 'test'), throwsA(isA<RelayAuthException>()));
    expect(started, ['first@example.invalid']);
    pending.complete((401, ''));
    await expectLater(first, throwsA(isA<RelayAuthException>()));
    expect(session.value, isFalse);
    session.dispose();
  });
}
