import 'package:baocode/models/secret_store.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_login.dart';
import 'package:baocode/relay/relay_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('email verification is required; invitation is independent', (tester) async {
    final calls = <(String, Map<String, String>)>[];
    final auth = RelayAuth(store: MemorySecretStore(), registrationRequest: (path, fields) async {
      calls.add((path, fields));
      if (path.endsWith('send-verify-code')) {
        return (200, '{"code":0,"data":{"countdown":2}}');
      }
      if (fields['verify_code'] == '000000') {
        return (400, '{"code":400,"reason":"INVALID_VERIFY_CODE"}');
      }
      return (200, '{"code":0}');
    });
    final session = RelaySession(auth);
    await tester.pumpWidget(RelayLoginApp(session: session));
    final registerLink = find.widgetWithText(TextButton, '前往注册');
    final remember = find.byType(CheckboxListTile);
    expect(tester.getCenter(registerLink).dy, tester.getCenter(remember).dy);
    expect(tester.getRect(registerLink).left, greaterThanOrEqualTo(tester.getRect(remember).right));
    final registerRect = tester.getRect(registerLink);
    await tester.tap(registerLink);
    await tester.pump();
    final backRect = tester.getRect(find.widgetWithText(TextButton, '返回登录'));
    expect(backRect.size, registerRect.size);
    expect(backRect.right, registerRect.right);
    expect(backRect.bottom, lessThan(tester.getRect(find.widgetWithText(FilledButton, '注册')).top));
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'me@example.invalid');
    await tester.enterText(fields.at(1), 'sample-password');
    await tester.enterText(fields.at(2), 'sample-password');
    await tester.tap(find.text('发送验证码'));
    await tester.pump();
    expect(calls.single.$1, '/api/v1/auth/send-verify-code');
    expect(calls.single.$2, {'email': 'me@example.invalid'});
    expect(find.text('2s 后重发'), findsOneWidget);
    final popup = find.widgetWithText(SnackBar, '验证码已发送，请查收邮件。');
    expect(tester.widget<SnackBar>(popup).behavior, SnackBarBehavior.floating);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 2900));
    expect(popup, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(popup, findsNothing);
    await tester.enterText(fields.at(4), 'INVITE');
    final submit = find.widgetWithText(FilledButton, '注册');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pump();
    expect(find.text('请输入邮箱验证码。'), findsOneWidget);
    expect(calls.length, 1);
    await tester.enterText(fields.at(3), '000000');
    await tester.tap(submit);
    await tester.pump();
    expect(find.textContaining('邮箱验证码错误或已过期'), findsOneWidget);
    expect(calls.last.$1, '/api/v1/auth/register');
    expect(calls.last.$2, {'email': 'me@example.invalid', 'password': 'sample-password', 'verify_code': '000000', 'aff_code': 'INVITE'});
    await tester.enterText(fields.at(3), '012345');
    await tester.enterText(fields.at(4), '');
    await tester.tap(submit);
    await tester.pump();
    expect(calls.last.$2['aff_code'], '');
    expect(calls.last.$2['verify_code'], '012345');
    expect(find.text('注册成功，请登录。'), findsOneWidget);
    expect(session.value, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
