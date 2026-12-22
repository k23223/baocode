import 'dart:convert';

import 'relay_auth.dart' show RelayAuthException;

typedef RelayKeyTransport = Future<(int, String)> Function(
  String method,
  Uri url,
  String accessToken,
  Map<String, Object?>? body,
);

const relayKeyName = '1元中转客户端';
const relayKeyGroup = 34;

enum RelayPlatform {
  openai,
  anthropic;

  static RelayPlatform? parse(Object? value) =>
      values.where((platform) => platform.name == value).firstOrNull;
}

class RelayGroup {
  const RelayGroup(this.id, this.name, [this.platform = RelayPlatform.openai]);
  final RelayPlatform platform;
  final int id;
  final String name;
}

class ManagedRelayKey {
  const ManagedRelayKey(this.id, this.value, this.groupId, this.groupName, [this.platform]);
  final RelayPlatform? platform;
  final int id, groupId;
  final String value;
  final String? groupName;
}

class RelayKeyNotFound extends RelayAuthException {
  const RelayKeyNotFound() : super('未找到当前客户端密钥。');
}

const _invalid = RelayAuthException('中转返回了异常的密钥信息，请稍后重试。');

Future<Object?> _call(String accessToken, RelayKeyTransport transport,
    String method, String path, {Map<String, String>? query, Map<String, Object?>? body}) async {
    final (int, String) response;
    try {
      response = await transport(method, Uri.https('mxouai.com', path, query), accessToken, body);
    } catch (_) {
      throw const RelayAuthException('无法连接中转密钥服务，请检查网络后重试。');
    }
    final (status, raw) = response;
    if (status == 401) throw const RelayAuthException('登录已失效，请重新登录。');
    if (status == 404 && method == 'GET' && path.startsWith('/api/v1/keys/')) {
      throw const RelayKeyNotFound();
    }
    if (status < 200 || status >= 300) {
      throw const RelayAuthException('中转密钥请求失败，请检查账号权限后重试。');
    }
    try {
      if (jsonDecode(raw) case {'code': 0, 'data': final data}) return data;
    } on FormatException {
      throw _invalid;
    }
    throw _invalid;
}

ManagedRelayKey? _usable(Map item, {String name = relayKeyName}) {
  if (item case {'id': final int id, 'name': final String actualName, 'group_id': final int groupId, 'status': 'active', 'key': final String key}
      when actualName == name && id > 0 && groupId > 0 && key.trim().isNotEmpty && !key.contains('*')) {
    final expiry = item['expires_at'];
    if (expiry != null && !(expiry is String && (DateTime.tryParse(expiry)?.isAfter(DateTime.now()) ?? false))) return null;
    final group = item['group'];
    final rawPlatform = group is Map ? group['platform'] : null;
    final platform = RelayPlatform.parse(rawPlatform);
    if (rawPlatform != null && platform == null) return null;
    if (group is Map && group['id'] != null && group['id'] != groupId) return null;
    final name = group is Map ? group['name'] : null;
    return ManagedRelayKey(id, key, groupId, name is String ? name : null, platform);
  }
  return null;
}

Future<List<RelayGroup>> fetchRelayGroups(String token, RelayKeyTransport transport) async {
  final data = await _call(token, transport, 'GET', '/api/v1/groups/available', query: {'timezone': 'Asia/Shanghai'});
  final items = data is Map ? data['items'] : data;
  if (items is! List) throw _invalid;
  final groups = <int, RelayGroup>{};
  for (final item in items) {
    if (item case {'id': final int id, 'name': final String name, 'platform': final String raw, 'status': 'active'} when id > 0 && name.trim().isNotEmpty) {
      final platform = RelayPlatform.parse(raw);
      if (platform != null) groups[id] = RelayGroup(id, name, platform);
    }
  }
  return List.unmodifiable(groups.values);
}

Future<ManagedRelayKey> readRelayKey(String token, RelayKeyTransport transport, ManagedRelayKey key) async {
  final data = await _call(token, transport, 'GET', '/api/v1/keys/${key.id}');
  final got = data is Map ? _usable(data) : null;
  if (got == null || got.id != key.id || got.value != key.value) throw _invalid;
  return got;
}

Future<ManagedRelayKey> changeRelayGroup(String token, RelayKeyTransport transport, ManagedRelayKey key, int groupId) async {
  final path = '/api/v1/keys/${key.id}';
  final data = await _call(token, transport, 'PUT', path, body: {'group_id': groupId});
  ManagedRelayKey? checked(Object? data) {
    final got = data is Map ? _usable(data) : null;
    return got != null && got.id == key.id && got.groupId == groupId && got.value == key.value ? got : null;
  }
  return checked(data) ?? checked(await _call(token, transport, 'GET', path)) ??
      (throw const RelayAuthException('未能确认密钥分组已更改，请刷新后查看。'));
}

/// During migration resolve only the already saved secret. Never provision a
/// replacement for an existing session, or edit a different same-named key.
Future<ManagedRelayKey> ensureRelayKey(
  String accessToken,
  RelayKeyTransport transport, {
  String? existingValue,
  int? groupId,
  void Function()? checkSession,
}) async {
  // Keep the original login key independent of per-group keys. A fuzzy
  // search result, a masked key or a reassigned key must not be reused.
  final name = groupId == null ? relayKeyName : '$relayKeyName-$groupId';
  final target = groupId ?? relayKeyGroup;

  bool sameName = false;
  const size = 20;
  for (int page = 1; ; page++) {
    final data = await _call(accessToken, transport, 'GET', '/api/v1/keys', query: {
      'page': '$page', 'page_size': '$size', 'search': name,
      'sort_by': 'created_at', 'sort_order': 'desc', 'timezone': 'Asia/Shanghai',
    });
    if (data is! Map) throw _invalid;
    final items = data['items'];
    final pages = data['pages'];
    final total = data['total'];
    if (items is! List || pages is! int || total is! int || total < 0 || data['page'] != page || data['page_size'] != size ||
        (pages != (total + size - 1) ~/ size && !(total == 0 && pages == 1)) ||
        items.length != (total - (page - 1) * size).clamp(0, size)) {
      throw _invalid;
    }
    for (final item in items) {
      if (item is! Map || item['name'] is! String) throw _invalid;
      if (item['name'] != name) continue;
      sameName = true;
      final key = _usable(item, name: name);
      if (key != null &&
          (groupId == null || key.groupId == groupId) &&
          (existingValue == null || existingValue == key.value)) {
        return key;
      }
    }
    if (page >= pages) break;
  }
  if (sameName) throw const RelayAuthException('同名密钥不可用，请在中转站检查分组、状态和有效期。');
  if (existingValue != null) throw const RelayKeyNotFound();
  checkSession?.call();
  final made = await _call(accessToken, transport, 'POST', '/api/v1/keys', body: {'name': name, 'group_id': target});
  if (made is! Map || made['name'] != name || made['group_id'] != target) throw _invalid;
  return _usable(made, name: name) ?? (throw _invalid);
}
