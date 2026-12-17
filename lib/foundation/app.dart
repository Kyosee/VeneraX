import 'dart:ui';

import 'package:flutter/foundation.dart'
    show kIsWeb, TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:venera/foundation/download_network_guard.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/read_later.dart';

import 'appdata.dart';
import 'domain_database.dart';
import 'favorites.dart';
import 'local.dart';
import 'portable_storage.dart';

export "widget_utils.dart";
export "context.dart";

class _App {
  String _version = "0.0.0";

  String get version => _version;

  bool get isWeb => kIsWeb;

  bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  // Compare the name so the upstream Flutter SDK can compile this code too.
  bool get isOhos => !kIsWeb && defaultTargetPlatform.name == 'ohos';

  bool get isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  bool get isLinux => !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  bool get isMacOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  bool get isDesktop => !kIsWeb && (isWindows || isLinux || isMacOS);

  bool get isMobile => !kIsWeb && (isAndroid || isIOS || isOhos);

  // Whether the app has been initialized.
  // If current Isolate is main Isolate, this value is always true.
  bool isInitialized = false;

  /// A short system-scheduled worker must not start unrelated sync or downloads.
  bool isBackgroundTask = false;

  void initBackgroundTask(String files, String cache, String appVersion) {
    dataPath = files;
    cachePath = cache;
    _version = appVersion;
    isBackgroundTask = true;
    isInitialized = true;
  }

  Locale get locale {
    Locale deviceLocale = PlatformDispatcher.instance.locale;
    if (deviceLocale.languageCode == "zh" &&
        deviceLocale.scriptCode == "Hant") {
      deviceLocale = const Locale("zh", "TW");
    }
    if (appdata.settings['language'] != 'system') {
      return Locale(
        appdata.settings['language'].split('-')[0],
        appdata.settings['language'].split('-')[1],
      );
    }
    return deviceLocale;
  }

  String dataPath = '/venera/data';
  String cachePath = '/venera/cache';
  PortableStorage? portableStorage;
  String? externalStoragePath;

  final rootNavigatorKey = GlobalKey<NavigatorState>();

  final rootRouteObserver = RouteObserver<PageRoute<dynamic>>();

  GlobalKey<NavigatorState>? mainNavigatorKey;

  BuildContext get rootContext => rootNavigatorKey.currentContext!;

  final Appdata data = appdata;

  final HistoryManager history = HistoryManager();

  final ReadLaterManager readLater = ReadLaterManager();

  final LocalFavoritesManager favorites = LocalFavoritesManager();

  final LocalManager local = LocalManager();

  final DomainDatabase domain = DomainDatabase();

  void rootPop() {
    rootNavigatorKey.currentState?.maybePop();
  }

  /// Desktop Esc and mouse back. [NavigatorState.maybePop] lets a page's
  /// PopScope or nested navigator step back one level instead of closing it.
  void pop() {
    if (rootNavigatorKey.currentState?.canPop() ?? false) {
      rootNavigatorKey.currentState?.maybePop();
    } else if (mainNavigatorKey?.currentState?.canPop() ?? false) {
      mainNavigatorKey?.currentState?.maybePop();
    }
  }

  Future<void> init() async {
    if (portableStorage == null) {
      cachePath = (await getApplicationCacheDirectory()).path;
      dataPath = (await getApplicationSupportDirectory()).path;
    }
    if (isOhos) {
      final failures = await const MethodChannel(
        'venera/method_channel',
      ).invokeMethod<int>('restoreDirectories');
      if ((failures ?? 0) > 0) {
        Log.warning(
          'IO',
          '$failures saved directory permission(s) could not be restored.',
        );
      }
    }
    if (isAndroid) {
      externalStoragePath = (await getExternalStorageDirectory())!.path;
    }
    try {
      final info = await PackageInfo.fromPlatform();
      _version = info.version;
    } catch (_) {}
    isInitialized = true;
  }

  Future<void> initComponents() async {
    final futures = <Future<void>>[
      data.init(),
      history.init(),
      readLater.init(),
      favorites.init(),
      domain.init(dataPath),
      local.init(),
      TranslationStore().init(),
    ];
    // One store failing must not abort its siblings: an unguarded Future.wait
    // rejected on the first error and left every later store uninitialized —
    // the "init failed but the app carried on" startup chain.
    await Future.wait(
      futures.map((future) async {
        try {
          await future;
        } catch (e, s) {
          Log.error("init", "$e\n$s");
        }
      }),
    );
    // Begin watching connectivity so "WiFi only" downloads pause on metered
    // networks. No-op while the setting is off (#15).
    DownloadNetworkGuard.instance.start();
  }

  Function? _forceRebuildHandler;

  void registerForceRebuild(Function handler) {
    _forceRebuildHandler = handler;
  }

  void forceRebuild() {
    _forceRebuildHandler?.call();
  }
}

// ignore: non_constant_identifier_names
final App = _App();
