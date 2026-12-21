import 'dart:convert';
import 'dart:io';

import 'package:baocode/l10n/l10n.dart';
import 'package:baocode/platform/app_platform.dart';
import 'package:baocode/settings/pages/about_page.dart';
import 'package:baocode/settings/pages/updates_page.dart';
import 'package:baocode/settings/user_settings.dart';
import 'package:baocode/update/update_controller.dart';
import 'package:baocode/update/update_manifest.dart';
import 'package:baocode/update/version.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('product names in localized UI strings are edition parameters', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final path = 'lib/l10n/app_${locale.languageCode}.arb';
      final arb = jsonDecode(File(path).readAsStringSync()) as Map;
      for (final entry in arb.entries) {
        if (entry.key.toString().startsWith('@')) continue;
        expect(
          entry.value,
          isNot(matches(RegExp('BaoCode|BảoCode'))),
          reason: '$path: ${entry.key}',
        );
      }
    }
  });

  // Run with flutter test --dart-define=RELAY_CLIENT=true. The ordinary
  // edition's About and GitHub links have their own tests.
  if (!AppPlatform.relayBuild) return;
  final desktop = TargetPlatformVariant(<TargetPlatform>{
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  });
  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(960, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(body: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('About keeps attribution and routes feedback to QQ', (
    tester,
  ) async {
    await show(tester, const AboutSettingsPage());
    expect(find.text('1元中转'), findsOneWidget);
    expect(find.text('基于 BaoCode 开源项目二次开发'), findsOneWidget);
    expect(find.text('尊重并感谢 BaoCode 原作者及社区的劳动成果。'), findsOneWidget);
    for (final text in ['本客户端基于', 'GPL', 'GitHub']) {
      expect(find.textContaining(text), findsNothing);
    }
    expect(find.text('www.mxouai.com'), findsOneWidget);
    expect(find.text('QQ：23223856'), findsOneWidget);
    expect(AboutSettingsPage.issues.host, 'wpa.qq.com');
    expect(AboutSettingsPage.issues.queryParameters['uin'], '23223856');
    expect(
      relayChangelogUrl('zh').toString(),
      'https://dl.mxouai.com/zh/changelog',
    );
    expect(
      relayChangelogUrl('en').toString(),
      'https://dl.mxouai.com/changelog',
    );
    expect(
      UpdateController.changelogUrl(
        AppVersion.parse('2.0.15+48'),
        locale: 'zh',
      ).toString(),
      'https://dl.mxouai.com/zh/changelog#v2.0.15',
    );
  }, variant: desktop);

  testWidgets('updates, menu and tray use the Relay name in all languages', (
    tester,
  ) async {
    late UserSettings settings;
    await tester.runAsync(() async {
      final data = await Directory.systemTemp.createTemp('relay-branding');
      settings = UserSettings('${data.path}/settings.json');
      addTearDown(() async {
        settings.dispose();
        await data.delete(recursive: true);
      });
      await settings.load();
    });
    await show(tester, UpdatesSettingsPage(settings: settings));
    expect(find.textContaining('1元中转 会在 dl.mxouai.com'), findsOneWidget);
    expect(find.textContaining('BaoCode'), findsNothing);
    expect(find.textContaining('GitHub Releases'), findsNothing);
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      expect(l.browserWelcomeTry(downloadSiteName), contains('dl.mxouai.com'));
      for (final label in [
        l.menuAboutBaoCode(appDisplayName),
        l.trayShow(appDisplayName),
        l.trayQuit(appDisplayName),
        l.updateUpToDate(appDisplayName),
        l.updateReady(appDisplayName, '1.2.3'),
        l.updateDownloadingProgress(appDisplayName, '1.2.3', 42),
        l.updateManual(appDisplayName, updateSiteName, 'read-only'),
        l.updateUnfinished(appDisplayName, updateSiteName, '1.2.3', '1.2.2'),
      ]) {
        expect(label, contains('1元中转'));
        expect(label, isNot(matches(RegExp('GitHub Releases|baocode.dev'))));
      }
      expect(
        l.updateFailed(appDisplayName, '/tmp/BaoCode'),
        contains('/tmp/BaoCode'),
      );
    }
  }, variant: desktop);
}
