import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'relay_auth.dart';
import 'relay_session.dart';

class RelayLoginApp extends StatefulWidget {
  const RelayLoginApp({super.key, required this.session, this.initialError});
  final RelaySession session;
  final String? initialError;

  @override
  State<RelayLoginApp> createState() => _RelayLoginState();
}

class _RelayLoginState extends State<RelayLoginApp> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  bool remember = false;
  late String? error = widget.initialError;

  @override
  void initState() {
    super.initState();
    _loadRememberedCredentials();
  }

  Future<void> _loadRememberedCredentials() async {
    final credentials = await widget.session.auth.readRememberedCredentials();
    if (!mounted || credentials == null) return;
    setState(() {
      email.text = credentials.$1;
      password.text = credentials.$2;
      remember = true;
    });
  }

  Future<void> submit() async {
    if (busy) return;
    if (email.text.trim().isEmpty || password.text.isEmpty) {
      setState(() => error = '请输入邮箱和密码。');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.session.login(email.text, password.text, remember: remember);
    } on RelayAuthException catch (failure) {
      if (mounted) setState(() => error = failure.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  static const gold = Color(0xffe6bc7e);
  static const canvas = Color(0xff262624);
  static const ink = Color(0xffeeebe6);
  static const muted = Color(0xffbbb8b1);

  InputDecoration field(String label) => InputDecoration(
    labelText: label,
    labelStyle: const TextStyle(color: muted),
    floatingLabelStyle: const TextStyle(color: gold),
    filled: true,
    fillColor: const Color(0xff333330),
    border: const OutlineInputBorder(
      borderSide: BorderSide.none,
      borderRadius: BorderRadius.all(Radius.circular(8)),
    ),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '一元中转客户端',
    debugShowCheckedModeBanner: false,
    theme: buildAppTheme().copyWith(
      colorScheme: const ColorScheme.dark(primary: gold, onPrimary: canvas, surface: canvas, onSurface: ink),
      textSelectionTheme: const TextSelectionThemeData(cursorColor: gold, selectionColor: Color(0x55e6bc7e)),
    ),
    home: Scaffold(
      backgroundColor: canvas,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, bounds) {
          final inset = ((bounds.maxWidth - 400) / 2).clamp(20.0, double.infinity).toDouble();
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: bounds.maxHeight),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: inset, vertical: 40),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('一元中转客户端', textAlign: TextAlign.center, style: TextStyle(color: gold, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 12),
                    const Text('登录工作台', textAlign: TextAlign.center, style: TextStyle(color: ink, fontSize: 24, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    const Text('使用你的 mxouai.com 账号继续', textAlign: TextAlign.center, style: TextStyle(color: muted)),
                    const SizedBox(height: 24),
                    TextField(
                      controller: email, autofocus: true, enabled: !busy,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      style: const TextStyle(color: ink), decoration: field('邮箱'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: password, enabled: !busy, obscureText: true,
                      autocorrect: false, enableSuggestions: false,
                      onSubmitted: (_) => submit(),
                      style: const TextStyle(color: ink), decoration: field('密码'),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('记住密码', style: TextStyle(color: ink)),
                      value: remember,
                      onChanged: busy ? null : (value) => setState(() => remember = value ?? false),
                    ),
                    if (error case final message?) ...[
                      const SizedBox(height: 12),
                      Text(message, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: gold, foregroundColor: canvas, minimumSize: const Size(0, 40), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                      onPressed: busy ? null : submit,
                      child: Text(busy ? '正在登录…' : '登录'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    ),
  );
}
