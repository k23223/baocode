// Takes a remote server build already published in GitHub Releases (by
// .github/workflows/remote.yml's server-* tags, or with a release) instead
// of building one: its VERSION and servers.json, all the installers carry.
// An app packaged with them downloads the builds CI made, not ones only
// this machine has. Run from anywhere in the repository:
//
//   dart run tool/fetch_remote_server.dart                the newest
//   dart run tool/fetch_remote_server.dart <VERSION>      that one
//   dart run tool/fetch_remote_server.dart ... --out <dir>
//                                     into <dir> (build/remote-release/)
//
// tool/build_windows.dart and tool/build_macos.dart run it with
// --remote-release [VERSION].
import 'dart:convert';
import 'dart:io';

const _repository = 'k23223/baocode';

Future<void> main(List<String> arguments) async {
  final root = File.fromUri(Platform.script).parent.parent.absolute;
  final at = arguments.indexOf('--out');
  final out = Directory(
    at >= 0 && at + 1 < arguments.length
        ? arguments[at + 1]
        : '${root.path}/build/remote-release',
  );
  final named = [
    for (final (i, argument) in arguments.indexed)
      if (!argument.startsWith('--') && (i == 0 || arguments[i - 1] != '--out'))
        argument,
  ];
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    final selector = named.firstOrNull ?? 'latest';
    _step('Finding remote server $selector in GitHub Releases');
    final servers = await _findManifest(client, selector);
    final version = servers['version'];
    if (version is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]*$').hasMatch(version)) {
      _fail('Invalid remote server version: $version');
    }
    final files = servers['files'] as Map<String, Object?>;
    for (final MapEntry(key: platform, :value) in files.entries) {
      final file = value as Map<String, Object?>;
      final url = Uri.parse('${file['url']}');
      final request = await client.headUrl(url);
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength != file['size']) {
        _fail(
          '$url is not served as servers.json says '
          '(HTTP ${response.statusCode}, ${response.contentLength} bytes, '
          'not ${file['size']}).',
        );
      }
      stdout.writeln('  $platform: $url');
    }

    // Nothing else there: a build left in it would be taken as this one.
    if (out.existsSync()) out.deleteSync(recursive: true);
    out.createSync(recursive: true);
    File('${out.path}/VERSION').writeAsStringSync('$version\n');
    File('${out.path}/servers.json').writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(servers)}\n',
    );
    _step('Done: ${out.path} ($version)');
  } finally {
    client.close(force: true);
  }
}

Future<Map<String, Object?>> _findManifest(
  HttpClient client,
  String selector,
) async {
  // Desktop releases and standalone server prereleases both carry servers.json.
  // Keep accepting a content-addressed VERSION as well as a release tag.
  for (var page = 1; ; page++) {
    final url = Uri.https('api.github.com', '/repos/$_repository/releases', {
      'per_page': '100',
      'page': '$page',
    });
    final releases = await _getJson(client, url) as List;
    for (final release in releases.cast<Map<String, Object?>>()) {
      final tag = release['tag_name'] as String;
      if (release['draft'] == true ||
          (selector == 'latest' &&
              release['prerelease'] == true &&
              !tag.startsWith('server-'))) {
        continue;
      }
      final assets = (release['assets'] as List).cast<Map<String, Object?>>();
      final asset = assets
          .where((a) => a['name'] == 'servers.json' ||
              (tag.startsWith('relay-v') && a['name'] == 'MxouaiRelay-${tag.substring(7)}-servers.json'))
          .firstOrNull;
      if (asset == null) continue;
      final manifest = await _getJson(
        client,
        Uri.parse(asset['browser_download_url'] as String),
      ) as Map<String, Object?>;
      if (selector == 'latest' ||
          selector == tag ||
          selector == manifest['version']) {
        return manifest;
      }
    }
    if (releases.length < 100) break;
  }
  _fail('No published remote server matches $selector in $_repository.');
}

Future<Object?> _getJson(HttpClient client, Uri url) async {
  final request = await client.getUrl(url);
  final response = await request.close();
  final text = await response.transform(utf8.decoder).join();
  if (response.statusCode != HttpStatus.ok) {
    _fail(
      '$url: HTTP ${response.statusCode}'
      '${response.statusCode == HttpStatus.notFound ? ' (not published)' : ''}.',
    );
  }
  try {
    return jsonDecode(text);
  } on Object {
    _fail('$url is not what was published (not a JSON object).');
  }
}

void _step(String message) => stdout.writeln('\n==> $message');

Never _fail(String message) {
  stderr.writeln('\n$message');
  exit(1);
}
