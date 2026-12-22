import 'dart:async';

import 'package:flutter/foundation.dart';

import 'relay_auth.dart';

/// Shared by the startup screen and every workbench window.
class RelaySession extends ValueNotifier<bool> {
  RelaySession(this.auth) : super(false);

  static final current = RelaySession(RelayAuth());
  final RelayAuth auth;
  Timer? _timer;
  bool _loggingIn = false;
  int _generation = 0;
  int _failures = 0;
  bool _restoringExpired = false;

  Future<void> restore() async {
    final expiry = await auth.restore();
    if (expiry != null) _unlock(expiry);
  }

  Future<void> login(String email, String password, {bool remember = false}) async {
    if (_loggingIn) throw const RelayAuthException('另一个窗口正在登录，请稍候。');
    _loggingIn = true;
    try {
      _unlock(remember ? await auth.loginRemembered(email, password) : await auth.login(email, password));
    } finally {
      _loggingIn = false;
    }
  }

  void _unlock(DateTime expiry) {
    _timer?.cancel();
    final remaining = expiry.difference(DateTime.now());
    final generation = ++_generation;
    _failures = 0;
    _restoringExpired = remaining <= Duration.zero && auth.remembersPassword;
    value = remaining > Duration.zero || auth.remembersPassword;
    if (!value) return;
    if (auth.remembersPassword) {
      _scheduleRenew(remaining, generation);
    } else {
      _timer = Timer(remaining, () => value = false);
    }
    if (remaining > Duration.zero) _prefetch();
  }

  void _prefetch() {
    auth.refreshAccount().ignore();
    auth.refreshUsage().ignore();
    auth.availableGroups().ignore();
  }

  void _scheduleRenew(Duration remaining, int generation) {
    // Five minutes before expiry, or at 80% of a short token's lifetime.
    final ms = remaining.inMilliseconds;
    final delay = ms <= 0 ? Duration.zero : Duration(milliseconds: ms - (ms ~/ 5).clamp(0, 300000));
    _timer = Timer(delay, () => _renew(generation));
  }

  Future<void> _renew(int generation) async {
    if (generation != _generation) return;
    try {
      final expiry = await auth.renew();
      if (generation != _generation) return;
      _failures = 0;
      _scheduleRenew(expiry.difference(DateTime.now()), generation);
      // A remembered login unlocks offline before the account API is usable.
      // Wake model listeners once on recovery, not on routine token rotations.
      if (_restoringExpired) {
        _restoringExpired = false;
        notifyListeners();
      }
      _prefetch();
    } on RelayRenewalDenied {
      if (generation == _generation) value = false;
    } on RelayAuthException {
      if (generation != _generation) return;
      // Account APIs need the access token; the model key is independent.
      // A network outage is not a user sign-out.
      _timer = Timer(Duration(seconds: (15 << _failures.clamp(0, 5)).clamp(15, 300)), () => _renew(generation));
      _failures++;
    }
  }

  Future<void> logout() async {
    await auth.logout();
    ++_generation;
    _timer?.cancel();
    value = false;
  }

  @override
  void dispose() {
    ++_generation;
    _timer?.cancel();
    super.dispose();
  }
}
