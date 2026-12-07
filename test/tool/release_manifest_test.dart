import 'package:baocode/update/update_manifest.dart';
import 'package:baocode/update/version.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/release_manifest.dart' show releaseAssetUrl;

void main() {
  test('signed links use the marketing version tag and the fork asset', () {
    final url = releaseAssetUrl(
      AppVersion.parse('1.2.0+47'),
      'BaoCode-1.2.0-channel-arm64.zip',
      '0123456789abcdef' * 4,
    );
    expect(
      url.toString(),
      'https://github.com/k23223/baocode/releases/download/v1.2.0/'
      'BaoCode-1.2.0-channel-arm64.zip?sha256=0123456789abcdef',
    );
    expect(
      UpdateUrlPolicy.forManifest(Uri.parse(defaultManifestUrl)).allows(url),
      isTrue,
    );
  });
}
