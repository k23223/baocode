import 'package:baocode/ide/ide_back_button.dart';
import 'package:baocode/ide/ide_button.dart';
import 'package:baocode/ide/ide_menu.dart';
import 'package:baocode/images/image_tools.dart';
import 'package:baocode/l10n/l10n.dart';
import 'package:baocode/models/model_provider.dart';
import 'package:baocode/models/secret_store.dart';
import 'package:baocode/models/upstream.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_dashboard.dart';
import 'package:baocode/relay/relay_keys.dart';
import 'package:baocode/relay/relay_providers.dart';
import 'package:baocode/relay/relay_session.dart';
import 'package:baocode/settings/pages/model_dialogs.dart';
import 'package:baocode/settings/pages/models_page.dart';
import 'package:baocode/settings/pages/relay_models_page.dart';
import 'package:baocode/settings/pages/relay_recharge_dialog.dart';
import 'package:baocode/settings/pages/settings_dropdown.dart';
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
  Future<List<RelayGroup>> availableGroups() async => const [
    RelayGroup(34, '标准组'),
    RelayGroup(71, 'Claude 组', RelayPlatform.anthropic),
    RelayGroup(42, '高速组'),
  ];
  @override
  Future<ManagedRelayKey> keyForGroup(int id) async => ManagedRelayKey(202, 'group-$id', id, '高速组');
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

  testWidgets(
    'keeps account controls, original model choices and editable group details',
    (tester) async {
      tester.view.physicalSize = const Size(1120, 1880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final auth = _Auth();
      final session = RelaySession(auth)..value = true;
      final values = <String, Object?>{};
      final changed = ValueNotifier(0);
      final store = RelayProviders(
        signedIn: session,
        sessionKey: () => 'test-only',
        read: (k) => values[k],
        write: (k, v) async {
          values[k] = v;
          changed.value++;
        },
        changes: changed,
        secrets: MemorySecretStore(),
        listModels: (_, key) async => switch (key) {
          'group-42' => [const RemoteModel('gpt-image-2.6')],
          'group-71' => [const RemoteModel('claude-test')],
          _ => [const RemoteModel('gpt-5')],
        },
      );
      addTearDown(session.dispose);
      addTearDown(changed.dispose);
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: RelayModelsPage(store: store, session: session),
          ),
        ),
      );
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
      for (final (input, expected) in [
        ('49.99', '249.95'),
        ('50', '255.00'),
        ('499', '2544.90'),
        ('500', '2625.00'),
        ('0', '—'),
      ]) {
        await tester.enterText(find.byType(TextField), input);
        await tester.pump();
        expect(
          find.text(expected == '—' ? '预计到账：—' : '预计到账：$expected 积分'),
          findsOneWidget,
        );
      }
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('200 元'));
      await tester.tap(find.text('200 元'));
      await tester.pump();
      expect(find.text('预计到账：1020.00 积分'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('关闭'));
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      for (final value in [
        '12.50 积分',
        '0',
        '0.1250 积分',
        '812',
        '9.4K',
        '0.121 秒',
      ]) {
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
      final zh = lookupAppLocalizations(const Locale('zh'));
      for (final label in [
        zh.modelsDefault,
        zh.modelsDefaultDescription,
        zh.modelsAuxiliary,
        zh.modelsAuxiliaryDescription,
        zh.modelsImage,
        zh.modelsImageDescription,
        '分组',
        '标准组',
        '高速组',
        'Claude 组',
        'Anthropic 兼容',
        '上次所选',
        '每次询问',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('上游'), findsNothing);
      expect(find.text('添加上游'), findsNothing);
      final menus = tester
          .widgetList<SettingsDropdown>(find.byType(SettingsDropdown))
          .toList();
      expect(menus, hasLength(3));
      void pick(int row, String group) {
        final menu = menus[row]
            .entries()
            .whereType<IdeMenuAction>()
            .singleWhere((a) => a.label == group);
        menu.submenu!.whereType<IdeMenuAction>().single.onSelected!();
      }

      pick(0, '标准组');
      pick(1, 'Claude 组');
      pick(2, '高速组');
      await tester.pumpAndSettle();
      expect(store.defaultModel, modelRef(store.groups.first.id, 'gpt-5'));
      expect(store.auxiliaryModel, modelRef(store.groups[1].id, 'claude-test'));
      expect(store.imageModel, modelRef(store.groups.last.id, 'gpt-image-2.6'));
      expect(find.text('高速组 · gpt-image-2.6'), findsOneWidget);
      await tester.tap(find.text('高速组'));
      await tester.pumpAndSettle();
      expect(find.byType(ProviderSettingsPage), findsOneWidget);
      expect(find.text('角色映射'), findsOneWidget);
      expect(find.text('高级'), findsOneWidget);
      expect(find.widgetWithText(IdeButton, '测试连接'), findsOneWidget);
      expect(find.text('删除上游'), findsNothing);
      expect(find.textContaining('group-42'), findsNothing);
      expect(store.enabled.map((p) => p.name), ['标准组', 'Claude 组']);
      expect(ImageTools.imageModels(store).single.provider.name, '高速组');
      await tester.tap(find.byType(ModelCheckbox).first);
      await tester.pumpAndSettle();
      expect(ImageTools.imageModels(store), isEmpty);
      await tester.tap(find.byType(IdeBackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(IdeButton, '刷新'));
      await tester.pumpAndSettle();
      expect(store.groups.last.models.single.enabled, isFalse);
      expect(store.imageModel, modelRef(store.groups.last.id, 'gpt-image-2.6'));
      expect(store.defaultModel, modelRef(store.groups.first.id, 'gpt-5'));
      await tester.ensureVisible(find.text('退出账号'));
      await tester.tap(find.text('退出账号'));
      await tester.pumpAndSettle();
      expect(auth.loggedOut, isTrue);
      expect(session.value, isFalse);
      expect(store.groups, isEmpty);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );
}
