import 'dart:convert';

import '../models/secret_store.dart';
import 'relay_dashboard.dart';
import 'overview_cache.dart';
import 'relay_keys.dart';
import 'relay_auth_stub.dart'
    if (dart.library.io) 'relay_auth_io.dart' as platform;

class RelayAuthException implements Exception {
  const RelayAuthException(this.message);
  final String message;

  @override
  String toString() => message;
}

class RelayRenewalDenied extends RelayAuthException {
  const RelayRenewalDenied() : super('登录已失效，请重新验证账号。');
}

typedef RelayPaymentOrder = ({int id, Uri url, DateTime expiry, double payAmount});

typedef RelayRefresh = Future<(int, String)> Function(String refreshToken);
typedef RelayLogin = Future<(int, String)> Function(String email, String password);

/// The website session unlocks the client; it is not a model API key.
class RelayAuth {
  RelayAuth({SecretStore? store, this.registrationRequest = platform.requestRegistration, RelayLogin? request, RelayRefresh? refresh, RelayKeyTransport? keys, DateTime Function()? now})
    : _store = store ?? platform.relayStore(),
      _request = request ?? platform.requestLogin,
      _refresh = refresh ?? platform.requestRefresh,
      _keys = keys ?? platform.requestKey,
      _now = now ?? DateTime.now;

  static const sessionKey = 'com.mxouai.relay.desktop.session.v1';
  static const rememberedCredentialsKey = 'com.mxouai.relay.desktop.credentials.v1';
  final SecretStore _store;
  final RelayLogin _request;
  final Future<(int, String)> Function(String, Map<String, String>) registrationRequest;

  Future<Map<String, dynamic>> _registration(String path, Map<String, String> fields) async {
    try {
      final (status, body) = await registrationRequest('/api/v1/auth/$path', fields);
      if (status == 429) throw const RelayAuthException('请求过于频繁，请稍后重试。');
      final result = jsonDecode(body);
      if (result is Map<String, dynamic>) {
        if (result['reason'] == 'INVALID_VERIFY_CODE') {
          throw const RelayAuthException('邮箱验证码错误或已过期，请重新输入或获取验证码。');
        }
        if (status >= 200 && status < 300 && result['code'] == 0) return result;
      }
    } on RelayAuthException {
      rethrow;
    } on FormatException {
      // Do not expose raw response bodies to the form.
    } catch (_) {
      throw const RelayAuthException('无法连接中转服务，请检查网络后重试。');
    }
    throw const RelayAuthException('请求失败，请检查输入后重试。');
  }

  Future<int> sendVerificationCode(String email) async {
    final result = await _registration('send-verify-code', {'email': email.trim()});
    final data = result['data'];
    return switch (data) {
      {'countdown': final int seconds} when seconds >= 0 => seconds,
      _ => 60,
    };
  }

  Future<void> register(String email, String password, String code, String invitation) async {
    if (code.trim().isEmpty) throw const RelayAuthException('请输入邮箱验证码。');
    await _registration('register', {
      'email': email.trim(), 'password': password,
      'verify_code': code.trim(), 'aff_code': invitation.trim(),
    });
  }
  final RelayRefresh _refresh;
  String? _password;
  String? _refreshToken;
  Future<DateTime>? _renewing;
  bool get remembersPassword => _password != null;

  Future<(String, String)?> readRememberedCredentials() async {
    try {
      final raw = await _store.read(rememberedCredentialsKey);
      if (raw == null) return null;
      final data = jsonDecode(raw);
      if (data case {'email': String email, 'password': String password}
          when email.isNotEmpty && password.isNotEmpty) {
        return (email, password);
      }
    } catch (_) {
      // A bad or temporarily unavailable optional credential does not prevent sign-in.
    }
    return null;
  }
  final RelayKeyTransport _keys;
  String? _modelKey;
  String? get modelKey => _modelKey;

  String? _email;
  String? get email => _email;

  ManagedRelayKey? _key;
  String? _token;
  DateTime? _expiry;
  int _epoch = 0;
  int _groupRevision = 0;
  bool _switching = false;
  List<RelayGroup> _groups = const [];
  List<RelayGroup> get cachedGroups => _groups;
  DateTime? _groupsUpdatedAt;
  bool get hasGroupSnapshot => _groupsUpdatedAt != null;

  /// On navigation, render the restored snapshot first. Avoid repeating a
  /// just-finished prefetch; expired snapshots still remain visible offline.
  Future<List<RelayGroup>> groupsForPage() {
    final age = _groupsUpdatedAt == null ? null : _now().difference(_groupsUpdatedAt!);
    if (age != null && !age.isNegative && age < const Duration(seconds: 30)) {
      return Future.value(_groups);
    }
    return availableGroups();
  }
  Future<List<RelayGroup>>? _groupsRequest;
  int? get modelKeyId => _key?.id;
  int? get groupId => _key?.groupId;
  RelayGroup? get _currentGroup => _groups.where((g) => g.id == groupId).firstOrNull;
  String? get groupName => _currentGroup?.name ?? _key?.groupName;
  RelayPlatform get groupPlatform => _currentGroup?.platform ?? _key?.platform ?? RelayPlatform.openai;

  Future<void> _writes = Future.value();
  Future<void> _persist(Future<void> Function() action) {
    final pending = _writes.then((_) => action());
    _writes = pending.then<void>((_) {}, onError: (Object _) {});
    return pending;
  }

  void _check(int epoch) {
    if (epoch != _epoch) throw const RelayAuthException('登录账号已变化，请重试。');
  }

  void _requireSession(int epoch) {
    _check(epoch);
    if (_token == null || _expiry?.isAfter(_now()) != true || _modelKey == null) {
      throw const RelayAuthException('登录已失效，请重新登录。');
    }
  }

  final accountCache = OverviewCache<RelayAccountOverview>();
  final usageCache = OverviewCache<RelayUsageOverview>();

  Future<RelayAccountOverview> refreshAccount({bool force = false}) =>
      accountCache.refresh(accountOverview, () => persistOverview().ignore(), force: force);

  Future<RelayUsageOverview> refreshUsage({bool force = false}) =>
      usageCache.refresh(usageOverview, () => persistOverview().ignore(), force: force);

  Future<RelayAccountOverview> accountOverview() =>
      _overview('/api/v1/auth/me', RelayAccountOverview.fromData);

  Future<RelayUsageOverview> usageOverview() =>
      _overview('/api/v1/usage/dashboard/stats', RelayUsageOverview.fromData);

  Future<RelayPaymentOrder> createPaymentOrder(double amount, {required String paymentType}) => _requestData(
    '/api/v1/payment/orders', (data) {
      if (data case {'order_id': final int id, 'pay_url': final String link,
          'expires_at': final String expiry, 'pay_amount': final num payable}) {
        final uri = Uri.parse(link);
        if (id > 0 && uri.isScheme('https') && uri.host.isNotEmpty && uri.userInfo.isEmpty && payable == amount) {
          return (id: id, url: uri, expiry: DateTime.parse(expiry), payAmount: payable.toDouble());
        }
      }
      throw const FormatException();
    }, body: {'amount': amount, 'payment_type': paymentType, 'order_type': 'balance',
      'is_mobile': false, 'payment_source': 'hosted_redirect', 'return_url': 'https://mxouai.com/payment/result'},
  );

  Future<String> paymentOrderStatus(int id) => _requestData('/api/v1/payment/orders/$id', (data) {
    if (data case {'id': final int orderId, 'status': final String status} when orderId == id) {
      return status.toUpperCase();
    }
    throw const FormatException();
  });

  Future<T> _overview<T>(String path, T Function(Map<String, dynamic>) read) => _requestData(path, read);

  Future<T> _requestData<T>(String path, T Function(Map<String, dynamic>) read, {Map<String, Object?>? body}) async {
    final epoch = _epoch;
    _requireSession(epoch);
    final url = Uri.https('mxouai.com', path, body == null ? {'timezone': 'Asia/Shanghai'} : null);
    final (int, String) response;
    try {
      response = await _keys(body == null ? 'GET' : 'POST', url, _token!, body);
    } catch (_) {
      _requireSession(epoch);
      throw const RelayAuthException('无法连接中转服务，请检查网络后重试。');
    }
    _requireSession(epoch);
    final (status, responseBody) = response;
    if (status == 401) throw const RelayAuthException('登录已失效，请重新登录。');
    if (status < 200 || status >= 300) throw const RelayAuthException('中转服务请求失败，请稍后重试。');
    try {
      if (jsonDecode(responseBody) case {'code': 0, 'data': final Map<String, dynamic> data}) {
        return read(data);
      }
    } on FormatException {
      // Do not expose the upstream error page or raw account payload.
    }
    throw const RelayAuthException('中转返回了无效的数据，请稍后刷新。');
  }

  Future<List<RelayGroup>> availableGroups() => _groupsRequest ??= _readGroups(_epoch);

  Future<List<RelayGroup>> _readGroups(int epoch) async {
    try {
      return await _refreshGroups(epoch);
    } finally {
      if (epoch == _epoch) _groupsRequest = null;
    }
  }

  Future<List<RelayGroup>> _refreshGroups(int epoch) async {
    _requireSession(epoch);
    final token = _token!;
    final previous = _key;
    final revision = _groupRevision;
    final groups = await fetchRelayGroups(token, _keys);
    _requireSession(epoch);
    ManagedRelayKey key;
    try {
      key = previous == null
          ? await ensureRelayKey(token, _keys, existingValue: _modelKey!)
          : await readRelayKey(token, _keys, previous);
    } on RelayKeyNotFound {
      // A deleted key id is not proof that its name is free. Repeat the
      // login lookup and provision only after a complete, successful search.
      _requireSession(epoch);
      key = await ensureRelayKey(
        _token!, _keys, checkSession: () => _requireSession(epoch),
      );
    }
    _requireSession(epoch);
    final group = groups.where((g) => g.id == key.groupId).firstOrNull;
    if (group != null && key.platform != null && key.platform != group.platform) {
      throw const RelayAuthException('密钥与分组的协议不匹配，请刷新后重试。');
    }
    final protocol = group?.platform ?? key.platform ??
        (previous?.groupId == key.groupId ? previous?.platform : null);
    if (protocol != key.platform) {
      key = ManagedRelayKey(key.id, key.value, key.groupId, key.groupName, protocol);
    }
    if (!_switching && revision == _groupRevision &&
        (previous == null || previous.id != key.id || previous.value != key.value ||
            previous.groupId != key.groupId || previous.groupName != key.groupName ||
            previous.platform != key.platform)) {
      await _keep(token, _expiry!, key, _email, epoch);
    }
    _requireSession(epoch);
    _groups = groups;
    _groupsUpdatedAt = _now().toUtc();
    await persistOverview();
    _requireSession(epoch);
    return groups;
  }

  // Per-group credentials stay in this login only, never in settings or exports.
  final _groupKeys = <int, Future<ManagedRelayKey>>{};

  Future<ManagedRelayKey> keyForGroup(int id) async {
    final epoch = _epoch;
    void check() {
      _requireSession(epoch);
      if (!_groups.any((g) => g.id == id)) {
        throw const RelayAuthException('分组已不可用，请刷新后重试。');
      }
    }
    check();
    if (_key?.groupId == id) return _key!;
    final pending = _groupKeys[id] ??= ensureRelayKey(
      _token!, _keys, groupId: id, checkSession: check,
    );
    try {
      final key = await pending;
      check();
      if (key.platform != null && !_groups.any((g) => g.id == id && g.platform == key.platform)) {
        throw const RelayAuthException('密钥与分组的协议不匹配，请刷新后重试。');
      }
      return key;
    } finally {
      if (identical(_groupKeys[id], pending)) _groupKeys.remove(id);
    }
  }

  Future<void> switchGroup(int id) async {
    final epoch = _epoch;
    _requireSession(epoch);
    if (_switching) throw const RelayAuthException('正在切换分组，请稍候。');
    if (_key == null || !_groups.any((g) => g.id == id)) {
      throw const RelayAuthException('请选择该账号可用的分组。');
    }
    _switching = true;
    ++_groupRevision;
    try {
      final token = _token!;
      final changed = await changeRelayGroup(token, _keys, _key!, id);
      _requireSession(epoch);
      await _keep(token, _expiry!, changed, _email, epoch);
    } finally {
      if (epoch == _epoch) _switching = false;
    }
  }

  // macOS `security find-generic-password -w` may print the entire UTF-8
  // payload as hexadecimal when the JSON contains a non-ASCII group name.
  // Decode only this known JSON entry, never arbitrary passwords or API keys.
  static Object? _decodeSession(String raw) {
    if ((raw.startsWith('7b') || raw.startsWith('7B')) && raw.length.isEven &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(raw)) {
      return jsonDecode(utf8.decode([
        for (var i = 0; i < raw.length; i += 2)
          int.parse(raw.substring(i, i + 2), radix: 16),
      ]));
    }
    return jsonDecode(raw);
  }

  Map<String, Object?> _snapshot() => {
    if (_groupsUpdatedAt case final time?)
      'groups': {
        'as_of': time.toUtc().toIso8601String(),
        'items': [for (final g in _groups) {'id': g.id, 'name': g.name, 'platform': g.platform.name}],
      },
    if ((accountCache.value, accountCache.updatedAt) case (final account?, final time?))
      'account': {
        'as_of': time.toUtc().toIso8601String(),
        'email': ?account.email, 'balance': ?account.balance,
      },
    if ((usageCache.value, usageCache.updatedAt) case (final usage?, final time?))
      'usage': {
        'as_of': time.toUtc().toIso8601String(),
        'today_requests': ?usage.todayRequests, 'today_actual_cost': ?usage.todayCost,
        'today_tokens': ?usage.todayTokens, 'total_tokens': ?usage.totalTokens,
        'average_duration_ms': ?usage.averageResponseMs,
      },
  };

  /// Best effort only; cached display data must never block authentication.
  /// Use the same serialized keychain entry as the session: an old request
  /// cannot recreate a deleted session or overwrite a new account's overview.
  Future<void> persistOverview() async {
    final epoch = _epoch;
    final token = _token;
    if (token == null) return;
    try {
      await _persist(() async {
        if (epoch != _epoch) return;
        final raw = await _store.read(sessionKey);
        if (raw == null || epoch != _epoch) return;
        final data = _decodeSession(raw);
        if (data is! Map<String, dynamic> || data['access_token'] != token) return;
        data['overview'] = _snapshot();
        await _store.write(sessionKey, jsonEncode(data));
      });
    } catch (_) {
      // A locked keychain or a bad optional snapshot does not discard the
      // freshly fetched account information already available in memory.
    }
  }

  void _restoreSnapshot(Object? snapshot) {
    if (snapshot is! Map<String, dynamic>) return;
    void restore<T>(String field, T Function(Map<String, dynamic>) decode,
        void Function(T, DateTime) seed) {
      final data = snapshot[field];
      if (data is! Map<String, dynamic> || data['as_of'] is! String) return;
      final time = DateTime.tryParse(data['as_of'] as String);
      if (time == null || time.isAfter(_now())) return;
      seed(decode(data), time);
    }
    final groupSnapshot = snapshot['groups'];
    if (groupSnapshot case {'as_of': String iso, 'items': List items}) {
      final time = DateTime.tryParse(iso);
      final restored = <int, RelayGroup>{};
      for (final item in items) {
        if (item case {'id': int id, 'name': String name} when id > 0 && name.trim().isNotEmpty) {
          // Snapshots predating protocol support only contained OpenAI groups.
          final protocol = RelayPlatform.parse(item['platform'] ?? 'openai');
          if (protocol != null) restored[id] = RelayGroup(id, name, protocol);
        }
      }
      if (time != null && !time.isAfter(_now()) && restored.length == items.length) {
        _groups = List.unmodifiable(restored.values);
        _groupsUpdatedAt = time;
      }
    }
    restore('account', RelayAccountOverview.fromData, accountCache.seed);
    restore('usage', RelayUsageOverview.fromData, usageCache.seed);
  }

  Future<void> _keep(String token, DateTime expiry, ManagedRelayKey key, String? email, int epoch) async {
    _check(epoch);
    try {
      await _persist(() async {
        _check(epoch);
        // A group read can finish after an AT rotation. Keep the latest pair.
        final access = _token ?? token;
        final until = _expiry ?? expiry;
        await _store.write(sessionKey, jsonEncode({
        'access_token': access,
        'expires_at': until.toIso8601String(),
        if (_password != null) 'remembered_password': _password,
        if (_password != null && _refreshToken != null) 'refresh_token': _refreshToken,
        'model_key': key.value,
        'key_id': key.id,
        'group_id': key.groupId,
        'group_name': ?key.groupName,
        'group_platform': ?key.platform?.name,
        if (hasGroupSnapshot || accountCache.value != null || usageCache.value != null)
          'overview': _snapshot(),
        'email': ?email,
        }));
        _check(epoch);
        _modelKey = key.value;
        _key = key;
        _email = email;
        _token = access;
        _expiry = until;
      });
    } on RelayAuthException {
      rethrow;
    } catch (_) {
      throw const RelayAuthException('无法将登录状态保存到系统钥匙串。');
    }
  }
  final DateTime Function() _now;

  Future<DateTime?> restore() async {
    final epoch = ++_epoch;
    _clear();
    try {
      final raw = await _store.read(sessionKey);
      _check(epoch);
      if (raw == null) return null;
      try {
        final data = _decodeSession(raw);
        if (data case {'access_token': String token, 'expires_at': String iso}) {
          final expiry = DateTime.tryParse(iso)?.toUtc();
          final password = data['remembered_password'];
          final remembered = password is String && password.isNotEmpty &&
              data['email'] is String && data['model_key'] is String;
          if (token.isNotEmpty && expiry != null && (expiry.isAfter(_now()) || remembered)) {
            if (remembered) {
              _password = password;
              final rt = data['refresh_token'];
              if (rt is String && rt.isNotEmpty) _refreshToken = rt;
            }
            final email = data['email'] is String ? data['email'] as String : null;
            final kept = data['model_key'];
            if (kept is String && kept.isNotEmpty) {
              _modelKey = kept;
              _email = email;
              _token = token;
              _expiry = expiry;
              if (data case {'key_id': int id, 'group_id': int groupId} when id > 0 && groupId > 0) {
                _key = ManagedRelayKey(id, kept, groupId, data['group_name'] as String?,
                    RelayPlatform.parse(data['group_platform']));
              }
            } else {
              // Upgrade sessions saved before automatic key setup existed.
              await _keep(token, expiry, await ensureRelayKey(token, _keys), email, epoch);
            }
            _restoreSnapshot(data['overview']);
            return expiry;
          }
        }
      } on FormatException {
        // Clear an unreadable entry just as we would an expired one.
      }
      await logout();
      return null;
    } on RelayAuthException {
      rethrow;
    } catch (_) {
      throw const RelayAuthException('无法读取登录状态，请检查系统钥匙串。');
    }
  }

  Future<DateTime> login(String email, String password) => _login(email, password, false);
  Future<DateTime> loginRemembered(String email, String password) => _login(email, password, true);

  Future<DateTime> _login(String email, String password, bool remember) async {
    final (int status, String body) response;
    final epoch = ++_epoch;
    _clear();
    final started = _now().toUtc();
    try {
      response = await _request(email.trim(), password);
    } catch (_) {
      throw const RelayAuthException('无法连接中转服务，请检查网络后重试。');
    }
    _check(epoch);
    final (status, body) = response;
    if (status == 429) throw const RelayAuthException('尝试次数过多，请稍后再试。');
    if (status == 401 || status == 403) {
      throw const RelayAuthException('账号或密码不正确，或账号不允许登录。');
    }
    if (status != 200) throw const RelayAuthException('登录失败，请稍后重试。');
    try {
      final response = jsonDecode(body);
      if (response case {
        'code': 0,
        'data': {'access_token': String token, 'expires_in': int seconds},
      } when token.isNotEmpty && seconds > 0) {
        final expiry = started.add(Duration(seconds: seconds));
        if (expiry.isAfter(_now())) {
          final key = await ensureRelayKey(token, _keys);
          if (!expiry.isAfter(_now())) {
            throw const RelayAuthException('登录已过期，请重新登录。');
          }
          _check(epoch);
          if (remember) {
            _password = password;
            final rt = response['data']['refresh_token'];
            if (rt is String && rt.isNotEmpty) _refreshToken = rt;
            await _persist(() => _store.write(rememberedCredentialsKey, jsonEncode({
              'email': email.trim(),
              'password': password,
            })));
            _check(epoch);
          }
          await _keep(token, expiry, key, email.trim(), epoch);
          return expiry;
        }
      }
    } on FormatException {
      // Do not display a response body that may contain credentials.
    }
    throw const RelayAuthException('未获得有效登录凭据，请检查账号或验证要求。');
  }

  /// A refresh token is single-use on rotating deployments. Multiple windows
  /// share one exchange; network/5xx failures never trigger a password login.
  Future<DateTime> renew() {
    final epoch = _epoch;
    return _renewing ??= _renew(epoch).whenComplete(() {
      if (_epoch == epoch) _renewing = null;
    });
  }

  Future<DateTime> _renew(int epoch) async {
    try {
      final email = _email;
      final password = _password;
      if (email == null || password == null) throw const RelayRenewalDenied();
      final rt = _refreshToken;
      var usedPassword = false;
      var started = _now().toUtc();
      var result = rt == null ? (401, '') : await _refresh(rt);
      _check(epoch);
      if (result.$1 == 401 || result.$1 == 403) {
        // If RT is missing/rejected, authenticate once with explicit consent.
        usedPassword = true;
        started = _now().toUtc();
        result = await _request(email, password);
        _check(epoch);
        if (result.$1 == 401 || result.$1 == 403) throw const RelayRenewalDenied();
      }
      if (result.$1 != 200) throw const RelayAuthException('续期暂不可用，将稍后重试。');
      final json = jsonDecode(result.$2);
      if (json case {'code': 0, 'data': final Map<String, dynamic> data}) {
        if (data case {'access_token': String token, 'expires_in': int seconds}
            when token.isNotEmpty && seconds > 0) {
          final expiry = started.add(Duration(seconds: seconds));
          if (!expiry.isAfter(_now())) throw const RelayAuthException('续期凭据已过期。');
          final returned = data['refresh_token'];
          final next = returned is String && returned.isNotEmpty ? returned : (usedPassword ? null : rt);
          await _persist(() async {
            _check(epoch);
            final raw = await _store.read(sessionKey);
            _check(epoch);
            final entry = raw == null ? null : _decodeSession(raw);
            if (entry is! Map<String, dynamic> || entry['access_token'] != _token) {
              throw const RelayAuthException('本机登录状态已变化。');
            }
            entry['access_token'] = token;
            entry['expires_at'] = expiry.toIso8601String();
            if (next != null) {
              entry['refresh_token'] = next;
            } else {
              entry.remove('refresh_token');
            }
            await _store.write(sessionKey, jsonEncode(entry));
            _check(epoch);
            _refreshToken = next;
            _token = token;
            _expiry = expiry;
          });
          return expiry;
        }
        if (usedPassword && (data['requires_2fa'] == true || data['temp_token'] != null)) {
          throw const RelayRenewalDenied();
        }
      }
      throw const RelayAuthException('未获得有效续期凭据。');
    } on RelayRenewalDenied {
      _check(epoch);
      _password = null;
      _refreshToken = null;
      // Retry only local cleanup if the keychain is temporarily locked.
      try {
        await _persist(() async {
          _check(epoch);
          final raw = await _store.read(sessionKey);
          _check(epoch);
          if (raw == null) return;
          final entry = _decodeSession(raw);
          if (entry is! Map<String, dynamic> || entry['access_token'] != _token) return;
          entry.remove('remembered_password');
          entry.remove('refresh_token');
          await _store.write(sessionKey, jsonEncode(entry));
          await _store.delete(rememberedCredentialsKey);
        });
      } on RelayAuthException {
        rethrow;
      } catch (_) {
        throw const RelayAuthException('无法清除失效的登录凭据，请检查系统钥匙串。');
      }
      _check(epoch);
      rethrow;
    } on RelayAuthException {
      rethrow;
    } catch (_) {
      throw const RelayAuthException('暂时无法续期，请检查网络或系统钥匙串。');
    }
  }

  void _clear() {
    _password = null;
    _refreshToken = null;
    _renewing = null;
    accountCache.clear();
    usageCache.clear();
    _modelKey = null;
    _email = null;
    _token = null;
    _expiry = null;
    _key = null;
    _groupKeys.clear();
    _groups = const [];
    _groupsUpdatedAt = null;
    _groupsRequest = null;
    _switching = false;
  }

  Future<void> logout() async {
    final epoch = ++_epoch;
    try {
      await _persist(() => _store.delete(sessionKey));
      _check(epoch);
      _clear();
    } catch (_) {
      throw const RelayAuthException('无法清除登录状态，请检查系统钥匙串。');
    }
  }
}
