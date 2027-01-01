import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/image_provider/avif_fallback.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/network/app_dio.dart' show ResponseBody;
import 'package:venera/network/cache.dart';
import 'package:venera/network/images.dart';

import 'fixtures/download_png.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  const sourceKey = 'stream_diagnostic_source';

  final requested = <String>[];
  late Future<Map<String, dynamic>> Function(String) configure;
  final png = downloadPng();

  String key(String image) =>
      ImageDownloader.imageCacheKey(image, sourceKey, 'cid', 'eid');

  Stream<ImageDownloadProgress> load(String image) =>
      ImageDownloader.loadComicImage(image, sourceKey, 'cid', 'eid');

  ComicSource buildSource() {
    return ComicSource(
      'Stream diagnostic',
      sourceKey,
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
      (image, cid, eid) {
        requested.add(image);
        return configure(image);
      },
      null,
      'stream_diagnostic.js',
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
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('venera_image_stream_test');
    App.dataPath = root.path;
    App.cachePath = root.path;
    CacheManager.instance = null;
    await CacheManager().ready;
    requested.clear();
    configure = (_) async => throw const HttpException('No network');
    ComicSourceManager().add(buildSource());
  });

  tearDown(() async {
    ImageDownloader.cancelAllLoadingImages();
    AvifFallbackRegistry.instance.clear();
    NetworkCacheManager().clear();
    ComicSourceManager().remove(sourceKey);
    DatabaseGateway.instance.closeManaged('${App.dataPath}/cache.db');
    CacheManager.instance = null;
    await root.delete(recursive: true);
  });

  test('a cache hit emits once and completes for every subscriber', () async {
    await CacheManager().writeCache(key('page'), png);
    final readers = [load('page').toList(), load('page').toList()];
    for (final events in await Future.wait(readers)) {
      expect(events.single.imageBytes, png);
      expect(events.single.currentBytes, png.length);
      expect(events.single.totalBytes, png.length);
    }
    expect(requested, isEmpty);
  });

  test('prefetch and a later reader both stop at the disk cache', () async {
    final tiny = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    await CacheManager().writeCache(key('tiny'), tiny);
    // Mirrors _preDownloadImage. Its stream is never listened to.
    load('tiny');
    await load('tiny').drain<void>();
    final page = ReaderImageProvider('tiny', sourceKey, 'cid', 'eid', 1);
    expect(await page.loadOriginal(), tiny);
    expect(requested, isEmpty);
  });

  test('cancelling one reader leaves another on the shared stream', () async {
    await CacheManager().writeCache(key('shared'), png);
    final sub = load('shared').listen((_) => fail('cancelled'));
    final active = load('shared').single;
    await sub.cancel();
    expect((await active).imageBytes, png);
    expect(requested, isEmpty);
  });

  test('a cancelled prefetch cannot detach its replacement', () async {
    final started = [Completer<void>(), Completer<void>()];
    final release = [Completer<void>(), Completer<void>()];
    configure = (_) async {
      final index = requested.length - 1;
      if (index < 2) {
        started[index].complete();
        await release[index].future;
      }
      throw const HttpException('No network');
    };
    final old = load('page').toList();
    await started.first.future;
    ImageDownloader.cancelAllLoadingImages();
    expect(await old, isEmpty);

    final replacement = expectLater(
      load('page'),
      emitsError(isA<HttpException>()),
    );
    await started.last.future;
    release.first.complete();
    await Future<void>.delayed(Duration.zero);
    final reader = expectLater(load('page'), emitsError(isA<HttpException>()));
    release.last.complete();
    await Future.wait([replacement, reader]);
    expect(requested, ['page', 'page']);
  });

  test('a platform bitmap can be read offline without a MIME match', () async {
    final bmp = ByteData(58)
      ..setUint16(0, 0x424d)
      ..setUint32(2, 58, Endian.little)
      ..setUint32(10, 54, Endian.little)
      ..setUint32(14, 40, Endian.little)
      ..setUint32(18, 1, Endian.little)
      ..setUint32(22, 1, Endian.little)
      ..setUint16(26, 1, Endian.little)
      ..setUint16(28, 24, Endian.little);
    for (final bytes in [
      bmp.buffer.asUint8List(),
      Uint8List.fromList([0, 0, 1, 1, 0]),
    ]) {
      await CacheManager().writeCache(key('bitmap'), bytes);
      final event = await load('bitmap').single;
      expect(event.imageBytes, bytes);
      final codec = await ui.instantiateImageCodec(event.imageBytes!);
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (1, 1));
      image.dispose();
      codec.dispose();
    }
    expect(requested, isEmpty);
  });

  for (final download in [false, true]) {
    test(
      'invalid disk bytes are evicted before fetching (download=$download)',
      () async {
        for (final bytes in [<int>[], utf8.encode('<html>bad page</html>')]) {
          await CacheManager().writeCache(key('bad'), bytes);
          final stream = download
              ? ImageDownloader.loadComicImageUnwrapped(
                  'bad',
                  sourceKey,
                  'cid',
                  'eid',
                  forDownload: true,
                )
              : load('bad');
          await expectLater(stream, emitsError(isA<HttpException>()));
          expect(await CacheManager().findCache(key('bad')), isNull);
        }
        expect(requested, ['bad', 'bad']);
      },
    );
  }

  test('expired and explicitly invalidated pages reach the source', () async {
    await CacheManager().writeCache(key('page'), png, -1);
    await expectLater(load('page'), emitsError(isA<HttpException>()));
    await CacheManager().writeCache(key('page'), png);
    expect((await load('page').single).imageBytes, png);
    await CacheManager().delete(key('page'));
    await expectLater(load('page'), emitsError(isA<HttpException>()));
    expect(requested, ['page', 'page']);
  });

  test(
    'a cached download keeps its stricter validation and skips the source',
    () async {
      await CacheManager().writeCache(key('download'), png);
      final event = await ImageDownloader.loadComicImageUnwrapped(
        'download',
        sourceKey,
        'cid',
        'eid',
        forDownload: true,
      ).single;
      expect(event.imageBytes, png);
      expect(requested, isEmpty);
    },
  );

  test(
    'a bad frame evicts the bytes actually used, including a fallback',
    () async {
      const original = 'p.avif';
      const alternate = 'p.webp';
      await CacheManager().writeCache(key(original), png);
      await CacheManager().writeCache(key(alternate), png);
      Future<void> failDecode(
        String image, {
        Completer<void>? started,
        Future<void>? release,
      }) async {
        final provider = _TestPage(original, sourceKey);
        final error = Completer<void>();
        final stream = provider.loadImage(provider, (
          buffer, {
          getTargetSize,
        }) async {
          buffer.dispose();
          started?.complete();
          await release;
          return _BadFrame();
        });
        final listener = ImageStreamListener(
          (_, _) => fail('expected a failed frame'),
          onError: (_, _) => error.complete(),
        );
        stream.addListener(listener);
        await error.future;
        stream.removeListener(listener);
        await provider.evicted.future;
        expect(await CacheManager().findCache(key(image)), isNull);
        expect(
          AvifFallbackRegistry.instance.applyFallback(original),
          alternate,
        );
        if (image == original) {
          expect(await CacheManager().findCache(key(alternate)), isNotNull);
        }
      }

      final started = Completer<void>();
      final release = Completer<void>();
      final delayed = failDecode(
        original,
        started: started,
        release: release.future,
      );
      await started.future;
      await failDecode(original);
      release.complete();
      await delayed;
      await failDecode(alternate);
      expect(requested, isEmpty);
      await expectLater(load(original), emitsError(isA<HttpException>()));
      expect(requested, [alternate]);
    },
  );

  test(
    'a shared miss fetches and modifies once, the next hit does neither',
    () async {
      final uri = Uri.parse('https://example.invalid/synthetic.png');
      var transfers = 0;
      Stream<Uint8List> body() async* {
        transfers++;
        yield png;
      }

      configure = (image) async {
        // Supply a Dio response before the HTTP adapter. No real server or source.
        NetworkCacheManager().setCache(
          NetworkCache(
            uri: uri,
            requestHeaders: const {},
            responseHeaders: const {},
            data: ResponseBody(body(), 200),
            time: DateTime.now(),
            size: png.length,
          ),
        );
        return {
          'url': uri.toString(),
          'headers': <String, dynamic>{},
          'modifyImage':
              'function modifyImage(img) { return img.copyRange(0, 0, 7, 5); }',
        };
      };
      var decodes = 0;
      final previous = ui.Image.onCreate;
      ui.Image.onCreate = (image) {
        previous?.call(image);
        decodes++;
      };
      addTearDown(() => ui.Image.onCreate = previous);

      final results = await Future.wait([
        load('page').toList(),
        load('page').toList(),
      ]);
      final bytes = results.first.last.imageBytes!;
      expect(ByteData.sublistView(bytes).getUint32(16), 7);
      expect(ByteData.sublistView(bytes).getUint32(20), 5);
      expect(results.last.last.imageBytes, bytes);
      expect((await load('page').single).imageBytes, bytes);
      expect(requested, ['page']);
      expect(transfers, 1);
      expect(decodes, 1);
    },
  );
}

class _BadFrame implements ui.Codec {
  @override
  int get frameCount => 1;
  @override
  int get repetitionCount => 0;
  @override
  Future<ui.FrameInfo> getNextFrame() async => throw StateError('bad frame');
  @override
  void dispose() {}
}

class _TestPage extends ReaderImageProvider {
  _TestPage(String url, String source) : super(url, source, 'cid', 'eid', 1);

  // A frame error reaches Flutter before asynchronous disk eviction finishes.
  final evicted = Completer<void>();

  @override
  Future<void> evictCorruptedCache([String? pageKey]) async {
    await super.evictCorruptedCache(pageKey);
    evicted.complete();
  }
}
