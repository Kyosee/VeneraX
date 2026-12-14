import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/image_translation/model_file_download.dart';
import 'package:venera/foundation/image_translation/ort_packages.dart';
import 'package:venera/network/app_dio_io.dart';

/// Each download is an official pinned NuGet archive. Only copy named files.
Future<void> extractOrtPackage(
  OrtPackage package,
  File file,
  Directory folder,
) async {
  if (await file.length() != package.bytes ||
      (await sha256.bind(file.openRead()).first).toString() != package.sha256) {
    throw const FormatException('ONNX package verification failed');
  }
  final stream = InputFileStream(file.path);
  try {
    final archive = ZipDecoder().decodeStream(stream);
    for (final item in package.files.entries) {
      final source = archive.findFile(item.key);
      if (source == null ||
          !source.isFile ||
          source.size <= 0 ||
          p.basename(item.value) != item.value) {
        throw const FormatException('Missing ONNX package file');
      }
      final output = OutputFileStream(p.join(folder.path, item.value));
      try {
        source.writeContent(output);
      } finally {
        await output.close();
      }
    }
  } finally {
    await stream.close();
  }
}

// Keep Dio and the caller's cancellation token out of the worker closure.
Future<void> _extract(OrtPackage item, File file, Directory prepared) =>
    Isolate.run(() => extractOrtPackage(item, file, prepared));

Future<void> installOrtPackages({
  required Directory target,
  required List<OrtPackage> packages,
  required void Function(double) onProgress,
  required CancelToken cancelToken,
  Dio? client,
}) async {
  void checkCancelled() {
    if (cancelToken.isCancelled) throw cancelToken.cancelError!;
  }

  checkCancelled();
  final total = packages.fold<int>(0, (n, item) => n + item.bytes);
  var complete = 0;
  await target.parent.create(recursive: true);
  final temp = await target.parent.createTemp('install-');
  final previous = Directory(p.join(temp.path, 'previous'));
  var keepPrevious = false;
  final dio =
      client ??
      (Dio(BaseOptions(connectTimeout: const Duration(seconds: 30)))
        ..httpClientAdapter = createAppHttpClientAdapter());
  try {
    final prepared = await Directory(p.join(temp.path, 'ready')).create();
    final file = File(p.join(temp.path, 'package.nupkg'));
    for (final item in packages) {
      await downloadModelFile(
        dio: dio,
        url: item.url,
        target: file,
        cancelToken: cancelToken,
        onProgress: (bytes, _) {
          if (bytes > item.bytes) {
            throw const FormatException('Unexpected ONNX package length');
          } else {
            onProgress((complete + bytes) / total);
          }
        },
      );
      checkCancelled();
      await _extract(item, file, prepared);
      await file.delete();
      complete += item.bytes;
    }
    checkCancelled();
    // A failed or cancelled transfer never exposes a partially extracted library.
    if (target.existsSync()) {
      target.renameSync(previous.path);
      keepPrevious = true;
    }
    try {
      prepared.renameSync(target.path);
      keepPrevious = false;
    } catch (_) {
      if (keepPrevious) {
        previous.renameSync(target.path);
        keepPrevious = false;
      }
      rethrow;
    }
  } finally {
    if (client == null) dio.close(force: true);
    if (!keepPrevious) await temp.delete(recursive: true);
  }
}
