import 'package:baocode/models/secret_store.dart';
import 'package:baocode/models/upstream.dart';
import 'package:baocode/relay/relay_auth.dart';
import 'package:baocode/relay/relay_dashboard.dart';
import 'package:baocode/relay/relay_keys.dart';
import 'package:baocode/relay/relay_session.dart';
import 'package:baocode/ide/ide_menu.dart';
import 'package:baocode/relay/relay_providers.dart';
import 'package:baocode/settings/pages/relay_models_page.dart';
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

void main() {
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
    expect(find.text('可用余额'), findsOneWidget);
    for (final value in [r'$12.50', '0', r'$0.1250', '812', '9400', '121 ms']) {
      expect(find.text(value), findsOneWidget);
    }
    auth.statsOffline = true;
    await tester.tap(find.text('刷新统计'));
    await tester.pumpAndSettle();
    expect(find.text('用量统计获取失败，请刷新重试。'), findsOneWidget);
    expect(find.text(r'$12.50'), findsOneWidget);
    expect(find.text('—'), findsNothing);
    expect(find.text(r'$0.1250'), findsOneWidget);
    expect(find.text('9400'), findsOneWidget);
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
