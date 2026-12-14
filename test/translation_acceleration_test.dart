import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/image_translation/ort_installer.dart';
import 'package:venera/foundation/image_translation/ort_packages.dart';
import 'package:venera/foundation/image_translation/translation_acceleration.dart';
import 'package:venera/foundation/image_translation/translation_types.dart';
import 'package:venera/foundation/image_translation/translation_worker.dart';

void main() {
  test(
    'preference is local to a device and unknown values default to auto',
    () {
      const key = TranslationAcceleration.settingKey;
      final original = appdata.settings[key];
      addTearDown(() => appdata.settings[key] = original);
      expect(appdata.isSyncSkipped(key), isTrue);
      expect(TranslationAcceleration.selected, TranslationBackend.auto);
      appdata.settings[key] = 'cpu';
      expect(TranslationAcceleration.selected, TranslationBackend.cpu);
      appdata.settings[key] = 'no_such_provider';
      expect(TranslationAcceleration.selected, TranslationBackend.auto);
    },
  );

  test(
    'switching modes invalidates active workers and the previous report once',
    () async {
      final temp = await Directory.systemTemp.createTemp('ort-settings-');
      final previous = App.dataPath;
      final original = TranslationAcceleration.selected;
      App.dataPath = temp.path;
      var changes = 0;
      void onChanged() => changes++;
      TranslationAcceleration.revision.addListener(onChanged);
      addTearDown(() async {
        TranslationAcceleration.revision.removeListener(onChanged);
        App.dataPath = previous;
        appdata.settings[TranslationAcceleration.settingKey] = original.name;
        await temp.delete(recursive: true);
      });
      TranslationAcceleration.lastRun.value =
          const TranslationAccelerationReport(
            used: {TranslationBackend.directML},
            fellBack: false,
          );
      await TranslationAcceleration.select(TranslationBackend.cpu);
      await TranslationAcceleration.select(TranslationBackend.cpu);
      expect(changes, 1);
      expect(TranslationAcceleration.lastRun.value, isNull);
      expect(
        await File('${temp.path}/appdata.json').readAsString(),
        contains(TranslationAcceleration.settingKey),
      );
      expect(
        await File('${temp.path}/syncdata.json').readAsString(),
        isNot(contains(TranslationAcceleration.settingKey)),
      );
    },
  );

  test('failed provider is dropped once and only CPU retries', () {
    final calls = <TranslationBackend>[];
    var disabled = false;
    int infer() => runWithOcrFallback(
      requested: TranslationBackend.cuda,
      disabled: disabled,
      onFailure: () => disabled = true,
      run: (backend) {
        calls.add(backend);
        if (backend != TranslationBackend.cpu) throw Exception('driver');
        return 42;
      },
    );
    expect(infer(), 42);
    expect(infer(), 42);
    expect(calls, [
      TranslationBackend.cuda,
      TranslationBackend.cpu,
      TranslationBackend.cpu,
    ]);
  });

  test('CPU error propagates with no second retry', () {
    var attempts = 0;
    expect(
      () => runWithOcrFallback<void>(
        requested: TranslationBackend.cpu,
        disabled: false,
        onFailure: () => fail('CPU must not retry'),
        run: (_) {
          attempts++;
          throw StateError('corrupt model');
        },
      ),
      throwsStateError,
    );
    expect(attempts, 1);
  });

  test('automatic mode needs matching nonempty boxes and a measurable win', () {
    bool choose(List<IntRect> boxes, int time) => preferDetectorTrial(
      [IntRect(0, 1, 2, 3)],
      boxes,
      cpuMicros: 100,
      trialMicros: time,
    );
    expect(choose([IntRect(0, 1, 2, 3)], 80), isTrue);
    expect(choose([IntRect(0, 1, 2, 3)], 99), isFalse);
    expect(choose([IntRect(0, 1, 2, 4)], 60), isFalse);
    expect(choose([], 60), isFalse);
    expect(
      preferDetectorTrial([], [], cpuMicros: 99, trialMicros: 30),
      isFalse,
    );
  });

  group('optional native downloads', () {
    late Directory root, target;
    late File old;
    late Dio client;
    late List<int> data;
    late CancelToken cancel;
    late OrtPackage package;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('ort-download-');
      target = await Directory('${root.path}/directml').create();
      old = File('${target.path}/library.dll')..writeAsStringSync('previous');
      final zip = Archive()
        ..addFile(ArchiveFile.bytes('win/a.dll', [2, 3, 4]))
        ..addFile(ArchiveFile.bytes('ignore.dll', [5, 6]));
      data = ZipEncoder().encode(zip);
      package = OrtPackage(
        url: 'https://example.invalid/bin',
        bytes: data.length,
        sha256: sha256.convert(data).toString(),
        files: const {'win/a.dll': 'library.dll'},
      );
      cancel = CancelToken();
      client = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              handler.resolve(
                Response(
                  data: ResponseBody.fromBytes(
                    data,
                    200,
                    headers: {
                      'content-length': ['${data.length}'],
                    },
                  ),
                  statusCode: 200,
                  requestOptions: request,
                ),
              );
            },
          ),
        );
    });
    tearDown(() async {
      client.close(force: true);
      await root.delete(recursive: true);
    });

    Future<void> install({bool abort = false}) => installOrtPackages(
      target: target,
      packages: [package],
      cancelToken: cancel,
      client: client,
      onProgress: (progress) {
        if (abort) cancel.cancel();
      },
    );

    test('only allowlisted files are extracted after verification', () async {
      await install();
      expect(await old.readAsBytes(), [2, 3, 4]);
      expect(target.listSync(), hasLength(1));
      expect(root.listSync(), hasLength(1));
    });

    test('tampered archive leaves the installed runtime untouched', () async {
      data[0] ^= 1;
      await expectLater(install(), throwsFormatException);
      expect(await old.readAsString(), 'previous');
      expect(root.listSync(), hasLength(1));
    });

    test('cancellation discards unfinished downloads', () async {
      await expectLater(install(abort: true), throwsA(isA<DioException>()));
      expect(await old.readAsString(), 'previous');
      expect(root.listSync(), hasLength(1));
    });

    test(
      'oversized response is an error and not a user cancellation',
      () async {
        data = [...data, 0];
        await expectLater(install(), throwsFormatException);
        expect(cancel.isCancelled, isFalse);
        expect(await old.readAsString(), 'previous');
      },
    );
  });
}
