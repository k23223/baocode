import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/model_provider.dart';
import '../models/model_providers.dart';
import '../models/upstream.dart';

/// The relay is a session upstream, not an editable settings.json entry. Its
/// key can neither follow an edited endpoint nor be exported with settings.
class RelayProviders extends ModelProviders {
  RelayProviders({
    required super.read,
    required super.write,
    super.changes,
    super.secrets,
    required this.signedIn,
    required this.sessionKey,
    required this.listModels,
  }) {
    signedIn.addListener(_sessionChanged);
    _sessionChanged();
  }

  final ValueListenable<bool> signedIn;
  final String? Function() sessionKey;
  final Future<List<RemoteModel>> Function(ModelProvider, String?) listModels;
  ModelProvider? _relay;
  int _generation = 0;
  bool loading = false;
  bool listFailed = false;

  // If settings are changed externally and acquire the same id mid-session,
  // never give that entry the managed credential.
  ModelProvider? get relay {
    final p = _relay;
    return signedIn.value && p != null && super.provider(p.id) == null ? p : null;
  }

  void _sessionChanged() {
    ++_generation;
    _relay = null;
    listFailed = false;
    loading = false;
    if (!signedIn.value || sessionKey() == null) {
      notifyListeners();
      return;
    }
    _relay = ModelProvider(
      id: newId('mxouai-relay'),
      name: '1元中转',
      protocol: ProviderProtocol.openaiResponses,
      baseUrl: 'https://mxouai.com/v1',
    );
    unawaited(refresh());
  }

  /// The server has reassigned this key to another OpenAI group. An older
  /// model list (including an outstanding refresh) no longer applies.
  Future<void> groupChanged() async {
    final p = relay;
    if (p == null) return;
    ++_generation;
    _relay = p.copyWith(models: const []);
    loading = false;
    listFailed = false;
    reportError(p.id, null);
    await refresh();
  }

  Future<void> refresh() async {
    final p = relay;
    final key = sessionKey();
    if (p == null || key == null || loading) return;
    final generation = _generation;
    loading = true;
    listFailed = false;
    notifyListeners();
    try {
      final listed = await listModels(p, key).timeout(const Duration(seconds: 25));
      if (generation != _generation || relay == null) return;
      _relay = p.copyWith(models: mergeModelList(const [], listed, enable: {
        for (final m in listed) m.id,
      }));
    } catch (_) {
      if (generation == _generation) listFailed = true;
    } finally {
      if (generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  List<ModelProvider> get enabled => [
    if (relay case final p? when p.enabledModels.isNotEmpty) p,
    ...super.enabled,
  ];

  @override
  ModelProvider? provider(String? id) {
    final p = relay;
    return p != null && p.id == id ? p : super.provider(id);
  }

  @override
  String? get defaultModel {
    final preferred = super.defaultModel;
    if (preferred != null) return preferred;
    final p = relay;
    final model = p?.enabledModels.firstOrNull;
    return p == null || model == null ? null : modelRef(p.id, model.id);
  }

  @override
  bool get showBuiltinPickerGroup => false;

  @override
  bool showProviderPickerHeading(String id) => id != relay?.id;

  @override
  String modelDisplayLabel(String? providerId, String? upstream, String model) =>
      providerId != null && relay?.id == providerId
          ? model
          : super.modelDisplayLabel(providerId, upstream, model);

  @override
  Future<String?> key(String id) => relay?.id == id
      ? Future.value(sessionKey())
      : super.key(id);

  @override
  Future<String?> duplicate(String id, String name) => relay?.id == id
      ? Future.value(null)
      : super.duplicate(id, name);

  @override
  void dispose() {
    signedIn.removeListener(_sessionChanged);
    ++_generation;
    super.dispose();
  }
}
