import 'dart:async';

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
  final confirmation = TextEditingController();
  final verification = TextEditingController();
  final invitation = TextEditingController();
  bool registering = false;
  bool requesting = false;
  int remaining = 0;
  Timer? timer;
  String? notice;
  bool busy = false;

  void switchForm(bool registration, {String? message}) {
    setState(() {
      registering = registration;
      password.clear();
      confirmation.clear();
      verification.clear();
      invitation.clear();
      remember = false;
      error = null;
      notice = message;
    });
  }

  bool get validEmail => RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email.text.trim());

  Future<void> sendCode(BuildContext formContext) async {
    final messenger = ScaffoldMessenger.of(formContext);
    if (busy || requesting || remaining > 0) return;
    if (!validEmail) {
      setState(() => error = '请输入有效的邮箱地址。');
      return;
    }
    setState(() { requesting = true; error = null; notice = null; });
    try {
      final seconds = await widget.session.auth.sendVerificationCode(email.text);
      if (!mounted) return;
      setState(() => remaining = seconds);
      messenger
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text('验证码已发送，请查收邮件。'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 3),
        ));
      if (seconds > 0) {
        timer = Timer.periodic(const Duration(seconds: 1), (tick) {
          setState(() => remaining--);
          if (remaining == 0) tick.cancel();
        });
      }
    } on RelayAuthException catch (failure) {
      if (mounted) setState(() => error = failure.message);
    } finally {
      if (mounted) setState(() => requesting = false);
    }
  }
  bool remember = false;
  late String? error = widget.initialError;

  @override
  void initState() {
    super.initState();
    _loadRememberedCredentials();
  }

  Future<void> _loadRememberedCredentials() async {
    final credentials = await widget.session.auth.readRememberedCredentials();
    if (!mounted || credentials == null || registering || email.text.isNotEmpty || password.text.isNotEmpty) return;
    setState(() {
      email.text = credentials.$1;
      password.text = credentials.$2;
      remember = true;
    });
  }

  Future<void> submit() async {
    if (busy || requesting) return;
    if (registering) {
      final problem = !validEmail ? '请输入有效的邮箱地址。'
          : password.text.isEmpty ? '请输入密码。'
          : confirmation.text != password.text ? '两次输入的密码不一致。'
          : verification.text.trim().isEmpty ? '请输入邮箱验证码。' : null;
      if (problem != null) {
        setState(() => error = problem);
        return;
      }
    }
    if (email.text.trim().isEmpty || password.text.isEmpty) {
      setState(() => error = '请输入邮箱和密码。');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (registering) {
        await widget.session.auth.register(email.text, password.text, verification.text, invitation.text);
        if (mounted) switchForm(false, message: '注册成功，请登录。');
        return;
      }
      await widget.session.login(email.text, password.text, remember: remember);
    } on RelayAuthException catch (failure) {
      if (mounted) setState(() => error = failure.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    verification.dispose();
    invitation.dispose();
    confirmation.dispose();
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
                    Text(registering ? '注册账号' : '登录工作台', textAlign: TextAlign.center, style: const TextStyle(color: ink, fontSize: 24, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    const Text('使用你的 mxouai.com 账号继续', textAlign: TextAlign.center, style: TextStyle(color: muted)),
                    const SizedBox(height: 24),
                    TextField(
                      controller: email, autofocus: true, enabled: !busy && !requesting,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      style: const TextStyle(color: ink), decoration: field('邮箱'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: password, enabled: !busy, obscureText: true,
                      autocorrect: false, enableSuggestions: false,
                      textInputAction: registering ? TextInputAction.next : TextInputAction.done,
                      onSubmitted: registering ? null : (_) => submit(),
                      style: const TextStyle(color: ink), decoration: field('密码'),
                    ),
                    if (registering) ...[
                      const SizedBox(height: 12),
                      TextField(controller: confirmation, enabled: !busy, obscureText: true,
                        autocorrect: false, enableSuggestions: false, textInputAction: TextInputAction.next,
                        decoration: field('确认密码')),
                      const SizedBox(height: 12),
                      TextField(controller: verification, enabled: !busy,
                        textInputAction: TextInputAction.next, decoration: field('邮箱验证码').copyWith(
                          suffixIcon: TextButton(onPressed: busy || requesting || remaining > 0 ? null : () => sendCode(context),
                            child: Text(requesting ? '发送中…' : remaining > 0 ? '${remaining}s 后重发' : '发送验证码')))),
                      const SizedBox(height: 12),
                      TextField(controller: invitation, enabled: !busy, decoration: field('邀请码（选填）'),
                        onSubmitted: (_) => submit()),
                    ],
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (!registering) Expanded(
                          child: CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: const Text('记住密码', style: TextStyle(color: ink)),
                            value: remember,
                            onChanged: busy ? null : (value) => setState(() => remember = value ?? false),
                          ),
                        ),
                        TextButton(
                          onPressed: busy || requesting ? null : () => switchForm(!registering),
                          child: Text(registering ? '返回登录' : '前往注册'),
                        ),
                      ],
                    ),
                    if (error == null && notice != null) Text(notice!, textAlign: TextAlign.center),
                    if (error case final message?) ...[
                      const SizedBox(height: 12),
                      Text(message, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: gold, foregroundColor: canvas, minimumSize: const Size(0, 40), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                      onPressed: busy || requesting ? null : submit,
                      child: Text(registering ? (busy ? '正在注册…' : '注册') : (busy ? '正在登录…' : '登录')),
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
