import 'package:flutter/widgets.dart';

import '../../ide/ide_button.dart';
import '../../ide/ide_menu.dart';
import '../../relay/relay_auth.dart';
import '../../relay/relay_keys.dart';
import '../../relay/relay_session.dart';
import 'settings_dropdown.dart';
import '../../l10n/l10n.dart';
import '../../relay/relay_providers.dart';
import 'relay_account_overview.dart';
import 'settings_widgets.dart';

/// The standalone client's only upstream is managed by its signed-in account.
class RelayModelsPage extends StatefulWidget {
  const RelayModelsPage({super.key, required this.store, this.session});

  final RelaySession? session;
  final RelayProviders? store;

  @override
  State<RelayModelsPage> createState() => _RelayModelsPageState();
}

class _RelayModelsPageState extends State<RelayModelsPage> {
  List<RelayGroup> groups = const [];
  bool busy = false;
  bool refreshingGroups = false;
  int groupAction = 0;
  bool signingOut = false;
  String? error;

  @override
  void initState() {
    super.initState();
    groups = widget.session?.auth.cachedGroups ?? const [];
    _load(onOpen: true);
  }

  Future<void> _act(Future<void> Function() action) async {
    if (busy || signingOut || !mounted) return;
    setState(() { busy = true; error = null; });
    try {
      await action();
    } on RelayAuthException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = '操作未完成，请重试。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _load({bool onOpen = false}) async {
    if (refreshingGroups || busy || signingOut) return;
    final action = groupAction;
    final auth = widget.session?.auth;
    final store = widget.store;
    final previous = auth?.groupId;
    setState(() { refreshingGroups = true; error = null; });
    try {
      final updated = auth == null ? const <RelayGroup>[] :
          await (onOpen ? auth.groupsForPage() : auth.availableGroups());
      if (!mounted || signingOut || action != groupAction) return;
      groups = updated;
      if (previous != null && previous != auth?.groupId) await store?.groupChanged();
    } catch (e) {
      if (mounted && !signingOut && action == groupAction && groups.isEmpty) {
        error = e is RelayAuthException ? e.message : '获取分组失败，请重试。';
      }
    } finally {
      if (mounted) setState(() => refreshingGroups = false);
    }
  }

  Future<void> _logout() async {
    final session = widget.session;
    if (session == null || signingOut) return;
    setState(() => signingOut = true);
    try {
      await session.logout();
    } on RelayAuthException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => signingOut = false);
    }
  }

  Future<void> _switch(int id) => _act(() async {
    final session = widget.session;
    if (session == null || session.auth.groupId == id) return;
    groupAction++;
    final store = widget.store;
    await session.auth.switchGroup(id);
    if (session.value) await store?.groupChanged();
  });

  @override
  Widget build(BuildContext context) {
    final providers = widget.store;
    final auth = widget.session?.auth;
    if (providers == null) {
      return SettingsPage(title: context.l10n.modelsProviders, children: const []);
    }
    return ListenableBuilder(
      listenable: providers,
      builder: (context, _) => SettingsPage(
        title: context.l10n.modelsTitle,
        children: [
          RelayAccountPanel(key: ObjectKey(auth), auth: auth),
          SettingsCard(children: [
            SettingsRow(
              label: '当前分组',
              description: groups.where((g) => g.id == auth?.groupId).firstOrNull?.name ??
                  auth?.groupName ?? (auth?.groupId == null ? '待确认' : '分组 #${auth!.groupId}'),
              trailing: busy || groups.isEmpty
                  ? IdeButton(label: busy || refreshingGroups ? '处理中…' : '重新获取分组', onPressed: busy || refreshingGroups ? null : _load)
                  : SettingsDropdown(
                      current: '切换分组',
                      semanticLabel: '切换密钥分组',
                      entries: () => [for (final group in groups) IdeMenuAction(
                        group.name, checked: group.id == auth?.groupId,
                        onSelected: () => _switch(group.id),
                      )],
                    ),
            ),
            if (!busy && !refreshingGroups && groups.isEmpty && error == null)
              const Padding(padding: EdgeInsets.all(8), child: Text('暂无可切换的 OpenAI 分组。')),
            if (error case final message?)
              Padding(padding: const EdgeInsets.all(8), child: Text(message)),
            SettingsRow(
              label: '对话模型',
              description: providers.listFailed
                  ? '未能获取模型列表，请检查网络后刷新。'
                  : '${providers.relay?.enabledModels.length ?? 0} 个对话模型',
              trailing: IdeButton(
                label: providers.loading ? '正在获取…' : '刷新模型',
                onPressed: providers.loading || providers.relay == null
                    ? null
                    : providers.refresh,
              ),
            ),
            SettingsRow(
              label: '切换账号',
              description: '退出后可使用其他账号登录，不会删除现有密钥。',
              trailing: IdeButton(label: signingOut ? '正在退出…' : '退出账号',
                  onPressed: signingOut || widget.session == null ? null : _logout),
            ),
          ]),
        ],
      ),
    );
  }
}
