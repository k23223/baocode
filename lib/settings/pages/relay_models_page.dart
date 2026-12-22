import 'package:flutter/widgets.dart';

import '../../ide/ide_button.dart';
import '../../l10n/l10n.dart';
import '../../relay/relay_auth.dart';
import '../../relay/relay_providers.dart';
import '../../relay/relay_session.dart';
import '../../workspace/workspace.dart';
import 'models_page.dart';
import 'relay_account_overview.dart';
import 'settings_widgets.dart';

/// Only the account and automatic provisioning are specific to Relay.
class RelayModelsPage extends StatefulWidget {
  const RelayModelsPage({
    super.key,
    required this.store,
    this.session,
    this.workspace,
  });

  final RelaySession? session;
  final RelayProviders? store;
  final Workspace? workspace;

  @override
  State<RelayModelsPage> createState() => _RelayModelsPageState();
}

class _RelayModelsPageState extends State<RelayModelsPage> {
  bool signingOut = false;
  String? error;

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

  @override
  Widget build(BuildContext context) {
    final providers = widget.store;
    final auth = widget.session?.auth;
    if (providers == null) {
      return SettingsPage(title: context.l10n.modelsTitle, children: const []);
    }
    return ModelsSettingsPage(
      providers: providers,
      workspace: widget.workspace,
      listModels: providers.listModels,
      accountPanel: RelayAccountPanel(key: ObjectKey(auth), auth: auth),
      groupActions: ListenableBuilder(
        listenable: providers,
        builder: (context, _) => SettingsCard(
          children: [
            SettingsRow(
              label: '刷新模型',
              description: providers.listFailed
                  ? '未能获取全部分组或模型，请检查网络后重试。'
                  : null,
              trailing: IdeButton(
                label: providers.loading ? '正在获取…' : '刷新',
                onPressed: providers.loading || signingOut
                    ? null
                    : providers.refresh,
              ),
            ),
            SettingsRow(
              label: '切换账号',
              description: error ?? '退出后可使用其他账号登录，不会删除现有密钥。',
              trailing: IdeButton(
                label: signingOut ? '正在退出…' : '退出账号',
                onPressed: signingOut || widget.session == null
                    ? null
                    : _logout,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
