import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../relay/relay_auth.dart';
import '../../workspace/editor_launcher.dart' show openExternal;

class RelayRechargeDialog extends StatefulWidget {
  const RelayRechargeDialog({super.key, required this.auth, required this.onPaid, this.open = openExternal});
  final RelayAuth auth;
  final VoidCallback onPaid;
  final Future<bool> Function(String) open;

  @override
  State<RelayRechargeDialog> createState() => _RelayRechargeDialogState();
}

class _RelayRechargeDialogState extends State<RelayRechargeDialog> {
  static const presets = [5, 10, 20, 50, 100, 200];
  static const charcoal = Color(0xff282827);
  static const ivory = Color(0xffe1e0dc);
  static const gold = Color(0xffe3bf8f);
  final custom = TextEditingController();
  int? selected = presets.first;

  RelayPaymentOrder? order;
  Timer? poll;
  bool creating = false;
  bool checking = false;
  bool finished = false;
  String statusText = '等待支付';
  String? error;
  bool openFailed = false;

  Timer? countdown;
  late DateTime deadline;
  String method = 'alipay';
  int get secondsLeft => (deadline.difference(clock.now()).inMilliseconds / 1000).ceil().clamp(0, 300);
  String get remaining => '${(secondsLeft ~/ 60).toString().padLeft(2, '0')}:${(secondsLeft % 60).toString().padLeft(2, '0')}';

  Future<void> create(double amount, String paymentType) async {
    if (creating || order != null) return;
    setState(() { creating = true; error = null; });
    try {
      final created = await widget.auth.createPaymentOrder(amount, paymentType: paymentType);
      if (!mounted) return;
      final limit = clock.now().add(const Duration(minutes: 5));
      deadline = created.expiry.isBefore(limit) ? created.expiry : limit;
      setState(() { order = created; method = paymentType; });
      if (secondsLeft == 0) { await check(); return; }
      countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
        setState(() {});
        if (secondsLeft == 0) { timer.cancel(); check(); }
      });
      poll = Timer(const Duration(seconds: 3), check);
      try {
        final opened = await widget.open(created.url.toString());
        if (mounted) setState(() => openFailed = !opened);
      } catch (_) {
        if (mounted) setState(() => openFailed = true);
      }
    } catch (e) {
      if (mounted) setState(() => error = e is RelayAuthException ? e.message : '创建订单失败，请稍后重试。');
    } finally {
      if (mounted) setState(() => creating = false);
    }
  }

  Widget header(String title, {bool enabled = true}) => Row(children: [
    Expanded(child: Text(title)),
    IconButton(tooltip: '关闭', onPressed: enabled ? () => Navigator.pop(context) : null,
      icon: const CustomPaint(size: Size.square(16), painter: _CloseMark())),
  ]);

  Future<void> check() async {
    if (checking || finished) return;
    poll?.cancel();
    setState(() => checking = true);
    final current = order!;
    try {
      final status = await widget.auth.paymentOrderStatus(current.id);
      if (!mounted) return;
      error = null;
      switch (status) {
        case 'PAID': case 'SUCCESS': case 'COMPLETED':
          statusText = '支付成功';
          finished = true;
          widget.onPaid();
        case 'EXPIRED': case 'FAILED': case 'CANCELLED': case 'CANCELED':
          statusText = status == 'EXPIRED' ? '订单已过期' : '支付未完成';
          finished = true;
        default:
          statusText = secondsLeft > 0 ? '等待支付' : '支付时限已到';
      }
    } catch (_) {
      if (mounted) error = '暂时无法查询订单，请重试。';
    } finally {
      if (mounted) {
        setState(() => checking = false);
        if (finished) countdown?.cancel();
        if (!finished && secondsLeft > 0) {
          poll = Timer(const Duration(seconds: 3), check);
        }
      }
    }
  }

  static int bonus(double amount) => amount >= 500 ? 5 : amount >= 50 ? 2 : 0;
  static String credit(double amount) =>
      (amount * 5 * (100 + bonus(amount)) / 100).toStringAsFixed(2);

  @override
  void dispose() {
    poll?.cancel();
    countdown?.cancel();
    custom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const colors = ColorScheme.dark(primary: gold, surface: charcoal, onSurface: ivory,
      secondaryContainer: Color(0xff333330), onSecondaryContainer: ivory);
    final theme = ThemeData(colorScheme: colors).copyWith(textTheme:
      ThemeData.dark().textTheme.apply(bodyColor: ivory, displayColor: ivory));
    final input = custom.text.trim();
    final amount = selected?.toDouble() ??
        (RegExp(r'^\d{1,9}(?:\.\d{0,2})?$').hasMatch(input) ? double.tryParse(input) : null);
    final valid = amount != null && amount > 0;
    final current = order;
    if (current != null) {
      return Theme(data: theme, child: AlertDialog(
        title: header(!finished && secondsLeft == 0 ? '支付时限已到' : statusText),
        scrollable: true,
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('订单 #${current.id}　实付 ${current.payAmount.toStringAsFixed(2)} 元'),
          if (!finished) Text('剩余时间 $remaining'),
          if (!finished && secondsLeft > 0) Text(openFailed ? '浏览器打开失败，请关闭后重新下单。'
            : '请在已打开的浏览器中完成${method == 'wxpay' ? '微信' : '支付宝'}支付。'),
          if (error != null) Text(error!),
        ]),
        actions: [
          if (!finished) TextButton(onPressed: checking ? null : check, child: const Text('查询状态')),
        ],
      ));
    }
    return PopScope(canPop: !creating, child: Theme(data: theme, child: AlertDialog(
      backgroundColor: charcoal,
      title: header('积分充值', enabled: !creating),
      scrollable: true,
      content: SizedBox(width: 386, child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('快捷金额', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(spacing: 10, runSpacing: 14, children: [
            for (final value in presets)
              SizedBox(width: 122, child: Stack(clipBehavior: Clip.none, children: [
                Semantics(selected: selected == value, child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    backgroundColor: selected == value ? const Color(0xff37342e) : charcoal,
                    foregroundColor: ivory,
                    side: BorderSide(color: selected == value ? gold : const Color(0xff797771)),
                  ),
                  onPressed: () => setState(() { custom.clear(); selected = value; }),
                  child: Column(children: [
                    Text('$value 元', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 18)),
                    const SizedBox(height: 4),
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Image.asset('assets/icons/relay_points.png', width: 14, height: 14, color: gold),
                      const SizedBox(width: 4),
                      Flexible(child: Text('${credit(value.toDouble()).replaceFirst('.00', '')} 积分',
                        style: const TextStyle(fontSize: 12))),
                    ]),
                  ]),
                )),
                if (bonus(value.toDouble()) > 0)
                  Positioned(right: -2, top: -6, child: IgnorePointer(child: Transform.rotate(
                    angle: 0.12, child: DecoratedBox(
                      decoration: BoxDecoration(color: const Color(0xffc72229), borderRadius: BorderRadius.circular(5)),
                      child: CustomPaint(foregroundPainter: const _Stitch(), child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 6),
                        child: Text('+${bonus(value.toDouble())}%', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                      )),
                    ),
                  ))),
              ])),
          ]),
          const SizedBox(height: 16),
          TextField(controller: custom,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: '自定义金额', suffixText: '元', border: const OutlineInputBorder(),
              errorText: input.isNotEmpty && !valid ? '请输入正数，最多 9 位整数和 2 位小数' : null),
            onChanged: (_) => setState(() => selected = null),
          ),
          const SizedBox(height: 16),
          Text(valid ? '预计到账：${credit(amount)} 积分' : '预计到账：—', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          if (error != null) Text(error!, style: TextStyle(color: colors.error)),
        ],
      )),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        OutlinedButton.icon(
          onPressed: valid && !creating ? () => create(amount, 'wxpay') : null,
          icon: const _PaymentIcon('wechat-pay-fill'),
          label: const Text('微信支付'),
        ),
        FilledButton.icon(
          onPressed: valid && !creating ? () => create(amount, 'alipay') : null,
          icon: const _PaymentIcon('alipay-fill'),
          label: const Text('支付宝支付'),
        ),
      ],
    )));
  }
}

// Payment marks from Remix Icon 4.6.0 (Logos).
class _PaymentIcon extends StatelessWidget {
  const _PaymentIcon(this.name);
  final String name;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/$name.svg',
    width: 18,
    height: 18,
    excludeFromSemantics: true,
    colorFilter: ColorFilter.mode(DefaultTextStyle.of(context).style.color!, BlendMode.srcIn),
  );
}

class _CloseMark extends CustomPainter {
  const _CloseMark();

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = _RelayRechargeDialogState.ivory
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    final box = (Offset.zero & size).deflate(3);
    canvas.drawLine(box.topLeft, box.bottomRight, pen);
    canvas.drawLine(box.topRight, box.bottomLeft, pen);
  }

  @override
  bool shouldRepaint(_CloseMark oldDelegate) => false;
}

class _Stitch extends CustomPainter {
  const _Stitch();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(2), const Radius.circular(3),
    ));
    final edge = path.computeMetrics().first;
    final pen = Paint()..style = PaintingStyle.stroke..color = Colors.white..strokeWidth = 0.8;
    for (double start = 0; start < edge.length; start += 4) {
      canvas.drawPath(edge.extractPath(start, start + 2), pen);
    }
  }

  @override
  bool shouldRepaint(_Stitch oldDelegate) => false;
}
