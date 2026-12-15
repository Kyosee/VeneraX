import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_source/source_library.dart';
import 'package:venera/pages/comic_source_page.dart';
import 'package:venera/utils/translations.dart';

const _catalog = '''
[
  {"key":"one","name":"One","version":"1.0","fileName":"one.js"},
  {"key":"two","name":"Two","version":"2.0","url":"https://example.org/two.js"}
]
''';

Future<void> _mount(
  WidgetTester tester,
  Future<String> Function(String url) load,
) async {
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: App.rootNavigatorKey,
      builder: (_, child) => OverlayWidget(child!),
      home: ComicSourcePage(loadSource: load),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUpAll(() async {
    await AppTranslation.init();
    temp = await Directory.systemTemp.createTemp('source-library-input-');
    App.dataPath = temp.path;
    App.isBackgroundTask = true;
    await appdata.init();
  });
  tearDownAll(() => temp.delete(recursive: true));

  setUp(() {
    appdata.settings['language'] = 'zh-CN';
    appdata.settings['comicSourceLibraries'] = [];
    appdata.settings['comicSourceListUrl'] = '';
  });

  test('recognizes catalogs by content, including extensionless links', () {
    const url = 'https://example.org/list';
    expect(isSourceLibraryCatalog('\uFEFF  $_catalog', url), isTrue);
    expect(
      isSourceLibraryCatalog('\u00a0$_catalog', 'https://example.org/demo.js'),
      isTrue,
    );
    expect(
      isSourceLibraryCatalog(
        '[{"key":"a","version":"1","name":"A","url":"https://example.org/a"}]',
        url,
      ),
      isTrue,
    );
    expect(isSourceLibraryCatalog(_catalog, 'file:///index.json'), isFalse);
  });

  test('catalog entries can have script queries and fragments', () {
    expect(
      isSourceLibraryCatalog(
        '[{"key":"a","fileName":"a.js?rev=1#top"},'
            '{"key":"b","url":"https://example.org/b.js?v=2"}]',
        'https://example.org/library',
      ),
      isTrue,
    );
  });

  test('scripts, errors and unrelated lists are never saved as libraries', () {
    for (final body in [
      'class Example extends ComicSource {}',
      '$_catalog;\nclass Example extends ComicSource {}',
      'class Example extends ComicSource { data = $_catalog; }',
      '<html>Not found</html>',
      '{"error":"Not found"}',
      '[{"key":"a","fileName":"a.js"}',
      '[]',
      '[{"key":"a","url":"https://example.org/article"}]',
      '[{"key":"a","fileName":"a.jpg"}]',
      '[{"key":"a","fileName":"a.js"},null]',
      '[{"key":"","fileName":"a.js"}]',
      '[{"name":"A","fileName":"a.js"}]',
      '[{"key":"bad key","fileName":"a.js"}]',
      '[{"key":"a","name":"A","version":"1","url":"https://example.org/a.jpg"}]',
      '[{"key":"a","fileName":"a.js","url":"https://example.org/a.html"}]',
      '[{"key":"a","name":"","version":"","url":"https://example.org/a"}]',
      '[{"key":"a","fileName":"a.js"},{"key":"b","fileName":"b.png"}]',
    ]) {
      expect(
        isSourceLibraryCatalog(body, 'https://example.org/index.json'),
        isFalse,
        reason: body,
      );
    }
  });

  testWidgets('a failed save leaves no library or success toast', (
    tester,
  ) async {
    const url = 'https://example.org/index.json';
    await _mount(tester, (_) async => _catalog);
    final blocked = File('${temp.path}/blocked')..createSync();
    App.dataPath = blocked.path;
    addTearDown(() => App.dataPath = temp.path);
    await tester.enterText(find.byType(TextField), url);
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(ComicSourceLibraryManager.all(), isEmpty);
    expect(appdata.settings['comicSourceListUrl'], isEmpty);
    expect(find.textContaining('已添加来源库'), findsNothing);
    expect(find.text('来源库保存失败，请检查存储空间和写入权限。'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  test(
    'automatic names count up and editing does not collide with itself',
    () async {
      for (var i = 0; i <= 6; i++) {
        final url = 'https://example.org/$i/books/index.json';
        final library = (await ComicSourceLibraryManager.add('', url)).library;
        final expected = i == 0 ? 'example.org/books' : 'example.org/books $i';
        expect(library.name, expected);
        ComicSourceLibraryManager.edit(library.id, name: '', url: url);
        expect(ComicSourceLibraryManager.find(library.id)!.name, expected);
      }
    },
  );

  testWidgets('check saves a catalog once and briefly shows its name', (
    tester,
  ) async {
    const url = 'https://example.org/books/index.json?branch=main';
    final requests = <String>[];
    await _mount(tester, (value) async {
      requests.add(value);
      return _catalog;
    });
    await tester.enterText(find.byType(TextField), '  $url  ');
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();

    expect(requests, [url]);
    final library = ComicSourceLibraryManager.all().single;
    expect(library.url, url);
    expect(library.name, 'example.org/books');
    expect(ComicSource.all(), isEmpty);
    final saved = jsonDecode(
      File('${temp.path}/appdata.json').readAsStringSync(),
    );
    expect(saved['settings']['comicSourceLibraries'].single['url'], url);
    final message = find.text('已添加来源库「example.org/books」');
    expect(message, findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(message, findsNothing);
  });

  testWidgets('Enter recognizes a duplicate and preserves user choices', (
    tester,
  ) async {
    const url = 'https://example.org/catalog';
    final original = ComicSourceLibrary(
      id: 'existing',
      name: '自定义',
      url: url,
      enabled: false,
    );
    await ComicSourceLibraryManager.save([original]);
    await _mount(tester, (_) async => _catalog);
    await tester.enterText(
      find.byType(TextField),
      'https://EXAMPLE.org/catalog/',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(ComicSourceLibraryManager.all().single.toJson(), original.toJson());
    expect(find.text('来源库「自定义」已存在'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'a new catalog uses the first free suffix in the toast and list',
    (tester) async {
      const url =
          'https://raw.githubusercontent.com/owner/books/main/index.json';
      final first = (await ComicSourceLibraryManager.add('', url)).library;
      await ComicSourceLibraryManager.add('books 1', 'https://example.org/one');
      await ComicSourceLibraryManager.add(
        'books 3',
        'https://example.org/three',
      );
      ComicSourceLibraryManager.setEnabled(first.id, false);
      await _mount(tester, (_) async => _catalog);
      await tester.enterText(
        find.byType(TextField),
        'https://cdn.jsdelivr.net/gh/owner/books@main/index.json',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('已添加来源库「books 2」'), findsOneWidget);
      expect(ComicSourceLibraryManager.all().map((lib) => lib.name), [
        'books',
        'books 1',
        'books 3',
        'books 2',
      ]);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('cancel ignores a catalog that arrives late', (tester) async {
    final response = Completer<String>();
    await _mount(tester, (_) => response.future);
    await tester.enterText(
      find.byType(TextField),
      'https://example.org/index.json',
    );
    await tester.tap(find.byIcon(Icons.check));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('取消'));
    response.complete(_catalog);
    await tester.pumpAndSettle();
    expect(ComicSourceLibraryManager.all(), isEmpty);
    expect(find.textContaining('已添加来源库'), findsNothing);
  });
}
