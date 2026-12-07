/// One metric source within a login session. Concurrent callers share the
/// same read; a failed refresh leaves the last successful value intact.
class OverviewCache<T extends Object> {
  T? value;
  DateTime? updatedAt;
  Future<T>? _pending;
  int _generation = 0;

  void seed(T data, DateTime savedAt) {
    value = data;
    updatedAt = savedAt;
  }

  void clear() {
    _generation++;
    value = null;
    updatedAt = null;
    _pending = null;
  }

  Future<T> refresh(Future<T> Function() fetch, void Function() saved, {bool force = false}) {
    final pending = _pending;
    if (pending != null) return pending;
    final now = DateTime.now();
    final age = updatedAt == null ? null : now.difference(updatedAt!);
    if (!force && value != null && age != null && !age.isNegative && age < const Duration(seconds: 30)) {
      return Future.value(value!);
    }
    final generation = _generation;
    return _pending = Future.sync(fetch).then((data) {
      if (generation == _generation) {
        seed(data, DateTime.now());
        saved();
      }
      return data;
    }).whenComplete(() {
      if (generation == _generation) _pending = null;
    });
  }
}
