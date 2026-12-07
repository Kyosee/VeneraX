import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final manager = LocalFavoritesManager();
  late Directory directory;
  late String originalDataPath;
  late String originalCachePath;
  String? created;

  final comic = FavoriteItem(
    id: 'kept-comic',
    name: 'Keep this comic',
    author: '',
    coverPath: '',
    type: ComicType.local,
    tags: [],
  );

  setUpAll(() async {
    await AppTranslation.init();
    directory = Directory.systemTemp.createTempSync('venera-folder-create-');
    originalDataPath = App.dataPath;
    originalCachePath = App.cachePath;
    App.dataPath = directory.path;
    App.cachePath = directory.path;
    await appdata.init();
    await manager.init();
  });

  tearDownAll(() async {
    await DatabaseGateway.instance.runExclusive(() async {});
    manager.close();
    App.dataPath = originalDataPath;
    App.cachePath = originalCachePath;
    App.mainNavigatorKey = null;
    directory.deleteSync(recursive: true);
  });

  setUp(() {
    created = null;
    appdata.settings['language'] = 'en-US';
    for (final folder in manager.folderNames) {
      if (manager.existsFolder(folder)) manager.deleteFolder(folder);
    }
  });

  Future<void> open(
    WidgetTester tester, {
    String? parent,
    String? current,
    Size size = const Size(390, 780),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    App.mainNavigatorKey = App.rootNavigatorKey;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: TextButton(
            onPressed: () async {
              created = await newFolder(parent: parent, currentFolder: current);
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String label, String value) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(value).last);
    await tester.pumpAndSettle();
  }

  Future<void> create(WidgetTester tester, [String name = 'New']) async {
    await tester.enterText(find.byType(TextField), name);
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(created, name);
    expect(tester.takeException(), isNull);
  }

  void nestedFolders() {
    for (final name in ['A', 'B', 'Child', 'Grandchild', 'B child']) {
      manager.createFolder(name);
    }
    manager.moveFolder('Child', 'A');
    manager.moveFolder('Grandchild', 'Child');
    manager.moveFolder('B child', 'B');
    manager.addComic('Child', comic);
  }

  testWidgets('the first folder can be created without an existing parent', (
    tester,
  ) async {
    await open(tester);
    await create(tester);
    expect(manager.folderNames, ['New']);
    expect(manager.folderTree.parentOf('New'), isNull);
  });

  testWidgets('first preserves over 100 arranged folders and persists', (
    tester,
  ) async {
    for (var i = 0; i < 105; i++) {
      manager.createFolder('Folder $i');
    }
    final previous = manager.folderNames.reversed.toList();
    manager.reorderFolders(null, previous);
    manager.addComic(previous[20], comic);
    await open(tester);
    await create(tester);
    expect(manager.folderNames, ['New', ...previous]);
    expect(
      manager.getComic(previous[20], comic.id, comic.type).name,
      comic.name,
    );
    await tester.runAsync(() async {
      await DatabaseGateway.instance.runExclusive(() async {
        manager.close();
        await manager.init();
      });
    });
    expect(manager.folderNames, ['New', ...previous]);
    expect(
      manager.getComic(previous[20], comic.id, comic.type).name,
      comic.name,
    );
  });

  for (final atEnd in [false, true]) {
    testWidgets(
      'new subfolder uses ${atEnd ? 'last' : 'first'} sibling position',
      (tester) async {
        nestedFolders();
        await open(tester, parent: 'A', current: 'A');
        await tester.tap(find.text('Folder position'));
        await tester.pumpAndSettle();
        expect(find.text('After "A"'), findsNothing);
        await tester.tap(
          find.text(atEnd ? 'Last at this level' : 'First at this level').last,
        );
        await tester.pumpAndSettle();
        await create(tester);
        expect(
          manager.folderTree.childrenOf('A'),
          atEnd ? ['Child', 'New'] : ['New', 'Child'],
        );
        expect(manager.folderTree.childrenOf(null), ['A', 'B']);
        expect(manager.folderTree.parentOf('Grandchild'), 'Child');
        expect(
          manager.getComic('Child', comic.id, comic.type).name,
          comic.name,
        );
      },
    );
  }

  testWidgets('after current places a sibling after the whole subtree', (
    tester,
  ) async {
    nestedFolders();
    await open(tester, current: 'A');
    await choose(tester, 'Folder position', 'After "A"');
    await create(tester);
    expect(manager.folderNames, [
      'A',
      'Child',
      'Grandchild',
      'New',
      'B',
      'B child',
    ]);
    expect(manager.folderTree.childrenOf(null), ['A', 'New', 'B']);
    expect(manager.getComic('Child', comic.id, comic.type).name, comic.name);
  });

  testWidgets('changing the parent resets an invalid after-current choice', (
    tester,
  ) async {
    nestedFolders();
    await open(tester, current: 'A');
    await choose(tester, 'Folder position', 'After "A"');
    await choose(tester, 'Parent folder', 'B');
    expect(find.text('First at this level'), findsOneWidget);
    await tester.tap(find.text('Folder position'));
    await tester.pumpAndSettle();
    expect(find.text('After "A"'), findsNothing);
    await tester.tap(find.text('First at this level').last);
    await tester.pumpAndSettle();
    await create(tester);
    expect(manager.folderTree.childrenOf('B'), ['New', 'B child']);
    expect(manager.folderTree.childrenOf(null), ['A', 'B']);
  });

  for (final deleted in [false, true]) {
    testWidgets(
      'a ${deleted ? 'deleted' : 'moved'} reference falls back to first',
      (tester) async {
        nestedFolders();
        await open(tester, current: 'A');
        await choose(tester, 'Folder position', 'After "A"');
        if (deleted) {
          await tester.runAsync(() async {
            manager.deleteFolder('A');
            await DatabaseGateway.instance.runExclusive(() async {});
          });
        } else {
          manager.moveFolder('A', 'B');
        }
        final previous = [...manager.folderTree.childrenOf(null)];
        await create(tester);
        expect(manager.folderTree.childrenOf(null), ['New', ...previous]);
        expect(
          manager.getComic('Child', comic.id, comic.type).name,
          comic.name,
        );
      },
    );
  }

  testWidgets('file import honors the same parent and after-current position', (
    tester,
  ) async {
    nestedFolders();
    const channel = MethodChannel('venera/select_file');
    final file = File('${directory.path}/import.json');
    file.writeAsStringSync(
      jsonEncode({
        'name': 'Imported',
        'comics': [comic.toJson()],
      }),
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'selectFile');
      return file.path;
    });
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await open(tester, parent: 'A', current: 'Child');
    await choose(tester, 'Folder position', 'After "Child"');
    await tester.runAsync(() async {
      await tester.tap(find.text('Import from file'));
      for (var i = 0; i < 100 && !manager.existsFolder('Imported'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(created, 'Imported');
    expect(manager.folderTree.childrenOf('A'), ['Child', 'Imported']);
    expect(manager.folderNames, [
      'A',
      'Child',
      'Grandchild',
      'Imported',
      'B',
      'B child',
    ]);
    expect(manager.getComic('Imported', comic.id, comic.type).name, comic.name);
    expect(manager.getComic('Child', comic.id, comic.type).name, comic.name);
  });

  for (final locale in ['en-US', 'zh-CN', 'zh-TW']) {
    for (final width in [320.0, 1200.0]) {
      testWidgets(
        'new-folder choices fit $locale at width $width and large text',
        (tester) async {
          const name = 'A very long favorite folder name for layout testing';
          manager.createFolder(name);
          appdata.settings['language'] = locale;
          await open(
            tester,
            current: name,
            size: Size(width, 780),
            textScale: 2,
          );
          final label = 'Folder position'.tl;
          expect(find.text(label), findsOneWidget);
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
          expect(find.text('After "@f"'.tlParams({'f': name})), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('Last at this level'.tl));
          await tester.pumpAndSettle();
          expect(find.text('Last at this level'.tl), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
