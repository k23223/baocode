import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/model_provider.dart';
import '../models/model_providers.dart';
import '../models/upstream.dart';
import 'relay_auth.dart';
import 'relay_keys.dart';
import 'relay_session.dart';

// Keep model families together. Compare numeric components rather than decimals
// (5.10 > 5.9), with dated snapshots breaking ties only within one version.
final _family = RegExp(r'^[a-z]+');
final _snapshot = RegExp(r'[-_](20\d\d)-?(\d\d)-?(\d\d)(?=$|[-_])');
final _version = RegExp(r'(\d+)(?:[.-](\d+))?(?:[.-](\d+))?');

({String family, int major, int minor, int patch, int date}) _modelVersion(
  String id,
) {
  final name = id.split('/').last.toLowerCase();
  final snapshot = _snapshot.firstMatch(name);
  final version = _version.firstMatch(
    snapshot == null ? name : name.substring(0, snapshot.start),
  );
  int part(int index) => int.tryParse(version?.group(index) ?? '') ?? -1;
  return (
    family: _family.stringMatch(name) ?? name,
    major: part(1),
    minor: part(2),
    patch: part(3),
    date: snapshot == null
        ? 0
        : int.parse('${snapshot[1]}${snapshot[2]}${snapshot[3]}'),
  );
}

int _compareCreated(ModelListEntry left, ModelListEntry right) {
  // Undated entries follow dated ones; use one consistent tie-breaker for both.
  final byTime = (right.created ?? 0).compareTo(left.created ?? 0);
  return byTime != 0 ? byTime : _compareVersions(left, right);
}

int _compareVersions(ModelListEntry left, ModelListEntry right) {
  final a = _modelVersion(left.id);
  final b = _modelVersion(right.id);
  if (a.family != b.family) return a.family.compareTo(b.family);
  if (a.major != b.major) return b.major.compareTo(a.major);
  if (a.minor != b.minor) return b.minor.compareTo(a.minor);
  if (a.patch != b.patch) return b.patch.compareTo(a.patch);
  return b.date.compareTo(a.date);
}

/// Managed connections are session-only. The normal settings and model tools
/// see the same sources, but settings export never enumerates their keys.
class RelayProviders extends ModelProviders {
  RelayProviders({
    required super.read,
    required super.write,
    super.changes,
    super.secrets,
    required this.signedIn,
    required this.sessionKey,
    required this.listModels,
  }) : _read = read,
       _write = write {
    signedIn.addListener(_sessionChanged);
    _sessionChanged();
  }

  final Object? Function(String) _read;
  final Future<void> Function(String, Object?) _write;
  final ValueListenable<bool> signedIn;
  final String? Function() sessionKey;
  final Future<List<RemoteModel>> Function(ModelProvider, String?) listModels;
  RelayAuth? get _auth => switch (signedIn) {
    RelaySession session => session.auth,
    _ => null,
  };
  static const _origin = 'https://mxouai.com';
  // The server's numeric key id scopes choices without storing credentials.
  String get _settings => 'models.relayGroups.${_auth?.modelKeyId ?? 0}';
  final _groups = <String, ModelProvider>{};
  final _keys = <String, String>{};
  // Remember issued ids, not secrets, to reject late saves after logout.
  final _groupIds = <String, int>{};
  int _generation = 0;
  String? _primary;
  bool loading = false;
  bool listFailed = false;

  // Never give a manually supplied provider of the same id a managed key.
  bool isManaged(String id) =>
      signedIn.value && _groups.containsKey(id) && super.provider(id) == null;
  ModelProvider? get relay =>
      isManaged(_primary ?? '') ? _groups[_primary] : null;
  List<ModelProvider> get groups => [
    for (final p in _groups.values)
      if (isManaged(p.id)) p,
  ];

  @override
  List<ModelProvider> get modelSources => [
    for (final group in groups)
      if (_keys.containsKey(group.id)) group,
    ...providers,
  ];

  @override
  (ModelProvider, ProviderModel)? resolve(String? ref) {
    final id = parseModelRef(ref)?.provider;
    if (id != null && isManaged(id) && !_keys.containsKey(id)) return null;
    return super.resolve(ref);
  }

  @override
  ModelProvider? provider(String? id) =>
      super.provider(id) ?? (signedIn.value ? _groups[id] : null);

  void _sessionChanged() {
    ++_generation;
    _groups.clear();
    _keys.clear();
    _primary = null;
    listFailed = loading = false;
    if (!signedIn.value || sessionKey() == null) {
      notifyListeners();
      return;
    }
    unawaited(refresh());
  }

  Future<void> groupChanged() async {
    loading = false;
    _groups.clear();
    _keys.clear();
    await refresh();
  }

  // Only restore choices that cannot redirect the session credential. In
  // particular, settings can also be edited on disk or imported.
  ModelProvider _connection(
    String id,
    String name,
    ProviderProtocol protocol,
    ModelProvider? saved,
  ) {
    return ModelProvider(
      id: id,
      name: saved?.name ?? name,
      baseUrl: protocol == ProviderProtocol.anthropic ? _origin : '$_origin/v1',
      protocol: protocol,
      enabled: saved?.enabled ?? true,
      models: [
        for (final m in saved?.models ?? const <ProviderModel>[])
          m.copyWith(endpointUrl: () => null),
      ],
      modelsOrdered: saved?.modelsOrdered ?? false,
      compareModels: protocol == ProviderProtocol.openaiResponses
          ? _compareCreated
          : _compareVersions,
      roles: saved?.roles ?? const ProviderRoles(),
      icon: saved?.icon,
      promptCacheKey: saved?.promptCacheKey ?? true,
      disableNonessentialTraffic: saved?.disableNonessentialTraffic ?? false,
      preserveThinking: saved?.preserveThinking ?? false,
      headers: saved?.headers ?? const {},
      env: {
        for (final e
            in saved?.env.entries ?? const <MapEntry<String, String>>[])
          if (e.key.toUpperCase() != 'ANTHROPIC_BASE_URL') e.key: e.value,
      },
    );
  }

  Map<String, Object?> get _choices => switch (_read(_settings)) {
    final Map raw => {
      for (final e in raw.entries)
        if (e.key is String) e.key as String: e.value,
    },
    _ => {},
  };

  Future<void> refresh() async {
    if (sessionKey() == null || loading || !signedIn.value) return;
    final generation = ++_generation;
    final auth = _auth;
    bool current() => generation == _generation && signedIn.value;
    loading = true;
    listFailed = false;
    notifyListeners();
    try {
      List<RelayGroup> available = const [];
      if (auth != null) {
        try {
          available = await auth.availableGroups();
        } catch (_) {
          if (!current()) return;
          listFailed = true;
          // A group-list outage must not break the existing login connection.
          if (_groups.isNotEmpty) return;
        }
      }
      if (!current()) return;
      // Resolving a deleted key during restore may have updated the session.
      final initialKey = sessionKey();
      if (initialKey == null) return;
      final mainGroup = auth?.groupId ?? relayKeyGroup;
      final byId = {for (final g in available) g.id: g};
      byId.putIfAbsent(
        mainGroup,
        () => RelayGroup(
          mainGroup,
          auth?.groupName ?? '1元中转',
          auth?.groupPlatform ?? RelayPlatform.openai,
        ),
      );
      final choices = _choices;
      final order = choices.keys.map(int.tryParse).whereType<int>();
      final ids = {...order.where(byId.containsKey), mainGroup, ...byId.keys};
      final previous = {..._groups};
      _groups.clear();
      _keys.clear();
      for (final group in ids) {
        // Keep existing references tied to the same group even if someone
        // reassigns the login key on the website.
        final id = newId(
          group == relayKeyGroup ? 'mxouai-relay' : 'mxouai-relay-g$group',
        );
        if (group == mainGroup) _primary = id;
        final saved = previous[id] ?? ModelProvider.fromJson(choices['$group']);
        _groupIds[id] = group;
        final info = byId[group]!;
        final protocol = switch (info.platform) {
          RelayPlatform.anthropic => ProviderProtocol.anthropic,
          RelayPlatform.openai => ProviderProtocol.openaiResponses,
        };
        _groups[id] = _connection(id, info.name, protocol, saved);
        if (group == mainGroup) _keys[id] = initialKey;
        reportError(id, null);
      }
      notifyListeners();
      Future<void> loadGroup(String id) async {
        bool active() =>
            current() && sessionKey() == initialKey && isManaged(id);
        if (!active()) return;
        try {
          final group = _groupIds[id]!;
          final key = group == mainGroup
              ? initialKey
              : (await auth!.keyForGroup(group)).value;
          if (!active()) return;
          _keys[id] = key;
          final listed = await listModels(
            _groups[id]!,
            key,
          ).timeout(const Duration(seconds: 25));
          if (!active()) return;
          // Merge into the latest edits, not the snapshot at request time.
          final p = _groups[id]!;
          final known = {for (final model in p.models) model.id};
          final models = mergeModelList(
            p.models,
            listed,
            enable: {
              for (final model in listed)
                if (!known.contains(model.id)) model.id,
            },
          );
          _groups[id] = p.copyWith(
            models: models.where((m) => !m.missing || m.custom).toList(),
          );
          notifyListeners();
        } catch (_) {
          if (!active()) return;
          listFailed = true;
          reportError(id, '未能获取分组模型，请刷新重试。');
        }
      }

      await Future.wait(_groups.keys.toList().map(loadGroup));
    } finally {
      if (current()) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> _persistGroups() async {
    final choices = _choices;
    final updated = <String, Object?>{};
    for (final p in groups) {
      final id = '${_groupIds[p.id]}';
      updated[id] = p.toJson();
    }
    final setting = _settings;
    notifyListeners();
    await _write(setting, {
      ...updated,
      for (final e in choices.entries)
        if (!updated.containsKey(e.key)) e.key: e.value,
    });
  }

  @override
  Future<void> save(ModelProvider provider) async {
    final id = provider.id;
    if (!isManaged(id)) {
      // A late detail-page callback must not add a signed-out group to settings.
      if (_groupIds.containsKey(id) && super.provider(id) == null) return;
      return super.save(provider);
    }
    final current = _groups[id]!;
    if (provider.baseUrl != current.baseUrl ||
        provider.protocol != current.protocol) {
      return;
    }
    _groups[id] = _connection(id, provider.name, current.protocol, provider);
    await _persistGroups();
  }

  @override
  Future<void> reorder(List<String> ids) async {
    if (!ids.any(isManaged)) return super.reorder(ids);
    final ordered = {
      for (final id in {...ids, ..._groups.keys}) id: ?_groups[id],
    };
    _groups
      ..clear()
      ..addAll(ordered);
    await _persistGroups();
  }

  @override
  Future<void> forgetRoles(String id, [Set<String>? models]) async {
    var changed = false;
    for (final p in groups) {
      if (p.id == id) continue;
      final roles = p.roles.without(id, models);
      if (roles == p.roles) continue;
      _groups[p.id] = p.copyWith(roles: roles);
      changed = true;
    }
    if (changed) await _persistGroups();
    await super.forgetRoles(id, models);
  }

  @override
  bool showProviderPickerHeading(String id) =>
      !isManaged(id) || groups.length > 1;
  @override
  String modelDisplayLabel(
    String? providerId,
    String? upstream,
    String model,
  ) => providerId != null && !showProviderPickerHeading(providerId)
      ? model
      : super.modelDisplayLabel(providerId, upstream, model);

  @override
  Future<String?> key(String id) =>
      isManaged(id) ? Future.value(_keys[id]) : super.key(id);
  @override
  Future<String?> duplicate(String id, String name) =>
      isManaged(id) ? Future.value(null) : super.duplicate(id, name);

  @override
  void dispose() {
    signedIn.removeListener(_sessionChanged);
    ++_generation;
    _keys.clear();
    super.dispose();
  }
}
