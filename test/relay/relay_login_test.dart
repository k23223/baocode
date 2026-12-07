import 'package:baocode/models/secret_store.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_login.dart';
import 'package:baocode/relay/relay_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('login form stays centered and remains reachable after resize', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(RelayLoginApp(session: RelaySession(RelayAuth(store: MemorySecretStore()))));
    final field = find.byType(TextField).first;
    expect(tester.getSize(field).width, 400);
    expect(tester.getCenter(field).dx, 500);
    expect(find.text('一元中转客户端'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
    await tester.tap(find.text('记住密码'));
    await tester.pump();
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isTrue);
    await tester.binding.setSurfaceSize(const Size(360, 240));
    await tester.pumpAndSettle();
    expect(tester.getSize(field).width, greaterThan(300));
    final submit = find.widgetWithText(FilledButton, '登录');
    await tester.ensureVisible(submit);
    expect(submit.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('remembered credentials refill the login form after sign-out', (tester) async {
    final store = MemorySecretStore({
      RelayAuth.rememberedCredentialsKey:
          '{"email":"person@example.invalid","password":"test-password"}',
    });
    await tester.pumpWidget(RelayLoginApp(
      session: RelaySession(RelayAuth(store: store)),
    ));
    await tester.pumpAndSettle();
    final fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[0].controller?.text, 'person@example.invalid');
    expect(fields[1].controller?.text, 'test-password');
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isTrue);
  });

  testWidgets('empty fields and rejected credentials keep the login gate up', (
    tester,
  ) async {
    var attempts = 0;
    final session = RelaySession(RelayAuth(
      store: MemorySecretStore(),
      request: (_, _) async {
        attempts++;
        return (401, '');
      },
    ));
    await tester.pumpWidget(RelayLoginApp(session: session));
    final submit = find.widgetWithText(FilledButton, '登录');
    await tester.tap(submit);
    await tester.pump();
    expect(find.text('请输入邮箱和密码。'), findsOneWidget);
    expect(attempts, 0);
    await tester.enterText(find.byType(TextField).first, 'me@example.invalid');
    await tester.enterText(find.byType(TextField).last, 'test-only');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(attempts, 1);
    expect(session.value, isFalse);
    expect(find.textContaining('账号或密码不正确'), findsOneWidget);
  });
}
