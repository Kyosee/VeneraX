import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app_update.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/guide_document.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/pages/guide_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/opencc.dart';
import 'package:venera/utils/translations.dart';
import 'package:yaml/yaml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String version;
  late Set<String> assets;
  setUpAll(() async {
    await AppTranslation.init();
    await OpenCC.init();
    final spec = loadYaml(File('pubspec.yaml').readAsStringSync());
    version = (spec['version'] as String).split('+').first;
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    assets = manifest.listAssets().toSet();
    await rootBundle.loadString('CHANGELOG.md');
    for (final tag in {'v$version', 'v3.0.4', 'v3.0.3', 'v3.0.4-beta.2'}) {
      for (final language in ['en', 'zh-CN']) {
        final path = 'release-notes/$tag.$language.md';
        if (assets.contains(path)) await rootBundle.loadString(path);
      }
    }
  });

  test(
    'both candidate notes are bundled and contain readable changes',
    () async {
      final tags = [
        'v$version',
        if (version.contains('-')) ...['mobile-$version', 'harmonyos-$version'],
      ];
      final tag = tags.firstWhere(
        (t) => assets.contains('release-notes/$t.en.md'),
      );
      for (final language in ['en', 'zh-CN']) {
        final path = 'release-notes/$tag.$language.md';
        expect(assets, contains(path));
        final blocks = parseAppChangelog(await rootBundle.loadString(path));
        expect(
          blocks.where((b) => b.type == GuideBlockType.bullet),
          isNotEmpty,
        );
        expect(blocks.any((b) => b.text.contains('/compare/')), isFalse);
      }
    },
  );

  Future<void> open(
    WidgetTester tester,
    String installed, {
    String locale = 'en-US',
    double width = 360,
  }) async {
    final original = appdata.settings['language'];
    appdata.settings['language'] = locale;
    addTearDown(() => appdata.settings['language'] = original);
    tester.view.physicalSize = Size(width, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(home: ChangelogPage(version: installed)),
      );
      await tester.pump();
    });
    await tester.pumpAndSettle();
  }

  final picker = find.byType(DropdownButton<int>);
  List<String> labels(WidgetTester tester) => tester
      .widget<DropdownButton<int>>(picker)
      .items!
      .map((item) => (item.child as Text).data!)
      .toList();

  for (final locale in ['en-US', 'zh-CN', 'zh-TW']) {
    testWidgets('reads current and previous notes offline in $locale', (
      tester,
    ) async {
      await open(
        tester,
        'v3.0.4+270',
        locale: locale,
        width: locale == 'en-US' ? 1100 : 360,
      );
      final versions = labels(tester);
      expect(versions.first, 'Current version: @v'.tlParams({'v': '3.0.4'}));
      expect(versions[1], startsWith('v3.0.3'));
      expect(versions.where((v) => v.contains('3.0.4')), hasLength(1));
      expect(versions.any((v) => v.contains('beta')), isFalse);
      expect(find.byTooltip('All releases on GitHub'.tl), findsOneWidget);
      expect(
        find.textContaining(switch (locale) {
          'zh-CN' => '阅读器新增图片操作菜单',
          'zh-TW' => '閱讀器新增圖片操作菜單',
          _ => 'new image menu',
        }),
        findsOneWidget,
      );
      expect(find.textContaining('/compare/'), findsNothing);
      final view = find.descendant(
        of: find.byType(GuideDocumentView),
        matching: find.byType(Scrollable),
      );
      await tester.drag(view, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(view).position.pixels,
        greaterThan(0),
      );
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text(versions[1]).last);
      await tester.runAsync(() async => tester.pump());
      await tester.pumpAndSettle();
      expect(find.textContaining('AVIF'), findsWidgets);
      expect(tester.state<ScrollableState>(view).position.pixels, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an installed preview does not show a later stable release', (
    tester,
  ) async {
    await open(tester, '3.0.4-beta.2+269');
    expect(find.textContaining('database check fails'), findsOneWidget);
    expect(labels(tester)[1], startsWith('v3.0.3'));
  });

  testWidgets('unavailable notes do not hide published history', (
    tester,
  ) async {
    await open(tester, '999.0.0');
    expect(find.text('Release notes are unavailable'), findsOneWidget);
    expect(labels(tester).length, greaterThan(1));
    expect(find.byTooltip('All releases on GitHub'), findsOneWidget);
  });

  testWidgets('an unknown build does not label a release as installed', (
    tester,
  ) async {
    await open(tester, '0.0.0');
    expect(labels(tester).first, startsWith('v'));
    expect(find.textContaining('Current version:'), findsNothing);
  });

  testWidgets('the installed notes work without a published index', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final muted = Log.isMuted;
    Log.isMuted = true;
    rootBundle.evict('CHANGELOG.md');
    messenger.setMockMessageHandler('flutter/assets', (message) async => null);
    addTearDown(() {
      Log.isMuted = muted;
      messenger.setMockMessageHandler('flutter/assets', null);
      rootBundle.evict('CHANGELOG.md');
    });
    await open(tester, '3.0.4');
    expect(labels(tester), ['Current version: 3.0.4']);
    expect(find.textContaining('new image menu'), findsOneWidget);
  });
}
