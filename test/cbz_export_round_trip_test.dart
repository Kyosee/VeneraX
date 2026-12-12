import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart' show Archive, ArchiveFile, ZipDecoder, ZipEncoder;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show MaterialApp, Scaffold;
import 'package:flutter/services.dart';
import 'package:flutter_saf/flutter_saf.dart' show AndroidFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart' show OverlayWidget;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/utils/cbz.dart';
import 'package:venera/utils/import_comic.dart';
import 'package:venera/utils/io.dart' show overrideIO;
import 'package:venera/utils/translations.dart';
import 'package:zip_flutter/zip_flutter.dart';

import 'fixtures/avif_page.dart';
import 'fixtures/pdf_fixture.dart';

class _SafArchive extends Fake implements AndroidFile {
  _SafArchive(this.path, this.contents);

  @override
  final String path;
  final File contents;

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      contents.open(mode: mode);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late String previousDataPath;
  late String previousCachePath;
  late TargetPlatform? previousTarget;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('cbz-round-trip-');
    previousDataPath = App.dataPath;
    previousCachePath = App.cachePath;
    previousTarget = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    App.dataPath = root.path;
    App.cachePath = (await Directory('${root.path}/cache').create()).path;
    await appdata.init();
    await AppTranslation.init();
    appdata.settings['language'] = 'en-US';
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
  });

  tearDownAll(() async {
    await appdata.saveData(false);
    LocalManager().close();
    JsEngine().dispose();
    await root.delete(recursive: true);
    App.dataPath = previousDataPath;
    App.cachePath = previousCachePath;
    debugDefaultTargetPlatformOverride = previousTarget;
  });

  Future<Directory> pdfVolumes(String name) async {
    final folder = await Directory('${root.path}/$name').create();
    for (var volume = 8; volume > 0; volume--) {
      await File('${folder.path}/分册#$volume.PDF')
          .writeAsBytes(pdfFixture(pageCount: 2));
    }
    return folder;
  }

  Future<void> showImportHost(WidgetTester tester) async {
    addTearDown(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: App.rootNavigatorKey,
      builder: (_, child) => OverlayWidget(child!),
      home: const Scaffold(),
    ));
  }

  testWidgets('iOS imports eight PDF volumes from one ZIP in order', (tester) async {
    await showImportHost(tester);
    const channel = MethodChannel('plugins.flutter.io/file_selector');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final archive = File('${root.path}/合集.zip');
    messenger.setMockMethodCallHandler(channel, (call) async => [archive.path]);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.runAsync(() async {
      final input = Archive();
      for (var volume = 8; volume > 0; volume--) {
        input.addFile(ArchiveFile.bytes('合集/卷#$volume.PDF', pdfFixture(pageCount: 2)));
      }
      input.addFile(ArchiveFile.string('__MACOSX/合集/._卷#1.PDF', 'metadata'));
      await archive.writeAsBytes(ZipEncoder().encode(input));
      final before = LocalManager().count;
      final progress = <ImportComicProgress>[];
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        expect(await ImportComic(onProgress: progress.add).files(), isTrue);
        expect(LocalManager().count, before + 8);
        expect(progress.where((step) => step.message == 'Converting PDF 100%')
            .map((step) => step.current), [
          for (var number = 1; number <= 8; number++) '卷#$number.PDF',
        ]);
        for (var number = 1; number <= 8; number++) {
          final comic = LocalManager().findByName('卷#$number')!;
          final pages = await LocalManager().getImagesForComic(comic, 1);
          expect(pages, hasLength(2));
          expect(pages.first, endsWith('1.png'));
          expect(pages.last, endsWith('2.png'));
          expect(await comic.coverFile.length(), greaterThan(0));
        }
        expect(Directory(App.cachePath).listSync(), isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
    await tester.pump();
    expect(find.text('Imported 8 comics'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('iOS folder access lasts through all eight PDF imports', (tester) async {
    await showImportHost(tester);
    const channel = MethodChannel('venera/method_channel');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final released = <String>[];
    final progress = <ImportComicProgress>[];
    String? picked;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getDirectoryPath') return picked;
      expect(call.method, 'stopAccessingSecurityScopedResource');
      released.add(call.arguments as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.runAsync(() async {
      final importer = ImportComic(onProgress: (step) {
        expect(released, isEmpty);
        progress.add(step);
      });
      final folder = await pdfVolumes('picked');
      final before = LocalManager().count;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        expect(await importer.importFolder((_) async => null), isFalse);
        expect(released, isEmpty);
        picked = folder.path;
        expect(await importer.importFolder((_) async => fail('unexpected prompt')), isTrue);
        expect(released, [folder.path]);
        expect(LocalManager().count, before + 8);
        for (var volume = 1; volume <= 8; volume++) {
          final comic = LocalManager().findByName('分册#$volume')!;
          expect(await LocalManager().getImagesForComic(comic, 1), hasLength(2));
        }
        expect(progress.where((step) => step.message == 'Converting PDF 100%'), hasLength(8));
        expect(folder.listSync(), hasLength(8));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
    await tester.pump();
    expect(find.text('Imported 8 comics'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('iOS releases the folder after confirmation, copy or read failure', (tester) async {
    await showImportHost(tester);
    const channel = MethodChannel('venera/method_channel');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final released = <String>[];
    final folder = Directory('${root.path}/picked-images');
    var picked = folder.path;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getDirectoryPath') return picked;
      expect(call.method, 'stopAccessingSecurityScopedResource');
      released.add(call.arguments as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.runAsync(() async {
      final chapter = await Directory('${folder.path}/chapter').create(recursive: true);
      final source = await File('${chapter.path}/1.jpg').writeAsBytes([1, 2, 3]);
      const importer = ImportComic();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        expect(await importer.importFolder((guess) async {
          expect(guess, isTrue);
          expect(released, isEmpty);
          return null;
        }), isFalse);
        expect(released, [folder.path]);
        expect(await importer.importFolder((_) async => false), isTrue);
        expect(released, [folder.path, folder.path]);
        final comic = LocalManager().findByName('picked-images')!;
        expect(comic.baseDir, isNot(folder.path));
        expect(await comic.coverFile.readAsBytes(), await source.readAsBytes());
        picked = '${root.path}/unavailable';
        expect(await importer.importFolder((_) async => false), isFalse);
        expect(released, [folder.path, folder.path, picked]);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
    await tester.pump();
    expect(find.text('Failed to read local files'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('iOS multi-select registers good volumes and reports failures', (tester) async {
    await showImportHost(tester);
    const channel = MethodChannel('plugins.flutter.io/file_selector');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final selected = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'openFile');
      expect(call.arguments['multiple'], isTrue);
      return selected;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final importer = ImportComic(onProgress: (_) {});
    await tester.runAsync(() async {
      final good = await File('${root.path}/good.pdf').writeAsBytes(pdfFixture(pageCount: 1));
      final bad = await File('${root.path}/bad.zip').writeAsString('not a zip');
      final bundle = File('${root.path}/backup.venera_comics');
      final entry = {'id': 'mixed', 'comicType': 0, 'title': 'Restored', 'hasImages': true};
      final input = Archive()
        ..addFile(ArchiveFile.string('manifest.json', jsonEncode({
          'version': 1, 'exportedAt': 0, 'comics': [entry],
        })))
        ..addFile(ArchiveFile.string('comics/mixed_0/meta.json', jsonEncode(entry)))
        ..addFile(ArchiveFile.bytes('comics/mixed_0/1.avif', avifPageBytes()));
      await bundle.writeAsBytes(ZipEncoder().encode(input));
      selected.addAll([bad.path, good.path, bundle.path]);
      final before = LocalManager().count;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        expect(await importer.files(), isTrue);
        expect(LocalManager().count, before + 2);
        expect(LocalManager().findByName('Restored'), isNotNull);
        expect(LocalManager().findByName('good'), isNotNull);
        expect(Directory(App.cachePath).listSync(), isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
    await tester.pump();
    expect(find.text('Imported 2 comics\nSome files could not be imported'), findsOneWidget);
    selected.removeRange(1, selected.length);
    await tester.runAsync(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        expect(await importer.files(), isFalse);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
    await tester.pump();
    expect(find.text('Imported 0 comics'), findsNothing);
    expect(find.text('Import failed'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  test('imports SAF archives and clears their cache', () async {
    final pages = await Directory('${root.path}/saf-pages').create();
    final image = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/a9sAAAAASUVORK5CYII=',
    );
    await File('${pages.path}/1.png').writeAsBytes(image);
    final archive = File('${root.path}/backing-file');
    await ZipFile.compressFolderAsync(pages.path, archive.path, 4);
    for (final name in ['first.CBZ', 'second.ZIP']) {
      final safFile = _SafArchive('/saf/$name', archive);
      final comic = (await CBZ.importAll(safFile)).single;
      expect(comic.title, name.split('.').first);
      final paths = await LocalManager().getImagesForComic(comic, 1);
      final page = File(paths.single.substring('file://'.length));
      expect(await page.readAsBytes(), image);
    }
    await archive.writeAsString('invalid archive');
    await expectLater(
      CBZ.importAll(_SafArchive('/saf/broken.cbz', archive)),
      throwsA(isA<Exception>()),
    );
    expect(Directory(App.cachePath).listSync(), isEmpty);
  });

  test('imports a CBZ containing only an AVIF page and a cover', () async {
    final input = await Directory('${root.path}/avif-pages').create();
    final image = avifPageBytes();
    await File('${input.path}/001.AVIF').writeAsBytes(image);
    await File('${input.path}/cover.Avif').writeAsBytes(image);
    final archive = File('${root.path}/avif-book.cbz');
    await ZipFile.compressFolderAsync(input.path, archive.path, 4);
    final comic = (await CBZ.importAll(archive)).single;
    expect(await comic.coverFile.readAsBytes(), image);
    final pages = await LocalManager().getImagesForComic(comic, 1);
    final saved = File(pages.single.substring('file://'.length));
    expect(await saved.readAsBytes(), image);
  });

  test('CBZ preserves every page in unequal length chapters', () async {
    final folder = await Directory('${root.path}/original').create();
    final expected = <List<Uint8List>>[];
    for (var chapter = 0; chapter < 2; chapter++) {
      final chapterDirectory = await Directory(
        '${folder.path}/chapter_$chapter',
      ).create();
      final pages = <Uint8List>[];
      for (var page = 0; page < chapter + 2; page++) {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(
          ui.Color(0xff000000 | ((chapter * 3 + page + 1) * 0x223344)),
          ui.BlendMode.src,
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(3, 4);
        try {
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!.buffer.asUint8List();
          pages.add(bytes);
          await File(
            '${chapterDirectory.path}/${page + 1}.png',
          ).writeAsBytes(bytes);
        } finally {
          image.dispose();
          picture.dispose();
        }
      }
      expected.add(pages);
    }
    final comic = LocalComic(
      id: 'chapter-export',
      title: 'Chapter export fixture',
      subtitle: 'Generated fixture',
      tags: const ['test'],
      directory: folder.path,
      chapters: const ComicChapters({
        'chapter_0': 'First chapter',
        'chapter_1': 'Second chapter',
      }),
      cover: 'chapter_0/1.png',
      comicType: ComicType.local,
      downloadedChapters: const ['chapter_0', 'chapter_1'],
      createdAt: DateTime.utc(2026),
    );
    await LocalManager().add(comic);
    final exported = await overrideIO(
      () => CBZ.export(comic, '${root.path}/chapters.cbz'),
    );
    final archive = ZipDecoder().decodeBytes(await exported.readAsBytes());
    final metadata =
        jsonDecode(utf8.decode(archive.findFile('metadata.json')!.content))
            as Map<String, dynamic>;
    expect(metadata['chapters'], [
      {'title': 'First chapter', 'start': 1, 'end': 2},
      {'title': 'Second chapter', 'start': 3, 'end': 5},
    ]);
    LocalManager().remove(comic.id, comic.comicType);
    final imported = (await CBZ.importAll(exported)).single;
    expect(imported.chapters!.allChapters.values, [
      'First chapter',
      'Second chapter',
    ]);
    for (var chapter = 0; chapter < expected.length; chapter++) {
      final paths = await LocalManager().getImagesForComic(
        imported,
        chapter + 1,
      );
      expect(paths, hasLength(expected[chapter].length));
      for (var page = 0; page < paths.length; page++) {
        expect(
          await File(paths[page].substring('file://'.length)).readAsBytes(),
          expected[chapter][page],
          reason: 'chapter ${chapter + 1}, page ${page + 1}',
        );
      }
    }
    // Older exports counted chapters instead of pages in the later ranges.
    metadata['chapters'] = [
      {'title': 'First chapter', 'start': 1, 'end': 2},
      {'title': 'Second chapter', 'start': 2, 'end': 4},
    ];
    final legacyDirectory = await Directory('${root.path}/legacy').create();
    for (final entry in archive) {
      if (entry.isFile && entry.name != 'metadata.json') {
        await File(
          '${legacyDirectory.path}/${entry.name}',
        ).writeAsBytes(entry.content);
      }
    }
    await File(
      '${legacyDirectory.path}/metadata.json',
    ).writeAsString(jsonEncode(metadata));
    final legacyFile = File('${root.path}/legacy.cbz');
    await ZipFile.compressFolderAsync(legacyDirectory.path, legacyFile.path, 4);
    final legacy = (await CBZ.importAll(legacyFile)).single;
    expect(
      legacy.chapters,
      isNull,
      reason: 'Invalid ranges must use flat pages',
    );
    final legacyPages = await LocalManager().getImagesForComic(legacy, 1);
    final allExpected = expected.expand((chapter) => chapter).toList();
    expect(legacyPages, hasLength(allExpected.length));
    for (var page = 0; page < legacyPages.length; page++) {
      expect(
        await File(legacyPages[page].substring('file://'.length)).readAsBytes(),
        allExpected[page],
        reason: 'Legacy page ${page + 1} must not be lost or duplicated',
      );
    }
    expect(Directory(App.cachePath).listSync(), isEmpty);
  });
}
