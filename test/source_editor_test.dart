import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/pages/comic_source_page.dart';
import 'package:venera/utils/source_editor.dart';
import 'package:venera/utils/translations.dart';

typedef _Call = ({String executable, List<String> args, bool shell});
typedef _Outcome = Future<ProcessResult> Function();

ProcessResult _result(int code) => ProcessResult(1, code, '', '');

class _FakeRunner {
  _FakeRunner(this.outcomes);

  final List<_Outcome> outcomes;
  final calls = <_Call>[];

  Future<ProcessResult> call(
    String executable,
    List<String> args, {
    required bool runInShell,
  }) {
    calls.add((executable: executable, args: args, shell: runInShell));
    return outcomes[calls.length - 1]();
  }
}

const _path = '/Users/example/漫画 源/sample source.js';

_Call _macCall(String path) => (
  executable: '/usr/bin/open',
  args: ['-b', 'com.microsoft.VSCode', path],
  shell: false,
);

_Call _cliCall(String path, {bool shell = false}) =>
    (executable: 'code', args: [path], shell: shell);

void _expectCalls(_FakeRunner runner, List<_Call> expected) {
  expect(runner.calls, hasLength(expected.length));
  for (var i = 0; i < expected.length; i++) {
    expect(runner.calls[i].executable, expected[i].executable);
    expect(runner.calls[i].args, expected[i].args);
    expect(runner.calls[i].shell, expected[i].shell);
  }
}

ComicSource _source(String path) => ComicSource(
  'Editor test source',
  'editor_test_source',
  null,
  null,
  null,
  null,
  const [],
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  path,
  '',
  '1.0.0',
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  false,
  false,
  null,
  null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('external editor launch', () {
    test('macOS uses Launch Services without a CLI or shell', () async {
      final runner = _FakeRunner([() async => _result(0)]);
      expect(
        await launchSourceEditor(
          _path,
          platform: TargetPlatform.macOS,
          run: runner.call,
        ),
        isTrue,
      );
      _expectCalls(runner, [_macCall(_path)]);
      expect(runner.calls.single.args.last, _path);
    });

    test('macOS uses CLI only after Launch Services fails', () async {
      final runner = _FakeRunner([
        () async => _result(1),
        () async => _result(0),
      ]);
      expect(
        await launchSourceEditor(
          _path,
          platform: TargetPlatform.macOS,
          run: runner.call,
        ),
        isTrue,
      );
      _expectCalls(runner, [_macCall(_path), _cliCall(_path)]);
    });

    test(
      'macOS passes shell-like filename characters as one argument',
      () async {
        const path = '/Users/example/漫画 源/a & b (draft).js';
        final runner = _FakeRunner([() async => _result(0)]);
        expect(
          await launchSourceEditor(
            path,
            platform: TargetPlatform.macOS,
            run: runner.call,
          ),
          isTrue,
        );
        _expectCalls(runner, [_macCall(path)]);
      },
    );

    test('macOS treats both failed launches as failure', () async {
      final runner = _FakeRunner([
        () async => _result(1),
        () async => throw ProcessException('code', [_path]),
      ]);
      expect(
        await launchSourceEditor(
          _path,
          platform: TargetPlatform.macOS,
          run: runner.call,
        ),
        isFalse,
      );
      _expectCalls(runner, [_macCall(_path), _cliCall(_path)]);
    });

    test('macOS can fall back to code if open cannot start', () async {
      final runner = _FakeRunner([
        () async => throw ProcessException('/usr/bin/open', []),
        () async => _result(0),
      ]);
      expect(
        await launchSourceEditor(
          _path,
          platform: TargetPlatform.macOS,
          run: runner.call,
        ),
        isTrue,
      );
      _expectCalls(runner, [_macCall(_path), _cliCall(_path)]);
    });

    for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
      test('${platform.name} validates the CLI exit status', () async {
        final shell = platform == TargetPlatform.windows;
        final path = shell ? r'C:\漫画 源\sample source.js' : _path;
        for (final code in [0, 127]) {
          final runner = _FakeRunner([() async => _result(code)]);
          expect(
            await launchSourceEditor(
              path,
              platform: platform,
              run: runner.call,
            ),
            code == 0,
          );
          _expectCalls(runner, [_cliCall(path, shell: shell)]);
          expect(runner.calls.single.args, [path]);
        }
        final missing = _FakeRunner([
          () async => throw ProcessException('code', [path]),
        ]);
        expect(
          await launchSourceEditor(path, platform: platform, run: missing.call),
          isFalse,
        );
        _expectCalls(missing, [_cliCall(path, shell: shell)]);
      });
    }

    test(
      'Windows falls back rather than passing shell metacharacters',
      () async {
        for (final path in [
          r'C:\漫画 源\a&b.js',
          r'C:\漫画 源\a%b.js',
          r'C:\漫画 源\a!b.js',
          r'C:\漫画 源\a^b.js',
          r'C:\漫画 源\a(b).js',
          'C:\\漫画 源\\a\nb.js',
          r'\relative-root\sample.js',
          'relative.js',
        ]) {
          final runner = _FakeRunner([]);
          expect(
            await launchSourceEditor(
              path,
              platform: TargetPlatform.windows,
              run: runner.call,
            ),
            isFalse,
          );
          expect(runner.calls, isEmpty);
        }
      },
    );

    for (final platform in TargetPlatform.values.where(
      (p) => ![
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ].contains(p),
    )) {
      test('${platform.name} never starts an external editor', () async {
        final runner = _FakeRunner([]);
        expect(
          await launchSourceEditor(_path, platform: platform, run: runner.call),
          isFalse,
        );
        expect(runner.calls, isEmpty);
      });
    }
  });

  group('source page Edit action', () {
    late Directory temp;
    late File script;
    late ComicSource source;
    var reloads = 0;
    final originalPath = App.dataPath;
    final originalBackground = App.isBackgroundTask;

    setUpAll(() async {
      temp = Directory.systemTemp.createTempSync('source-editor-');
      App.dataPath = temp.path;
      App.isBackgroundTask = true;
      await AppTranslation.init();
      await appdata.init();
      script = File('${temp.path}${Platform.pathSeparator}漫画 源.js');
      script.writeAsStringSync('// Test source only');
      source = _source(script.path);
    });

    setUp(() {
      reloads = 0;
      appdata.settings['language'] = 'zh-CN';
      appdata.settings['comicSourceLibraries'] = [];
      appdata.settings['comicSourceListUrl'] = '';
      expect(ComicSourceManager().add(source), isTrue);
    });

    tearDown(() {
      ComicSourceManager().remove(source.key);
      debugDefaultTargetPlatformOverride = null;
    });

    tearDownAll(() {
      App.dataPath = originalPath;
      App.isBackgroundTask = originalBackground;
      temp.deleteSync(recursive: true);
    });

    Future<void> mount(
      WidgetTester tester,
      _FakeRunner runner,
      TargetPlatform platform,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (_, child) => OverlayWidget(child!),
          home: ComicSourcePage(
            runEditor: runner.call,
            reloadSources: () async {
              reloads++;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byIcon(Icons.edit_note));
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    }

    testWidgets('success shows one reload dialog and honors Continue', (
      tester,
    ) async {
      final launch = Completer<ProcessResult>();
      final runner = _FakeRunner([() => launch.future]);
      await mount(tester, runner, TargetPlatform.macOS);
      final edit = find.byIcon(Icons.edit_note);
      await tester.tap(edit);
      await tester.tap(edit);
      await tester.pump();
      _expectCalls(runner, [_macCall(script.path)]);
      expect(find.text('重新加载配置文件'), findsNothing);
      launch.complete(_result(0));
      await tester.pumpAndSettle();
      expect(find.text('重新加载配置文件'), findsOneWidget);
      expect(find.byType(CodeEditor), findsNothing);
      expect(reloads, 0);
      await tester.tap(find.text('Continue'.tl));
      await tester.pumpAndSettle();
      expect(reloads, 1);
      expect(find.text('重新加载配置文件'), findsNothing);
      await unmount(tester);
    });

    testWidgets('Cancel does not reload after a successful launch', (
      tester,
    ) async {
      // The injected Windows launch never reads this synthetic path.
      const windowsPath = r'C:\漫画 源\sample source.js';
      ComicSourceManager().remove(source.key);
      expect(ComicSourceManager().add(_source(windowsPath)), isTrue);
      final runner = _FakeRunner([() async => _result(0)]);
      await mount(tester, runner, TargetPlatform.windows);
      await tester.tap(find.byIcon(Icons.edit_note));
      await tester.pumpAndSettle();
      expect(find.text('重新加载配置文件'), findsOneWidget);
      await tester.tap(find.text('Cancel'.tl));
      await tester.pumpAndSettle();
      expect(reloads, 0);
      _expectCalls(runner, [_cliCall(windowsPath, shell: true)]);
      await unmount(tester);
    });

    testWidgets('nonzero and missing CLI show fallback in actual Edit flow', (
      tester,
    ) async {
      final runner = _FakeRunner([
        () async => _result(1),
        () async => throw ProcessException('code', []),
      ]);
      await mount(tester, runner, TargetPlatform.macOS);
      await tester.tap(find.byIcon(Icons.edit_note));
      await tester.pumpAndSettle();
      expect(find.text('重新加载配置文件'), findsNothing);
      expect(find.text('无法打开 VS Code，已使用内置编辑器。'), findsOneWidget);
      expect(find.byType(CodeEditor), findsOneWidget);
      expect(
        tester.widget<CodeEditor>(find.byType(CodeEditor)).initialValue,
        '// Test source only',
      );
      _expectCalls(runner, [_macCall(script.path), _cliCall(script.path)]);
      expect(reloads, 0);
      App.rootNavigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(reloads, 1);
      await tester.pump(const Duration(seconds: 5));
      await unmount(tester);
      expect(script.readAsStringSync(), '// Test source only');
    });

    for (final platform in TargetPlatform.values.where(
      (platform) => {'android', 'iOS', 'ohos'}.contains(platform.name),
    )) {
      testWidgets('${platform.name} goes directly into built-in editor', (
        tester,
      ) async {
        final runner = _FakeRunner([]);
        await mount(tester, runner, platform);
        await tester.tap(find.byIcon(Icons.edit_note));
        await tester.pumpAndSettle();
        expect(runner.calls, isEmpty);
        expect(find.byType(CodeEditor), findsOneWidget);
        expect(find.text('无法打开 VS Code，已使用内置编辑器。'), findsNothing);
        App.rootNavigatorKey.currentState!.pop();
        await tester.pumpAndSettle();
        expect(reloads, 1);
        await unmount(tester);
      });
    }

    testWidgets(
      'launch completion after the page is destroyed adds no dialog',
      (tester) async {
        final launch = Completer<ProcessResult>();
        final runner = _FakeRunner([() => launch.future]);
        await mount(tester, runner, TargetPlatform.macOS);
        await tester.tap(find.byIcon(Icons.edit_note));
        await tester.pump();
        await unmount(tester);
        launch.complete(_result(0));
        await tester.pumpAndSettle();
        expect(find.text('重新加载配置文件'), findsNothing);
        expect(reloads, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('failed launch after disposal does not open built-in editor', (
      tester,
    ) async {
      final launch = Completer<ProcessResult>();
      final runner = _FakeRunner([() => launch.future]);
      await mount(tester, runner, TargetPlatform.linux);
      await tester.tap(find.byIcon(Icons.edit_note));
      await tester.pump();
      await unmount(tester);
      launch.complete(_result(127));
      await tester.pumpAndSettle();
      expect(find.byType(CodeEditor), findsNothing);
      expect(find.text('无法打开 VS Code，已使用内置编辑器。'), findsNothing);
      expect(reloads, 0);
      expect(tester.takeException(), isNull);
    });
  });
}
