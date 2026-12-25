import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_cover_store.dart';
import 'package:venera/foundation/comic_details_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/home_layout.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/webdav_library_store.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/home_page.dart';
import 'package:venera/utils/io.dart' show FileSelectResult;
import 'package:venera/utils/translations.dart';

const _first = Color(0xffd52b35);
const _last = Color(0xff3567dc);
const _custom = Color(0xff29874e);
const _placeholder = Color(0xffffbd36);
const _section = Colors.white;

Finder _tile(String id, {String? section}) {
  final tiles = find.byWidgetPredicate(
    (widget) => widget is SimpleComicTile && widget.comic.id == id,
  );
  return section == null
      ? tiles
      : find.descendant(of: find.byKey(ValueKey(section)), matching: tiles);
}

Future<ui.Image> _solidImage(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(16, 24);
  } finally {
    picture.dispose();
  }
}

Future<void> _writePng(File file, Color color) async {
  final image = await _solidImage(color);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  } finally {
    image.dispose();
  }
}

// Decode the real local file before mounting or updating the row. The widget
// test clock does not drive file reads or native image decoding.
Future<void> _load(ImageProvider provider) async {
  final stream = provider.resolve(ImageConfiguration.empty);
  final ready = Completer<void>();
  final listener = ImageStreamListener((image, _) {
    image.dispose();
    ready.complete();
  }, onError: ready.completeError);
  stream.addListener(listener);
  try {
    await ready.future.timeout(const Duration(seconds: 5));
  } finally {
    stream.removeListener(listener);
  }
}

Future<void> _checkCover(
  WidgetTester tester,
  GlobalKey frame,
  String id,
  Color fill, {
  bool errorIcon = false,
  String? section,
}) async {
  final rect = tester.getRect(_tile(id, section: section));
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(frame),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      Color pixel(Offset point) {
        final i = 4 * (point.dy.floor() * image.width + point.dx.floor());
        return Color.fromARGB(
          bytes.getUint8(i + 3),
          bytes.getUint8(i),
          bytes.getUint8(i + 1),
          bytes.getUint8(i + 2),
        );
      }

      final inside = rect.deflate(1.5);
      for (final corner in [
        inside.topLeft,
        inside.topRight,
        inside.bottomLeft,
        inside.bottomRight,
      ]) {
        expect(pixel(corner), _section, reason: '$id corner $corner');
      }
      if (!errorIcon) expect(pixel(rect.center), fill, reason: '$id center');
      expect(pixel(inside.centerLeft), fill, reason: '$id left edge');
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  final originalDataPath = App.dataPath;
  final images = PaintingBinding.instance.imageCache;

  setUpAll(() async {
    root = Directory.systemTemp.createTempSync('home-collection-corners-');
    App.dataPath = root.path;
    await appdata.init();
    await AppTranslation.init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await HistoryManager().init();
    await ReadLaterManager().init();
    await LocalFavoritesManager().init();
    final platform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await LocalManager().init();
    } finally {
      debugDefaultTargetPlatformOverride = platform;
    }
    for (final (name, color) in [
      ('first', _first),
      ('last', _last),
      ('custom', _custom),
    ]) {
      await _writePng(File('${root.path}/$name.png'), color);
      if (name == 'custom') continue;
      await LocalManager().add(
        LocalComic(
          id: name,
          title: name,
          subtitle: '',
          tags: const [],
          directory: root.path,
          cover: '$name.png',
          comicType: ComicType.local,
          chapters: null,
          downloadedChapters: const [],
          createdAt: DateTime.utc(2026),
        ),
      );
    }
  });

  tearDownAll(() async {
    await appdata.saveData(false);
    ComicDetailsCache().close();
    LocalManager().close();
    LocalFavoritesManager().close();
    ReadLaterManager().close();
    HistoryManager().close();
    JsEngine().dispose();
    App.mainNavigatorKey = null;
    App.dataPath = originalDataPath;
    root.deleteSync(recursive: true);
  });

  setUp(() {
    images.clear();
    images.clearLiveImages();
    for (final entry in HistoryManager().getAll()) {
      HistoryManager().remove(entry.id, entry.type);
    }
    appdata.settings['language'] = 'en-US';
    appdata.settings['holidayEffects'] = false;
    appdata.settings[ComicCollectionStore.settingsKey] = [];
    appdata.settings['homeSections'] = [
      for (final section in kHomeSections)
        {
          'id': section.id,
          'visible': ['history', 'collections'].contains(section.id),
        },
    ];
  });

  CollectionMember member(String name) => CollectionMember(
    sourceKey: 'local',
    comicId: name,
    cachedTitle: name,
    cachedCover:
        'file://${LocalManager().find(name, ComicType.local)!.coverFile.path}',
  );

  Future<void> warmCover(WidgetTester tester, String id) async {
    final collection = ComicCollectionStore.find(id)!;
    final url = collection.displayCover;
    if (url.isEmpty) return;
    await tester.runAsync(
      () => _load(
        CachedImageProvider(url, sourceKey: collection.sourceKey, cid: id),
      ),
    );
  }

  Future<GlobalKey> openHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final frame = GlobalKey();
    App.mainNavigatorKey = App.rootNavigatorKey;
    await tester.pumpWidget(
      RepaintBoundary(
        key: frame,
        child: MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          theme: ThemeData(
            colorScheme: const ColorScheme.light(
              surfaceContainerLow: _section,
              secondaryContainer: _placeholder,
              shadow: Colors.transparent,
            ),
          ),
          home: const Scaffold(body: HomePage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return frame;
  }

  testWidgets('no collections hides the home row', (tester) async {
    await openHome(tester);
    expect(find.text('Collections'), findsNothing);
    expect(find.byType(SimpleComicTile), findsNothing);
  });

  for (final count in [1, 2, 5]) {
    for (final mode in CollectionDisplayMode.values) {
      testWidgets('$count home collections, ${mode.name} cover choices', (
        tester,
      ) async {
        final collections = await tester.runAsync(() async {
          final rows = List.generate(
            count,
            (i) =>
                ComicCollectionStore.create(name: 'Row $i', displayMode: mode),
          );
          if (count > 1) {
            ComicCollectionStore.update(
              rows.take(4).last.id,
              members: [member('last')],
            );
          }
          await appdata.saveData(false);
          return rows;
        });
        final first = collections!.first;
        if (count > 1) await warmCover(tester, collections.take(4).last.id);
        final frame = await openHome(tester);
        expect(find.text('Collections'), findsOneWidget);
        expect(find.text('$count'), findsWidgets);
        for (final members in [
          <CollectionMember>[],
          [member('first')],
          [
            CollectionMember(sourceKey: 'local', comicId: 'uncached'),
            member('first'),
            member('last'),
          ],
        ]) {
          await tester.runAsync(() async {
            ComicCollectionStore.update(
              first.id,
              members: members,
              customCover: '',
            );
            await appdata.saveData(false);
          });
          await warmCover(tester, first.id);
          await tester.pumpAndSettle();
          final fallback = members.isEmpty ? _placeholder : _first;
          await _checkCover(tester, frame, first.id, fallback);

          if (members.isNotEmpty) {
            await tester.runAsync(
              () => ComicCoverStore.setMemberCover(first, members.last),
            );
            await warmCover(tester, first.id);
            await tester.pumpAndSettle();
            await _checkCover(
              tester,
              frame,
              first.id,
              members.length == 1 ? _first : _last,
            );
          }
          await tester.runAsync(
            () => ComicCoverStore.setFile(
              first.sourceKey,
              first.id,
              FileSelectResult('${root.path}/custom.png'),
            ),
          );
          await warmCover(tester, first.id);
          await tester.pumpAndSettle();
          await _checkCover(tester, frame, first.id, _custom);

          await tester.runAsync(() async {
            ComicCollectionStore.update(first.id, customCover: '');
            await appdata.saveData(false);
          });
          await tester.pumpAndSettle();
          await _checkCover(tester, frame, first.id, fallback);
        }
        if (count > 1) {
          final lastShown = collections.take(4).last;
          await tester.drag(_tile(first.id), const Offset(-300, 0));
          await tester.pumpAndSettle();
          await _checkCover(tester, frame, lastShown.id, _last);
          await tester.drag(_tile(lastShown.id), const Offset(300, 0));
          await tester.pumpAndSettle();
          await _checkCover(tester, frame, first.id, _first);
          if (count > 4) expect(_tile(collections.last.id), findsNothing);
        }
      });
    }
  }

  testWidgets('Local and Collections keep their entries without previews', (
    tester,
  ) async {
    await tester.runAsync(() async {
      ComicCollectionStore.create(name: 'Test collection');
      await appdata.saveData(false);
    });
    appdata.settings['homeSections'] = [
      for (final section in kHomeSections)
        {
          'id': section.id,
          'visible': ['local', 'collections'].contains(section.id),
          'showThumbnails': false,
        },
    ];
    await openHome(tester);
    expect(find.byType(SimpleComicTile), findsNothing);
    expect(find.text('Local'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.byTooltip('Import'), findsOneWidget);
    expect(find.text('Collections'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'late and failed covers in a mixed-source collection keep rounded corners',
    (tester) async {
      final online = CollectionMember(sourceKey: 'online', comicId: 'shared');
      final webdav = CollectionMember(
        sourceKey: '${WebdavLibraryStore.sourceKeyPrefix}library',
        comicId: 'shared',
      );
      final collection = (await tester.runAsync(() async {
        final row = ComicCollectionStore.create(
          members: [online, webdav, member('last')],
        );
        await appdata.saveData(false);
        return row;
      }))!;
      await warmCover(tester, collection.id);
      final frame = await openHome(tester);
      await _checkCover(tester, frame, collection.id, _last);
      expect(
        ComicCollectionStore.find(collection.id)!.coverOwner!.sourceKey,
        'local',
      );

      // Control network completion so the home row paints each intermediate state.
      for (final (remote, succeeds) in [
        (online, false),
        (online, true),
        (webdav, true),
      ]) {
        final url = 'https://example.invalid/${remote.sourceKey}/$succeeds.png';
        final color = remote == webdav ? _custom : _first;
        final pending = Completer<ImageInfo>();
        images.putIfAbsent(
          CachedImageProvider(
            url,
            sourceKey: collection.sourceKey,
            cid: collection.id,
          ),
          () => OneFrameImageStreamCompleter(pending.future),
        );
        await tester.runAsync(() async {
          ComicCollectionStore.cacheMemberInfo(
            collection.id,
            remote.sourceKey,
            remote.comicId,
            cover: url,
          );
          await appdata.saveData(false);
          if (remote == webdav) {
            final current = ComicCollectionStore.find(collection.id)!;
            final selected = current.members.singleWhere(
              (member) => member.sourceKey == webdav.sourceKey,
            );
            await ComicCoverStore.setMemberCover(current, selected);
          }
        });
        final current = ComicCollectionStore.find(collection.id)!;
        expect(current.coverOwner!.sourceKey, remote.sourceKey);
        expect(current.displayCover, url);
        await tester.pumpAndSettle();
        await _checkCover(tester, frame, collection.id, _placeholder);
        if (succeeds) {
          pending.complete(
            ImageInfo(
              image: (await tester.runAsync(() => _solidImage(color)))!,
            ),
          );
        } else {
          pending.completeError(StateError('offline'));
        }
        await tester.pumpAndSettle();
        expect(
          find.byIcon(Icons.error),
          succeeds ? findsNothing : findsOneWidget,
        );
        await _checkCover(
          tester,
          frame,
          collection.id,
          succeeds ? color : _placeholder,
          errorIcon: !succeeds,
        );
      }
    },
  );

  testWidgets(
    'changing a collection cover clips the image inside its fade in both rows',
    (tester) async {
      final collection = (await tester.runAsync(() async {
        final row = ComicCollectionStore.create(
          name: 'Collection',
          members: [member('first'), member('last')],
        );
        ComicSourceManager().refreshCollectionSources();
        HistoryManager().addHistory(
          History.fromMap({
            'id': row.id,
            'type': ComicType.fromKey(row.sourceKey).value,
            'title': row.displayName,
            'cover': '',
            'time': DateTime.now().millisecondsSinceEpoch,
            'ep': 1,
            'page': 2,
          }),
        );
        await appdata.saveData(false);
        return row;
      }))!;
      final id = collection.id;
      const sections = ['collections', 'history'];
      await warmCover(tester, collection.id);
      final frame = await openHome(tester);
      for (final section in sections) {
        await _checkCover(tester, frame, id, _first, section: section);
      }
      await tester.runAsync(() async {
        await ComicCoverStore.setMemberCover(
          collection,
          collection.members.last,
        );
        ComicCollectionStore.update(
          id,
          displayMode: CollectionDisplayMode.tabs,
        );
        ComicSourceManager().refreshCollectionSources();
        await appdata.saveData(false);
      });
      await warmCover(tester, id);
      await tester.pumpAndSettle();
      for (final section in sections) {
        await _checkCover(tester, frame, id, _last, section: section);
        final fade = find.descendant(
          of: _tile(id, section: section),
          matching: find.byType(FadeTransition),
        );
        final clip = find.descendant(
          of: fade,
          matching: find.byType(ClipRRect),
        );
        expect(clip, findsOneWidget);
        expect(
          tester.widget<ClipRRect>(clip).borderRadius,
          BorderRadius.circular(8),
        );
        expect(
          find.descendant(of: clip, matching: find.byType(RawImage)),
          findsOneWidget,
        );
      }
      for (final section in sections) {
        await tester.tap(_tile(id, section: section));
        await tester.pumpAndSettle();
        expect(tester.widget<ComicPage>(find.byType(ComicPage)).id, id);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        for (final row in sections) {
          await _checkCover(tester, frame, id, _last, section: row);
        }
      }
      expect(
        HistoryManager()
            .find(id, ComicType.fromKey(collection.sourceKey))!
            .page,
        2,
      );
    },
  );
}
