import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/image_translation/translation_acceleration.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/pages/settings/translation_acceleration_setting.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);
  setUp(() {
    appdata.settings['language'] = 'en-US';
    TranslationAcceleration.lastRun.value = null;
  });
  tearDown(() => TranslationAcceleration.lastRun.value = null);

  Future<void> show(WidgetTester tester, Widget tile) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        home: Scaffold(body: tile),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('advanced translation settings include local OCR acceleration', (
    tester,
  ) async {
    await show(
      tester,
      const ReaderSettings(
        translationOnly: true,
        section: 'Advanced translation settings',
      ),
    );
    expect(find.text('Local OCR acceleration'), findsOneWidget);
  });

  for (final (language, query) in [
    ('en-US', 'CUDA'),
    ('zh-CN', '硬件加速'),
    ('zh-TW', '硬體加速'),
  ]) {
    testWidgets('settings search locates acceleration in $language', (
      tester,
    ) async {
      appdata.settings['language'] = language;
      await show(tester, const SettingsPage());
      await tester.enterText(find.byType(TextField).first, query);
      await tester.pumpAndSettle();
      await tap(
        tester,
        find.byKey(const ValueKey('settings-result-Local OCR acceleration')),
      );
      expect(
        find
            .widgetWithText(ListTile, 'Local OCR acceleration'.tl)
            .hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings-search-highlight')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('small screen shows selection separately from the last run', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    addTearDown(tester.view.reset);
    var selected = TranslationBackend.auto;
    await show(
      tester,
      TranslationAccelerationSetting(
        selected: selected,
        onChanged: (value) async => selected = value,
        downloads: const [],
        available: () async => [TranslationBackend.coreML],
      ),
    );
    expect(find.textContaining('No recent OCR run'), findsOneWidget);
    TranslationAcceleration.lastRun.value = const TranslationAccelerationReport(
      used: {TranslationBackend.coreML, TranslationBackend.cpu},
      fellBack: true,
    );
    await tester.pump();
    expect(find.textContaining('This device · Automatic'), findsOneWidget);
    expect(find.textContaining('Core ML + CPU'), findsOneWidget);
    expect(find.textContaining('CPU fallback used'), findsOneWidget);
    await tap(tester, find.text('Local OCR acceleration'));
    expect(find.text('CUDA'), findsNothing);
    expect(find.byTooltip('Download'), findsNothing);
    await tap(tester, find.text('Core ML'));
    expect(selected, TranslationBackend.coreML);
    expect(tester.takeException(), isNull);
  });

  for (final probeFails in [true, false]) {
    testWidgets('CPU remains selectable when probe fails: $probeFails', (
      tester,
    ) async {
      var selected = TranslationBackend.cuda;
      await show(
        tester,
        TranslationAccelerationSetting(
          selected: selected,
          onChanged: (value) async => selected = value,
          downloads: const [TranslationBackend.cuda],
          installed: (_) => true,
          available: () async {
            if (probeFails) throw StateError('probe failed');
            return [];
          },
        ),
      );
      await tap(tester, find.text('Local OCR acceleration'));
      expect(
        find.textContaining(
          probeFails ? 'Could not check acceleration' : 'CUDA is unavailable',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Installed but unavailable'),
        probeFails ? findsNothing : findsOneWidget,
      );
      expect(find.byTooltip('Download'), findsNothing);
      await tap(tester, find.text('CPU only'));
      expect(selected, TranslationBackend.cpu);
    });
  }

  for (final (language, directMLHint) in [
    ('en-US', 'No CUDA required.'),
    ('zh-CN', '无需 CUDA。'),
    ('zh-TW', '無需 CUDA。'),
  ]) {
    testWidgets('DirectML requirements remain after download in $language', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 560);
      addTearDown(tester.view.reset);
      appdata.settings['language'] = language;
      var installed = false;
      var selection = TranslationBackend.auto;
      await show(
        tester,
        TranslationAccelerationSetting(
          selected: selection,
          onChanged: (mode) async => selection = mode,
          available: () async => installed ? [TranslationBackend.directML] : [],
          downloads: const [
            TranslationBackend.directML,
            TranslationBackend.cuda,
          ],
          installed: (mode) => mode == TranslationBackend.directML && installed,
          downloadBytes: (mode) =>
              mode == TranslationBackend.directML ? 220191089 : 207686427,
          download: (mode, {required cancelToken, required onProgress}) async {
            expect(mode, TranslationBackend.directML);
            installed = true;
          },
        ),
      );
      await tap(tester, find.text('Local OCR acceleration'.tl));
      final directML = find.widgetWithText(ListTile, 'DirectML');
      final hint = find.descendant(
        of: directML,
        matching: find.textContaining(directMLHint),
      );
      expect(hint, findsOneWidget);
      expect(find.textContaining('DirectX 12'), findsOneWidget);
      expect(find.textContaining('cuDNN 9'), findsOneWidget);
      expect(find.text('220.2 MB'), findsOneWidget);
      await tap(
        tester,
        find.descendant(of: directML, matching: find.byIcon(Icons.download)),
      );
      expect(find.text('220.2 MB'), findsNothing);
      expect(hint, findsOneWidget);
      await tap(tester, find.text('DirectML'));
      expect(selection, TranslationBackend.directML);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('closing the picker cancels an outstanding download', (
    tester,
  ) async {
    late CancelToken token;
    await show(
      tester,
      TranslationAccelerationSetting(
        selected: TranslationBackend.cpu,
        onChanged: (_) async => fail('Closing must keep the previous choice'),
        downloads: const [TranslationBackend.directML],
        installed: (_) => false,
        available: () async => [],
        download: (mode, {required cancelToken, required onProgress}) async {
          token = cancelToken;
          await token.whenCancel;
          onProgress(0.8);
        },
      ),
    );
    await tap(tester, find.text('Local OCR acceleration'));
    await tap(tester, find.byTooltip('Download'));
    await tap(tester, find.byTooltip('Close'));
    expect(token.isCancelled, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only downloads on request and refreshes modes after retry', (
    tester,
  ) async {
    var selected = TranslationBackend.auto;
    var attempts = 0;
    var installed = false;
    late CancelToken token;
    await show(
      tester,
      TranslationAccelerationSetting(
        selected: selected,
        onChanged: (value) async => selected = value,
        available: () async => installed ? [TranslationBackend.cuda] : [],
        downloads: const [TranslationBackend.cuda],
        installed: (_) => installed,
        downloadBytes: (_) => 42000000,
        download: (mode, {required cancelToken, required onProgress}) async {
          token = cancelToken;
          attempts++;
          if (attempts == 1) {
            onProgress(0.25);
            throw await token.whenCancel;
          }
          if (attempts == 2) throw StateError('download failed');
          installed = true;
        },
      ),
    );
    await tap(tester, find.text('Local OCR acceleration'));
    expect(attempts, 0);
    expect(find.text('42.0 MB'), findsOneWidget);
    expect(find.textContaining('CUDA 12 and cuDNN 9'), findsOneWidget);
    await tap(tester, find.byTooltip('Download'));
    expect(find.text('25%'), findsOneWidget);
    await tap(tester, find.byTooltip('Cancel download'));
    expect(token.isCancelled, isTrue);
    expect(find.text('Download failed'), findsNothing);
    await tap(tester, find.byTooltip('Download'));
    expect(find.text('Download failed'), findsOneWidget);
    await tap(tester, find.byTooltip('Retry'));
    expect(find.byTooltip('Download'), findsNothing);
    expect(selected, TranslationBackend.auto);
    await tap(tester, find.text('CUDA'));
    expect(selected, TranslationBackend.cuda);
    expect(attempts, 3);
  });
}
