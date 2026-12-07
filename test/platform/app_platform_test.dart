import 'package:baocode/platform/app_platform.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final target in [TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets(
      'Relay edition follows the explicit build flag on $target',
      (tester) async {
        expect(AppPlatform.isRelayClient, AppPlatform.relayBuild);
      },
      variant: TargetPlatformVariant.only(target),
    );
  }
}
