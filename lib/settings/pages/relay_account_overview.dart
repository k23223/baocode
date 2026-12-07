import 'package:flutter/material.dart';

import '../../ide/ide_button.dart';
import '../../relay/relay_auth.dart';
import '../../relay/relay_dashboard.dart';
import '../../theme/codicons.dart';
import '../../usage/ui/usage_style.dart';
import 'relay_recharge_dialog.dart';
import 'settings_widgets.dart';

/// The two panels load independently: usage being unavailable must not hide
/// the user's balance, and an unavailable metric is never a measured zero.
class RelayAccountPanel extends StatefulWidget {
  const RelayAccountPanel({super.key, required this.auth});
  final RelayAuth? auth;

  @override
  State<RelayAccountPanel> createState() => _RelayAccountPanelState();
}

class _RelayAccountPanelState extends State<RelayAccountPanel> {
  late Future<RelayAccountOverview?> account;
  late Future<RelayUsageOverview?> usage;

  bool manual = false;

  void load({bool force = false}) {
    manual = force;
    account = widget.auth?.refreshAccount(force: force) ?? Future.value(null);
    usage = widget.auth?.refreshUsage(force: force) ?? Future.value(null);
    // A refresh may fail before the next frame attaches the FutureBuilders.
    // Mark both futures observed now; the builders still receive the errors.
    account.ignore();
    usage.ignore();
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(RelayAccountPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.auth != oldWidget.auth) load();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<RelayAccountOverview?>(
    future: account,
    builder: (context, a) => FutureBuilder<RelayUsageOverview?>(
      future: usage,
      builder: (context, u) {
        final waiting = a.connectionState != ConnectionState.done || u.connectionState != ConnectionState.done;
        final profile = widget.auth?.accountCache.value ?? a.data;
        final data = widget.auth?.usageCache.value ?? u.data;
        String points(double? amount, int digits) => amount == null ? '—' : '${amount.toStringAsFixed(digits)} 积分';
        String tokens(int? count) => count == null ? '—' : UsageFormat.tokens(count, compactThousands: true);
        final responseMs = data?.averageResponseMs;
        const balanceLabel = '可用积分';
        final metrics = <(String, IconData, String)>[
          (balanceLabel, Icons.stars_outlined, points(profile?.balance, 2)),
          ('今日请求', Codicons.graph, data?.todayRequests?.toString() ?? '—'),
          ('今日消费', Icons.stars_outlined, points(data?.todayCost, 4)),
          ('今日 Token', Codicons.layers, tokens(data?.todayTokens)),
          ('累计 Token', Codicons.database, tokens(data?.totalTokens)),
          ('平均响应', Codicons.clock, responseMs == null ? '—' : '${responseMs.round() / 1000} 秒'),
        ];
        final email = profile?.email ?? widget.auth?.email;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('当前账号', style: SettingsText.heading),
              Text(email ?? '已登录', style: SettingsText.description, overflow: TextOverflow.ellipsis),
            ])),
            IdeButton(label: waiting && manual ? '正在刷新…' : '刷新统计', onPressed: widget.auth == null || (waiting && manual) ? null : () => setState(() => load(force: true))),
          ]),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, bounds) {
            final n = bounds.maxWidth >= 630 ? 3 : bounds.maxWidth >= 320 ? 2 : 1;
            return Wrap(spacing: 10, runSpacing: 10, children: [
              for (final (label, icon, value) in metrics)
                SizedBox(width: (bounds.maxWidth - 10 * (n - 1)) / n, child: SettingsCard(children: [
                  Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(icon, size: 15, color: SettingsText.label.color),
                      const SizedBox(width: 8),
                      Expanded(child: Text(label, style: SettingsText.label)),
                      if (label == balanceLabel)
                        IdeButton(label: '充值', onPressed: widget.auth == null ? null : () => showDialog<void>(
                          context: context, barrierDismissible: false,
                          builder: (_) => RelayRechargeDialog(auth: widget.auth!, onPaid: () {
                            if (mounted) setState(() => load(force: true));
                          }),
                        )),
                    ]),
                    const SizedBox(height: 8),
                    Tooltip(message: value, child: FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: SettingsText.title))),
                  ])),
                ])),
            ]);
          }),
          if ((a.hasError && (manual || profile == null)) || (u.hasError && (manual || data == null)))
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('${[if (a.hasError) '账号信息', if (u.hasError) '用量统计'].join('、')}获取失败，请刷新重试。', style: SettingsText.description)),
        ]);
      },
    ),
  );
}
