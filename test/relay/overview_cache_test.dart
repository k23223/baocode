import 'dart:async';

import 'package:baocode/relay/overview_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stale data stays available while a single shared request refreshes', () async {
    final cache = OverviewCache<int>()..seed(7, DateTime.utc(2020));
    final reply = Completer<int>();
    var calls = 0;
    Future<int> read() { calls++; return reply.future; }
    final first = cache.refresh(read, () {});
    expect(cache.refresh(read, () {}), same(first));
    expect(cache.value, 7);
    reply.complete(9);
    expect(await first, 9);
    expect(await cache.refresh(read, () {}), 9);
    expect(calls, 1);
    await expectLater(cache.refresh(() async => throw StateError('offline'), () {}, force: true), throwsStateError);
    expect(cache.value, 9);
  });

  test('a cleared session ignores a late refresh', () async {
    final cache = OverviewCache<int>();
    final reply = Completer<int>();
    final first = cache.refresh(() => reply.future, () => fail('saved after logout'));
    cache.clear();
    reply.complete(1);
    await first;
    expect(cache.value, isNull);
  });
}
