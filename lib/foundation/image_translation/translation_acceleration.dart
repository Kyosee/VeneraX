import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/image_translation/ort_backend.dart';
import 'package:venera/foundation/image_translation/ort_ffi.dart';
import 'package:venera/foundation/image_translation/ort_installer.dart';
import 'package:venera/foundation/image_translation/ort_packages.dart';

export 'ort_backend.dart';

class TranslationAccelerationReport {
  const TranslationAccelerationReport({
    required this.used,
    required this.fellBack,
  });

  final Set<TranslationBackend> used;
  final bool fellBack;
}

abstract final class TranslationAcceleration {
  static const settingKey = 'imageTranslationAcceleration';
  static final lastRun = ValueNotifier<TranslationAccelerationReport?>(null);
  static final _revision = ValueNotifier<int>(0);
  static ValueListenable<int> get revision => _revision;

  static TranslationBackend get selected {
    final value = appdata.settings[settingKey];
    for (final backend in TranslationBackend.values) {
      if (backend.name == value) return backend;
    }
    return TranslationBackend.auto;
  }

  static Future<void> select(TranslationBackend value) async {
    if (selected == value) return;
    appdata.settings[settingKey] = value.name;
    _invalidate();
    await appdata.saveData(false);
  }

  static void _invalidate() {
    _revision.value++;
    lastRun.value = null;
  }

  // Keep native code out of user data imports and synced comic backups.
  static String get packageRoot =>
      p.join(App.cachePath, 'ocr-runtime', '1.22.0');

  static Future<List<TranslationBackend>> available() {
    final root = packageRoot;
    return Isolate.run(() {
      OrtProviders.packageRoot = root;
      try {
        return OrtProviders.available();
      } finally {
        OrtProviders.releaseResources();
      }
    });
  }

  static Map<TranslationBackend, List<OrtPackage>> get _packages =>
      (Abi.current() == Abi.windowsX64 || Abi.current() == Abi.linuxX64)
      ? ortPackages[Platform.operatingSystem] ?? const {}
      : const {};

  static List<TranslationBackend> get downloads => _packages.keys.toList();

  static int downloadBytes(TranslationBackend backend) =>
      (_packages[backend] ?? const <OrtPackage>[]).fold<int>(
        0,
        (n, item) => n + item.bytes,
      );

  static bool installed(TranslationBackend backend) =>
      _packages[backend]?.every(
        (item) => item.files.values.every(
          (name) => File(
            p.join(packageRoot, backend.name.toLowerCase(), name),
          ).existsSync(),
        ),
      ) ??
      false;

  static Future<void> download(
    TranslationBackend backend, {
    required void Function(double) onProgress,
    required CancelToken cancelToken,
  }) async {
    final packages = _packages[backend];
    if (packages == null) throw UnsupportedError(backend.name);
    await installOrtPackages(
      target: Directory(p.join(packageRoot, backend.name.toLowerCase())),
      packages: packages,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    _invalidate();
  }
}
