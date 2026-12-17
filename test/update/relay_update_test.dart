import 'dart:convert';

import 'package:baocode/update/update_manifest.dart';
import 'package:baocode/update/update_signature.dart';
import 'package:baocode/update/version.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final seed = UpdateSignature.generateSeed();
  final key = UpdateSignature.publicKeyOf(seed);
  String signed({
    String version = '2.0.15+48',
    String origin = relayOrigin,
    String platform = 'windows-arm64',
  }) {
    final hash = 'a' * 64;
    final body = jsonEncode({
      'version': version,
      'platforms': {
        platform: {
          'url': '$origin/relay/$version/$platform.exe',
          'size': 12,
          'sha256': hash,
          'signature': UpdateSignature.sign(
            payload: UpdateSignature.payload(
              version: version,
              platform: 'windows-arm64',
              size: 12,
              sha256: hash,
            ),
            seed: seed,
          ),
        },
      },
    });
    return jsonEncode({
      'version': version,
      'signed': body,
      'signature': UpdateSignature.sign(
        payload: utf8.encode('mxouai-relay-v1\n$body'),
        seed: seed,
      ),
    });
  }

  test(
    'Relay accepts signed stable builds for the signed architecture only',
    () {
      final result = UpdateManifest.parseRelay(signed(), publicKey: key);
      expect(result.version > AppVersion.parse('2.0.15+47'), isTrue);
      expect(result.assetFor('windows-arm64'), isNotNull);
      expect(result.assetFor('windows-x64'), isNull);
    },
  );

  test(
    'Relay rejects an untrusted key, tampering, prereleases and mixed assets',
    () {
      final invalid = throwsA(isA<UpdateManifestException>());
      expect(() => UpdateManifest.parseRelay(signed()), invalid);
      for (final text in [
        signed().replaceAll('2.0.15', '2.0.16'),
        signed(version: '2.0.15-rc.1+48'),
        signed(version: '2.0.15'),
        signed(origin: 'https://example.org'),
        signed(platform: 'windows-x64'),
      ]) {
        expect(() => UpdateManifest.parseRelay(text, publicKey: key), invalid);
      }
    },
  );
}
