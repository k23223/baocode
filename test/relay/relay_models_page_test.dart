import 'package:baocode/models/secret_store.dart';
import 'package:baocode/models/upstream.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_dashboard.dart';
import 'package:baocode/relay/relay_keys.dart';
import 'package:baocode/relay/relay_session.dart';
import 'package:baocode/ide/ide_menu.dart';
import 'package:baocode/relay/relay_providers.dart';
import 'package:baocode/settings/pages/relay_models_page.dart';
import 'package:baocode/settings/pages/relay_recharge_dialog.dart';
import 'package:baocode/settings/pages/settings_dropdown.dart';
import 'package:baocode/settings/pages/settings_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Auth extends RelayAuth {
  _Auth() : super(store: MemorySecretStore());
  @override
  String get email => 'member@example.invalid';
  @override
  Future<RelayAccountOverview> accountOverview() async => RelayAccountOverview(email: email, balance: 12.5);
  bool statsOffline = false;
  @override
  Future<RelayUsageOverview> usageOverview() async {
    if (statsOffline) throw const RelayAuthException('offline');
    return const RelayUsageOverview(todayRequests: 0, todayCost: 0.125, todayTokens: 812, totalTokens: 9400, averageResponseMs: 120.5);
  }
  @override
  int groupId = 34;
  @override
  Future<List<RelayGroup>> availableGroups() async => const [RelayGroup(34, '标准组'), RelayGroup(42, '高速组')];
  @override
  Future<void> switchGroup(int id) async { groupId = id; }
  bool loggedOut = false;
  @override
  Future<void> logout() async { loggedOut = true; }
}

class _PaymentAuth extends _Auth {
  final amounts = <double>[];
  int checks = 0;

  @override
  Future<RelayPaymentOrder> createPaymentOrder(double amount, {required String paymentType}) async {
    expect(paymentType, 'wxpay');
    amounts.add(amount);
    return (id: 42, url: Uri.https('example.invalid', '/checkout'),
      expiry: DateTime.utc(2100), payAmount: amount);
  }

  @override
  Future<String> paymentOrderStatus(int id) async {
    expect(id, 42);
    return ++checks == 1 ? 'PENDING' : 'COMPLETED';
  }
}

void main() {
  testWidgets('opens WeChat payment once and refreshes on confirmed completion', (tester) async {
    final auth = _PaymentAuth();
    var opens = 0;
    var paid = 0;
    await tester.pumpWidget(MaterialApp(home: RelayRechargeDialog(auth: auth,
      onPaid: () => paid++, open: (url) async {
        expect(url, 'https://example.invalid/checkout');
        opens++;
        return true;
      })));
    await tester.tap(find.text('微信支付'));
    await tester.pumpAndSettle();
    expect(find.text('等待支付'), findsOneWidget);
    expect(find.text('重新打开支付页'), findsNothing);
    expect(find.text('剩余时间 05:00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('剩余时间 04:57'), findsOneWidget);
    expect(auth.checks, 1);
    expect(paid, 0);
    await tester.tap(find.text('查询状态'));
    await tester.pumpAndSettle();
    expect(find.text('支付成功'), findsOneWidget);
    expect(paid, 1);
    expect(auth.amounts, [5]);
    expect(opens, 1);
  });

  testWidgets('shows the current group, switches models and signs out', (
    tester,
  ) async {
    var requests = 0;
    final store = RelayProviders(
      signedIn: ValueNotifier(true),
      sessionKey: () => 'test-only',
      read: (_) => null,
      write: (_, _) async {},
      secrets: MemorySecretStore(),
      listModels: (_, _) async => [RemoteModel('model-${++requests}')],
    );
    final auth = _Auth();
    final session = RelaySession(auth)..value = true;
    await tester.pumpWidget(MaterialApp(home: RelayModelsPage(store: store, session: session)));
    await tester.pumpAndSettle();
    expect(find.text('当前账号'), findsOneWidget);
    expect(find.text('member@example.invalid'), findsOneWidget);
    expect(find.text('可用积分'), findsOneWidget);
    await tester.tap(find.text('充值'));
    await tester.pumpAndSettle();
    expect(find.text('+2%'), findsNWidgets(3));
    for (final preset in [5, 10, 20, 50, 100, 200]) {
      expect(find.text('$preset 元'), findsOneWidget);
    }
    for (final (input, expected) in [('49.99', '249.95'), ('50', '255.00'), ('499', '2544.90'), ('500', '2625.00'), ('0', '—')]) {
      await tester.enterText(find.byType(TextField), input);
      await tester.pump();
      expect(find.text(expected == '—' ? '预计到账：—' : '预计到账：$expected 积分'), findsOneWidget);
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('200 元'));
    await tester.tap(find.text('200 元'));
    await tester.pump();
    expect(find.text('预计到账：1020.00 积分'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('关闭'));
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    for (final value in ['12.50 积分', '0', '0.1250 积分', '812', '9.4K', '0.121 秒']) {
      expect(find.text(value), findsOneWidget);
    }
    auth.statsOffline = true;
    await tester.tap(find.text('刷新统计'));
    await tester.pumpAndSettle();
    expect(find.text('用量统计获取失败，请刷新重试。'), findsOneWidget);
    expect(find.text('12.50 积分'), findsOneWidget);
    expect(find.text('—'), findsNothing);
    expect(find.text('0.1250 积分'), findsOneWidget);
    expect(find.text('9.4K'), findsOneWidget);
    expect(find.byType(SettingsRow), findsNWidgets(3));
    expect(find.text('标准组'), findsOneWidget);
    expect(find.text('1元中转'), findsNothing);
    expect(find.textContaining('mxouai.com'), findsNothing);
    expect(find.textContaining('1 个对话模型'), findsOneWidget);
    await tester.tap(find.text('刷新模型'));
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(store.relay!.enabledModels.single.id, 'model-2');
    final menu = tester.widget<SettingsDropdown>(find.byType(SettingsDropdown));
    (menu.entries().last as IdeMenuAction).onSelected!();
    await tester.pumpAndSettle();
    expect(find.text('高速组'), findsOneWidget);
    expect(requests, 3);
    await tester.ensureVisible(find.text('退出账号'));
    await tester.tap(find.text('退出账号'));
    await tester.pumpAndSettle();
    expect(auth.loggedOut, isTrue);
    expect(session.value, isFalse);
  });
}
