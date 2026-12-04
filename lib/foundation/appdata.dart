import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_cover_store.dart';
import 'package:venera/foundation/follow_update_scope.dart';
import 'package:venera/foundation/image_translation/llm_translator.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/source_platform.dart';
import 'package:venera/foundation/tv_platform.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/init.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/sync_skip.dart';

class Appdata with Init, ChangeNotifier {
  Appdata._create();

  final Settings settings = Settings._create();

  var searchHistory = <String>[];

  bool _isSavingData = false;
  static const pendingCoversKey = 'webdavCustomCoversSkipped';

  Future<void> saveData([bool sync = true]) async {
    final skippedCovers = isSyncSkipped(ComicCoverStore.settingsKey);
    while (_isSavingData) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    _isSavingData = true;
    try {
      var futures = <Future>[];
      var json = toJson();
      var data = jsonEncode(json);
      // Atomic replace: a kill mid-write used to truncate appdata.json, and
      // the load path resets a corrupt file — silently wiping every setting
      // (WebDAV credentials, dataVersion, ...) on the next launch.
      if (App.isBackgroundTask) {
        writeStringAtomicSync(FilePath.join(App.dataPath, 'appdata.json'), data);
      } else {
        futures.add(
          writeStringAtomic(FilePath.join(App.dataPath, 'appdata.json'), data),
        );
      }

      var disableSyncFields = json["settings"]["disableSyncFields"] as String;
      var json4sync = jsonDecode(data);
      var disabledFields = syncDisabledFields(splitField(disableSyncFields));
      for (var field in disabledFields) {
        json4sync["settings"].remove(field);
      }
      if (disabledFields.contains(searchHistoryField)) {
        json4sync.remove('searchHistory');
      }
      var data4sync = jsonEncode(json4sync);
      if (App.isBackgroundTask) {
        writeStringAtomicSync(FilePath.join(App.dataPath, 'syncdata.json'), data4sync);
      } else {
        futures.add(
          writeStringAtomic(FilePath.join(App.dataPath, 'syncdata.json'), data4sync),
        );
        await Future.wait(futures);
      }
    } finally {
      _isSavingData = false;
    }
    if (skippedCovers && implicitData[pendingCoversKey] != true) {
      implicitData[pendingCoversKey] = true;
      await writeImplicitData();
    }
    // Collection settings can change in place without invoking Settings.[]=.
    notifyListeners();
    if (sync) {
      // Funnel through the auto-upload gate: honors the user's auto-sync
      // toggle (a configured-but-disabled device must NOT upload on every
      // settings change), debounces bursts, and stays silent while a backup
      // is being applied (echo suppression).
      DataSync().requestAutoUpload();
    }
  }

  void addSearchHistory(String keyword) {
    if (searchHistory.contains(keyword)) {
      searchHistory.remove(keyword);
    }
    searchHistory.insert(0, keyword);
    if (searchHistory.length > 50) {
      searchHistory.removeLast();
    }
    saveData();
  }

  void removeSearchHistory(String keyword) {
    searchHistory.remove(keyword);
    saveData();
  }

  void clearSearchHistory() {
    searchHistory.clear();
    saveData();
  }

  Map<String, dynamic> toJson() {
    return {'settings': settings._data, 'searchHistory': searchHistory};
  }

  static const sourceTypeRegistryKey = 'sourceTypeRegistry';

  /// Implicit-data keys adopted from a backup that embeds an `implicitData`
  /// map inside its appdata.json (foreign/older archives; our own exports
  /// don't produce one). Follow-update task records are deliberately NOT
  /// here: they are this device's own run history/breakpoints, and importing
  /// another device's copy showed foreign task counts (#106 confusion class).
  static const syncImplicitDataKeys = [sourceTypeRegistryKey];

  List<String> splitField(String merged) {
    return merged
        .split(',')
        .map((field) => field.trim())
        .where((field) => field.isNotEmpty)
        .toList();
  }

  /// Following fields are related to device-specific data and should not be synced.
  static const _disableSync = [
    "proxy",
    "authorizationRequired",
    // App-lock method and credential are device-local security state: an
    // e-reader with a PIN must not push it to (or receive it from) a phone
    // using biometrics.
    "appLockType",
    "appLockCredential",
    "batteryOptimizationPrompted",
    "customImageProcessing",
    "comicCacheDirectory",
    "imageTranslationScripts",
    "webdav",
    "disableSyncFields",
    "deviceId",
    "followUpdatesFolder",
    // Which favorite folders this device follows. Folder sets differ between
    // devices, and tracking a folder is a per-device choice — same policy as
    // the legacy single-folder key above. The re-check interval is a plain
    // preference and does sync.
    "followUpdatesFolders",
    "followUpdatesAllFolders",
    "followUpdatesFoldersMigrated",
    // Whether this device participates in local-comic-library sync is a
    // per-device choice, same policy as the image-pack toggle below: a
    // low-memory device can opt out of receiving (and sending) the local
    // manifest and just read/download online instead (#145).
    "syncLocalComics",
    "syncLocalComicImages",
    // Launcher icon is a per-device choice: the alias enabled on this device's
    // system must not propagate to (or be overwritten by) another device.
    "appLauncherIcon",
    // Per-source offering provenance is device-local: libraryIds and
    // updateLibraryId are rebuilt from the library list on every update check,
    // and syncing the map whole-blob would let one device's copy overwrite
    // another's records. The install origin inside it — which library a source
    // updates through, the one part the user actually chose — is mirrored into
    // `comicSourceOrigins`, which does sync and merges per key
    // (ComicSourceLibraryManager.adoptSyncedOrigins). The library list itself
    // (comicSourceLibraries) syncs too.
    "comicSourceProvenance",
    // Night mode's on/off state is device-local runtime state, not a portable
    // preference (#125). When "follow system dark mode" is on it's purely
    // derived from THIS device's current system brightness; backing it up at
    // night on device A and restoring it in the morning on device B forced B
    // into night mode with no way out but toggling the switch. The follow-
    // system toggle and the color/intensity preferences still sync.
    "readerNightMode",
    // Verbose network logging is a per-device diagnostic switch, turned on to
    // capture a trace on the device that misbehaves. Syncing it would carry the
    // battery cost to every other device.
    "verboseNetworkLog",
    // Whether page transitions follow the back gesture depends on what the
    // device's own system animations look like, so it stays with the device
    // (#194) rather than travelling from one phone to a tablet or desktop.
    "enablePredictiveBack",
    // E-ink refresh is tuned to this device's panel; a phone or desktop
    // receiving it would flash on every page turn.
    "einkFullRefresh",
    "einkRefreshColor",
    "einkRefreshInterval",
    "einkRefreshDuration",
    "einkRipplePageTurn",
    "einkRippleSpeed",
    // Throughput presets and their raw values are device-local. A desktop's
    // custom concurrency must never replace a phone's memory-safe tuning.
    "imageTranslationPerformancePreset",
    "imageTranslationPreBatchPages",
    "imageTranslationOcrWorkers",
    "imageTranslationImageConcurrency",
    "imageTranslationLlmConcurrency",
    // Installed model files and their performance costs are device-specific.
    "imageTranslationBubbleEnhancement",
    "imageTranslationStrokeEnhancement",
    // Shortcuts follow the machine: modifiers differ between macOS and the
    // rest, and a global hotkey free on one PC may be taken on another.
    "keyboardShortcuts",
  ];

  /// A TV is read with a remote on a big screen, so it keeps its own reading
  /// setup and cache budget instead of trading them with phones.
  static const _tvDeviceLocal = [
    "readerMode",
    "adaptiveReading",
    "autoPageTurningInterval",
    "autoPageTurningMode",
    "autoScrollSpeed",
    "cacheSize",
    "tvLayoutMode",
    "tvFitWidth",
    "tvPreloadCount",
    "tvThemeMode",
    "tvAutoNextChapter",
  ];

  /// [customFields] are the user's `disableSyncFields` entries; category
  /// tokens expand to every key they cover (see [SyncSkipSelection]).
  @visibleForTesting
  static Set<String> syncDisabledFields(Iterable<String> customFields) => {
    ..._disableSync,
    if (isTvApp) ..._tvDeviceLocal,
    ...SyncSkipSelection.fromEntries(customFields).skippedFields,
  };

  /// Whether this device keeps [field] out of WebDAV sync.
  bool isSyncSkipped(String field) => syncDisabledFields(
    splitField(settings["disableSyncFields"] as String),
  ).contains(field);

  /// Sync data from another device.
  ///
  /// This is the "apply remote data locally" path (download / import), so it
  /// must NOT trigger an upload afterwards — doing so would push the
  /// just-downloaded (and possibly stale) data straight back to the server.
  /// Hence the final [saveData] is called with `sync: false`.
  void syncData(Map<String, dynamic> data) {
    final disabledFields = syncDisabledFields(
      splitField(settings["disableSyncFields"] as String),
    );
    if (data['settings'] is Map) {
      var settings = data['settings'] as Map<String, dynamic>;

      int localDataVersion = _asVersion(this.settings['dataVersion']);

      for (var key in settings.keys) {
        if (!disabledFields.contains(key)) {
          this.settings[key] = settings[key];
        }
      }

      // Never let an imported/older backup pull the local version backwards
      // (a restore writing a lower dataVersion would make this device look
      // "behind" and get overwritten by stale remote data on the next sync),
      // and never adopt an implausibly huge foreign version (e.g. a
      // milliseconds timestamp) that would permanently inflate the whole
      // fleet's version lineage. Both rules live in mergeIncomingDataVersion.
      int incomingDataVersion = _asVersion(settings['dataVersion']);
      this.settings['dataVersion'] = mergeIncomingDataVersion(
        localDataVersion,
        incomingDataVersion,
      );
    }
    // Absent when the sender skips it; like a skipped setting, that must
    // leave this device's copy alone rather than clear it.
    if (!disabledFields.contains(searchHistoryField) &&
        data['searchHistory'] is List) {
      searchHistory = List.from(data['searchHistory']);
    }
    var implicitDataChanged = false;
    final syncedImplicitData = data['implicitData'];
    if (syncedImplicitData is Map) {
      for (final key in syncImplicitDataKeys) {
        if (syncedImplicitData.containsKey(key)) {
          implicitData[key] = syncedImplicitData[key];
          implicitDataChanged = true;
        }
      }
    }
    if (implicitDataChanged) {
      writeImplicitData();
    }
    saveData(false);
  }

  static int _asVersion(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  var implicitData = <String, dynamic>{};

  /// Loads the learned `legacyIntType -> sourceKey` registry into the resolver
  /// and wires the persistence hook so future learned mappings are saved. The
  /// registry lives in [implicitData] (per-device, synced with backups), which
  /// replaces the old hardcoded source-key table.
  void _initSourceTypeRegistry() {
    final stored = implicitData[sourceTypeRegistryKey];
    if (stored is Map) {
      final restored = <int, String>{};
      for (final entry in stored.entries) {
        final intKey = int.tryParse(entry.key.toString());
        final sourceKey = entry.value?.toString();
        if (intKey != null && sourceKey != null && sourceKey.isNotEmpty) {
          restored[intKey] = sourceKey;
        }
      }
      // Restore without triggering the persistence hook (not yet attached).
      SourcePlatformResolver.registerLegacyIntSourceKeys(restored);
    }
    SourcePlatformResolver.onLegacyKeyLearned = (legacyIntType, sourceKey) {
      final registry = (implicitData[sourceTypeRegistryKey] as Map?) ?? {};
      final stringKey = legacyIntType.toString();
      if (registry[stringKey] == sourceKey) {
        return;
      }
      registry[stringKey] = sourceKey;
      implicitData[sourceTypeRegistryKey] = registry;
      writeImplicitData();
    };
  }

  Future<void> writeImplicitData() async {
    if (App.isBackgroundTask) {
      writeStringAtomicSync(
        FilePath.join(App.dataPath, 'implicitData.json'), jsonEncode(implicitData),
      );
      return;
    }
    while (_isSavingData) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    _isSavingData = true;
    try {
      // Atomic replace — same rationale as [saveData]: implicitData.json
      // carries task histories/breakpoints and the completed-initial-sync
      // flag; a truncated file is reset wholesale on the next launch.
      await writeStringAtomic(
        FilePath.join(App.dataPath, 'implicitData.json'),
        jsonEncode(implicitData),
      );
    } finally {
      _isSavingData = false;
    }
  }

  @override
  Future<void> doInit() async {
    var dataPath = App.dataPath;
    var file = File(FilePath.join(dataPath, 'appdata.json'));
    if (!await file.exists()) {
      return;
    }
    try {
      var json = jsonDecode(await file.readAsString());
      for (var key in (json['settings'] as Map<String, dynamic>).keys) {
        if (json['settings'][key] != null) {
          settings[key] = json['settings'][key];
        }
      }
      var loadedSettings = json['settings'] as Map<String, dynamic>;
      if (!loadedSettings.containsKey('imageTranslationPerformancePreset')) {
        var usedOldDefaults =
            settings['imageTranslationPreBatchPages'] == 1 &&
            settings['imageTranslationOcrWorkers'] == 0 &&
            settings['imageTranslationImageConcurrency'] == 3 &&
            settings['imageTranslationLlmConcurrency'] == 2;
        settings['imageTranslationPerformancePreset'] = usedOldDefaults
            ? 'balanced'
            : 'custom';
      }
      searchHistory = List.from(json['searchHistory']);
      if (!App.isBackgroundTask) await ComicCoverStore.pruneUnusedAtStartup(loadedSettings);
    } catch (e) {
      Log.error("Appdata", "Failed to load appdata", e);
      Log.info("Appdata", "Resetting appdata");
      file.deleteIgnoreError();
    }
    try {
      var implicitDataFile = File(FilePath.join(dataPath, 'implicitData.json'));
      if (await implicitDataFile.exists()) {
        implicitData = jsonDecode(await implicitDataFile.readAsString());
      }
    } catch (e) {
      Log.error("Appdata", "Failed to load implicit data", e);
      Log.info("Appdata", "Resetting implicit data");
      var implicitDataFile = File(FilePath.join(dataPath, 'implicitData.json'));
      implicitDataFile.deleteIgnoreError();
    }
    if ((settings["deviceId"] as String).isEmpty) {
      settings._data["deviceId"] = const Uuid().v4();
      await saveData(false);
    }
    _initSourceTypeRegistry();
    LlmProviderStore.migrateLegacyIfNeeded();
    FollowUpdateScope.migrateLegacyIfNeeded();
    // The 'ai' erase mode was removed; coerce any persisted value back to the
    // default so the settings dropdown doesn't show a blank (unmatched) option.
    if (settings['imageTranslationInpaintMode'] == 'ai') {
      settings['imageTranslationInpaintMode'] = 'smart';
    }
    // Log cannot read settings directly (it is imported by this file), so push
    // the restored value over to it.
    Log.syncVerboseNetwork(settings['verboseNetworkLog'] == true);
  }
}

final appdata = Appdata._create();

class Settings with ChangeNotifier {
  Settings._create();

  final _data = <String, dynamic>{
    'comicDisplayMode': 'detailed', // detailed, brief
    'comicTileScale': 1.00, // 0.75-1.25
    'color': 'system', // red, pink, purple, green, orange, blue
    'theme_mode': 'system', // light, dark, system
    'holidayEffects': true,
    'dismissedHoliday': '',
    'newFavoriteAddTo': 'end', // start, end
    'moveFavoriteAfterRead': 'none', // none, end, start
    'proxy': 'system', // direct, system, proxy string
    'explore_pages': [],
    'categories': [],
    'favorites': [],
    'searchSources': null,
    'showFavoriteStatusOnTile': true,
    'showHistoryStatusOnTile': false,
    'showReadLaterStatusOnTile': true,
    'showCollectionStatusOnTile': true,
    'showPageCountOnTile': true,
    'blockedWords': [],
    // Tag-only blocklist, separate from blockedWords so a word meant for titles
    // can't silently hide whole tag families. Matched as a substring of a tag's
    // value (namespace stripped) and of its translated form — see [blockedTagOf].
    'blockedTags': [],
    'blockedCommentWords': [],
    'defaultSearchTarget': null,
    'autoPageTurningInterval': 5, // in seconds
    // Continuous modes only: 'scroll' replaces page turns with steady
    // scrolling at autoScrollSpeed. See foundation/auto_page_turning.dart.
    'autoPageTurningMode': 'page', // page, scroll
    'autoScrollSpeed': 15, // 1 - 30, higher is faster
    'readerMode': 'galleryLeftToRight', // values of [ReaderMode]
    'adaptiveReading': false,
    'adaptivePagedMode': 'galleryLeftToRight',
    'enableContinuousChapterReading': true,
    'readerScreenPicNumberForLandscape': 1, // 1 - 5
    'readerScreenPicNumberForPortrait': 1, // 1 - 5
    'enableTapToTurnPages': true,
    'reverseTapToTurnPages': false,
    // 自定义翻页区域（覆盖默认的按模式翻页）。开启后由 tapZone* 决定四条边缘
    // 区域点击的动作：'prev' 上一页 / 'next' 下一页 / 'none' 不翻页(打开工具栏)。
    'enableCustomTapZones': false,
    'tapZoneTop': 'prev',
    'tapZoneBottom': 'next',
    'tapZoneLeft': 'none',
    'tapZoneRight': 'none',
    'enablePageAnimation': true,
    // Android only (#194). Off swaps the page transition to the plain fade so
    // the page stops tracking the system back gesture, matching devices whose
    // own system ships no predictive-back animation.
    'enablePredictiveBack': true,
    'language': 'system', // system, zh-CN, zh-TW, en-US
    'cacheSize': 2048, // in MB
    'downloadThreads': 5,
    'maxParallelDownloads': 1, // how many comics download at once (1-3)
    'downloadWifiOnly': false, // pause active downloads on metered networks
    'minimizeToTray': false, // Windows 关闭窗口时最小化到系统托盘
    'enableLongPressToZoom': true,
    'longPressAction': 'menu', // menu, zoom, none
    'longPressZoomPosition': "press", // press, center
    'checkUpdateOnStart': true,
    'autoCleanHistoryDays': '0', // retention days; '0' keeps history forever
    'clearReadingProgressOnSingleHistoryDelete': false,
    'limitImageWidth': true,
    // Image width as a percentage of viewport height when limitImageWidth is on
    // (40 - 150). Above the window's own width/height ratio the cap stops
    // applying, so the top of the range behaves like "unlimited". Stored as an
    // int percent so the settings slider's steps land on exact values.
    'imageWidthPercent': 70,
    // Desktop only: enter fullscreen automatically when the reader opens.
    'autoFullscreenOnRead': false,
    // Desktop keyboard shortcut overrides, action name -> encoded binding
    // ('' = unbound). Absent actions use the defaults in AppShortcuts.
    'keyboardShortcuts': <String, dynamic>{},
    // Drop a comic from "Read Later" once reading it starts; history takes over
    // from there.
    'autoRemoveFromReadLater': false,
    'webdav': [], // empty means not configured
    // Whether the local comic library manifest (local.db) is included in
    // WebDAV data sync. Device-local (see _disableSync). Off lets a device
    // read/download comics online instead of receiving the whole manifest
    // (#145). Default on to preserve prior behavior.
    'syncLocalComics': true,
    'webdavUseProxy': true, // whether WebDAV sync goes through the app proxy
    // Per-platform backup retention on the server (#114). Synced (not in
    // _disableSync) on purpose: devices with different counts would prune
    // each other's history on every upload.
    'webdavBackupRetention': 10,
    "disableSyncFields": "", // "field1, field2, ..."
    "customComicCovers": <String, dynamic>{},
    'dataVersion': 0,
    'quickFavorite': null,
    'enableTurnPageByVolumeKey': true,
    'enableClockAndBatteryInfoInReader': true,
    'quickCollectImage': 'No', // No, DoubleTap, Swipe
    'autoFavoriteCover': false, // 收藏图片时是否自动连带收藏该章节封面
    'authorizationRequired': false,
    'appLockType': 'biometric', // biometric, pin, password, pattern
    'appLockCredential': null, // {salt, hash} for non-biometric methods
    'batteryOptimizationPrompted': false, // 是否已提示过忽略电池优化（每设备一次，#84）
    'appLauncherIcon':
        'default', // launcher icon preset: default, orig, flat (device-local)
    'requireDisclaimerConsent': false,
    'disclaimerConsented': false,
    'onClickFavorite': 'viewDetail', // viewDetail, read
    'onClickLocalComic': 'viewDetail', // viewDetail, read
    'enableDnsOverrides': false,
    'dnsOverrides': {},
    // Off by default: logging every successful request costs a disk write per
    // comic page, a steady battery drain. Failures are logged either way.
    'verboseNetworkLog': false,
    'enableCustomImageProcessing': false,
    'comicCacheDirectory': '',
    'imageTranslationScripts': <String, dynamic>{},
    'customImageProcessing': defaultCustomImageProcessing,
    'sni': true,
    'autoAddLanguageFilter': 'none', // none, chinese, english, japanese
    'languageFilterSources': [], // source keys picked by the user
    'comicSourceListUrl': _defaultSourceListUrl,
    'comicSourceLibraries': [],
    'comicSourceProvenance': <String, dynamic>{},
    'comicSourceLibrariesMigrated': false,
    'preloadImageCount': 4,
    'followUpdatesFolder': null,
    // Follow-updates scope: either every favorite folder, or the folders listed
    // here. Both device-local (see _disableSync). See FollowUpdateScope.
    'followUpdatesFolders': [],
    'followUpdatesAllFolders': false,
    'followUpdatesFoldersMigrated': false,
    // Per-source user choice; omitted sources keep date comparison.
    'followUpdatesSourceModes': <String, dynamic>{},
    // Hours a comic stays "recently checked" before an automatic check picks it
    // up again (#263). 24 matches the previous fixed behavior.
    'followUpdatesIntervalHours': 24,
    // Whether one check runs right after startup, and a time of day automatic
    // checks wait for ("HH:mm", empty = any time). Both are preferences, so
    // unlike the folder scope above they sync.
    'followUpdatesCheckOnStart': true,
    'followUpdatesFixedTime': '',
    'initialPage': '0',
    'returnToHomeOnBack': true,
    'comicListDisplayMode': 'paging', // paging, continuous
    'showPageNumberInReader': true,
    'showSingleImageOnFirstPage': false,
    'enableDoubleTapToZoom': true,
    'reverseChapterOrder': false,
    // Per-comic chapter order overrides. Values are chapter IDs in display
    // order and are synced with the rest of the user's settings.
    'chapterOrderOverrides': <String, dynamic>{},
    // Gallery pairing moved by hand, per chapter; see GalleryPageShifts.
    // Synced like chapter order.
    'galleryPageShifts': <String, dynamic>{},
    'showSystemStatusBar': false,
    // Mobile only: hold off the screen timeout for the whole reading session,
    // not just while auto page turning.
    'readerKeepScreenOn': false,
    'comicSpecificSettings': <String, Map<String, dynamic>>{},
    'deviceSpecificSettings': <String, Map<String, dynamic>>{},
    'deviceId': '',
    'ignoreBadCertificate': false,
    'readerScrollSpeed': 1.0, // 0.5 - 3.0
    // 连续模式翻页后让目标页垂直居中（默认贴顶）。仅上下连续滑动生效。
    'readerCenterPageOnTurn': false,
    // 连续模式相邻图片之间的间隙（逻辑像素，0 = 紧贴）。
    'readerPageSpacing': 0.0, // 0 - 50
    // Continuous (top to bottom): cut landscape pages into stacked halves.
    'splitWidePages': 'off', // off, rightFirst, leftFirst
    'localFavoritesFirst': true,
    'autoCloseFavoritePanel': false,
    'showChapterComments': true, // show chapter comments in reader
    'commentsFontSize': 14.0, // font size for comment body & user name text
    'showChapterCommentsAtEnd':
        false, // show chapter comments at end of chapter
    'galleryFillScreen':
        false, // when true, gallery mode uses BoxFit.cover instead of contain
    'readerBackgroundColor':
        'system', // system, white, gray, black, sepia, green
    'readerNightMode': false, // warm dimming overlay for night reading
    'readerNightModeFollowSystem':
        false, // auto-toggle night mode with system dark mode
    'readerNightModeColor': 'warm', // overlay tint: warm, black, red
    'readerNightModeIntensity': 0.45, // overlay opacity, 0.1 - 0.85
    'enableReaderImageEnhance':
        false, // GPU render-time image sharpening in reader
    'readerImageEnhanceStrength': 0.5, // unsharp mask strength
    'readerImageEnhanceClarity': 0.0, // 0.0 - 1.0 mid-radius local contrast
    'readerImageEnhanceContrast': 0.0, // 0.0 - 1.0 level-stretch amount
    'readerImageEnhanceVibrance': 0.0, // 0.0 - 1.0 colour-page saturation lift
    // E-ink full refresh in gallery modes (see EinkRefresher). Device-local:
    // flashing only helps an e-ink panel, so it must not follow sync to a phone.
    'einkFullRefresh': false,
    'einkRefreshColor': 'white', // white, black, blackThenWhite
    'einkRefreshInterval': 1, // page turns between refreshes, 1 - 10
    'einkRefreshDuration': 150, // ms per refresh frame, 50 - 1000
    // Native page-turn ripple on supported e-readers (see EinkPanel). While
    // on, it replaces the slide animation of tap and key turns in gallery modes.
    'einkRipplePageTurn': false,
    'einkRippleSpeed': 'standard', // slower, standard, faster
    // 本地漫画翻译（模型按需下载，见 foundation/image_translation/）。
    // 注意：翻译是否开启按漫画独立存储于 implicitData
    // ['imageTranslationEnabledComics']，不走这里的全局阅读器设置通道——翻译
    // 消耗 token，绝不能一开即对所有漫画全局生效。此键为历史遗留，已不再读取。
    'enableImageTranslation': false,
    'imageTranslationSource': 'auto', // auto or a code from TranslationSources
    'imageTranslationTarget': 'zh', // a code from TranslationTargets
    // User-added target languages, [{code, name}]; synced like providers.
    'imageTranslationCustomTargets': <dynamic>[],
    // User-added source languages with their own recognition model
    // [{code, name, model, dict, height, size}], and an optional replacement
    // detector {url, size}. Synced; the model files themselves are not, so
    // each device downloads them.
    'imageTranslationCustomSources': <dynamic>[],
    'imageTranslationCustomDetector': <String, dynamic>{},
    'imageTranslationHfEndpoint':
        'https://huggingface.co', // model download endpoint (mirrorable)
    // 用户自己的 OpenAI 兼容端点；App 不预置任何站点或密钥。
    // 旧版为单套配置的三个扁平键，现已迁移进下方 providers 列表，仅作迁移来源
    // 保留（不再被翻译器读取）。
    'imageTranslationLlmUrl': '',
    'imageTranslationLlmKey': '',
    'imageTranslationLlmModel': '',
    // 多服务商：每项 {id, name, url, key, model}，用户可配置多套并自选当前。
    // 整份列表随备份同步（用户主动选择在多设备间共享账号配置）；含明文 key，
    // 与旧的 url/key 单键同为明文。activeId 指向当前生效的服务商。
    'imageTranslationProviders': <dynamic>[],
    'imageTranslationActiveProviderId': '',
    // User's replacement for the built-in translation system prompt.
    // Empty = use the built-in one, so edits to it still reach everyone who
    // never customized theirs. Syncs: it is a content choice, not device tuning.
    'imageTranslationPrompt': '',
    // 新手性能档位；非 custom 时由设置页按当前设备写入下方四个兼容参数。
    // 档位与数值均为设备本地设置，不进入跨设备同步。
    'imageTranslationPerformancePreset': 'balanced',
    // 预翻译时把多少页的气泡合并成一次 LLM 请求。1=逐页（默认）；更大值让模型
    // 一次看到更多上下文，译名/语气更连贯并减少请求数，代价是首批结果更晚出、
    // 单次请求更大。仅作用于后台预翻译，阅读器内即时翻译始终逐页。
    'imageTranslationPreBatchPages': 1,
    // OCR 推理并行的 worker 数。0=自动；移动端日文模型始终单 worker，其他移动
    // OCR 最多 2，桌面最多 6。更多 worker=更快但更吃内存（每个载入一份模型）。
    'imageTranslationOcrWorkers': 0,
    // 预翻译抓取原图的每源并发上限（clamp 1..6）。遇 429/503 时 AIMD 自动降并发。
    'imageTranslationImageConcurrency': 3,
    // 预翻译 LLM 翻译请求的并发上限（clamp 1..4），叠加 AIMD 退避。阅读器内即时
    // 翻译与预翻译共用同一按服务商分桶的限流器。
    'imageTranslationLlmConcurrency': 2,
    // 译文嵌字方式：patch=旧的纯色块盖字（保底、全平台）；smart=智能擦除，纯
    // Dart 估文字笔画并用邻域填充抹掉原文，仅在需要时加描边/半透明底（默认）。
    // 渲染图缓存键会带此模式的标记，切换后自动从已存文本重渲，不重跑 OCR/翻译。
    'imageTranslationInpaintMode': 'smart', // patch, smart
    'imageTranslationScope': 'all',
    'imageTranslationBubbleEnhancement': true,
  };

  operator [](String key) {
    return _data[key];
  }

  operator []=(String key, dynamic value) {
    _data[key] = value;
    if (key != "dataVersion") {
      notifyListeners();
    }
  }

  void setEnabledComicSpecificSettings(
    String comicId,
    String sourceKey,
    bool enabled,
  ) {
    setReaderSetting(comicId, sourceKey, "enabled", enabled);
  }

  /// Comic settings entries this device reads and writes in place of its own,
  /// by "comicId@sourceKey".
  final _sharedComicSettings = <String, String>{};

  String _comicSettingsKey(String comicId, String sourceKey) {
    final key = "$comicId@$sourceKey";
    return _sharedComicSettings[key] ?? key;
  }

  /// Local comic ids differ per device, so settings made for a local comic on
  /// another device sit under that device's id. Unless this copy has its own
  /// enabled, use the enabled entry of one of [syncedIds], so that both
  /// devices edit the same settings (issue #353).
  void shareSyncedComicSettings(
    String comicId,
    String sourceKey,
    Iterable<String> syncedIds,
  ) {
    final key = "$comicId@$sourceKey";
    _sharedComicSettings.remove(key);
    final entries = _data['comicSpecificSettings'] as Map;
    bool enabled(String entry) => entries[entry]?['enabled'] == true;
    if (enabled(key)) return;
    for (final id in syncedIds) {
      if (enabled("$id@$sourceKey")) {
        _sharedComicSettings[key] = "$id@$sourceKey";
        return;
      }
    }
  }

  bool isComicSpecificSettingsEnabled(String? comicId, String? sourceKey) {
    if (comicId == null || sourceKey == null) {
      return false;
    }
    return _data['comicSpecificSettings'][_comicSettingsKey(
          comicId,
          sourceKey,
        )]?["enabled"] ==
        true;
  }

  dynamic getReaderSetting(String comicId, String sourceKey, String key) {
    if (isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      var comicValue = _data['comicSpecificSettings'][_comicSettingsKey(
        comicId,
        sourceKey,
      )]?[key];
      if (comicValue != null) {
        return comicValue;
      }
    }
    return getDeviceReaderSetting(key);
  }

  void setReaderSetting(
    String comicId,
    String sourceKey,
    String key,
    dynamic value,
  ) {
    (_data['comicSpecificSettings'] as Map<String, dynamic>).putIfAbsent(
      _comicSettingsKey(comicId, sourceKey),
      () => <String, dynamic>{},
    )[key] = value;
    notifyListeners();
  }

  /// Writes [key] into the scope [getReaderSetting] reads it from: the
  /// comic's own settings when enabled, else this device's, else global.
  void setEffectiveReaderSetting(
    String? comicId,
    String? sourceKey,
    String key,
    dynamic value,
  ) {
    if (isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      setReaderSetting(comicId!, sourceKey!, key, value);
    } else if (isDeviceSpecificSettingsEnabled()) {
      setDeviceReaderSetting(key, value);
    } else {
      this[key] = value;
    }
  }

  /// [key] is "comicId@sourceKey".
  void resetComicReaderSettings(String key) {
    (_data['comicSpecificSettings'] as Map).remove(
      _sharedComicSettings[key] ?? key,
    );
    notifyListeners();
  }

  bool hasComicReaderSetting(String comicId, String sourceKey, String key) =>
      isComicSpecificSettingsEnabled(comicId, sourceKey) &&
      _data['comicSpecificSettings'][_comicSettingsKey(
            comicId,
            sourceKey,
          )]?[key] !=
          null;

  void resetComicReaderSetting(String comicId, String sourceKey, String key) {
    (_data['comicSpecificSettings'][_comicSettingsKey(comicId, sourceKey)]
            as Map?)
        ?.remove(key);
    notifyListeners();
  }

  void setEnabledDeviceSpecificSettings(bool enabled) {
    setDeviceReaderSetting("enabled", enabled);
  }

  bool isDeviceSpecificSettingsEnabled() {
    var deviceId = _data['deviceId'] as String;
    if (deviceId.isEmpty) {
      return false;
    }
    return _data['deviceSpecificSettings'][deviceId]?["enabled"] == true;
  }

  dynamic getDeviceReaderSetting(String key) {
    if (!isDeviceSpecificSettingsEnabled()) {
      return _data[key];
    }
    var deviceId = _data['deviceId'] as String;
    return _data['deviceSpecificSettings'][deviceId]?[key] ?? _data[key];
  }

  void setDeviceReaderSetting(String key, dynamic value) {
    var deviceId = _getOrCreateDeviceId();
    (_data['deviceSpecificSettings'] as Map<String, dynamic>).putIfAbsent(
      deviceId,
      () => <String, dynamic>{},
    )[key] = value;
    notifyListeners();
  }

  void resetDeviceReaderSettings() {
    var deviceId = _data['deviceId'] as String;
    if (deviceId.isEmpty) {
      return;
    }
    (_data['deviceSpecificSettings'] as Map).remove(deviceId);
    notifyListeners();
  }

  bool hasDeviceReaderSetting(String key) =>
      isDeviceSpecificSettingsEnabled() &&
      _data['deviceSpecificSettings'][_data['deviceId']]?[key] != null;

  void resetDeviceReaderSetting(String key) {
    (_data['deviceSpecificSettings'][_data['deviceId']] as Map?)?.remove(key);
    notifyListeners();
  }

  String _getOrCreateDeviceId() {
    var deviceId = _data['deviceId'] as String;
    if (deviceId.isNotEmpty) {
      return deviceId;
    }
    var id = const Uuid().v4();
    _data['deviceId'] = id;
    return id;
  }

  @override
  String toString() {
    return _data.toString();
  }
}

const defaultCustomImageProcessing = '''
/**
 * Process an image
 * @param image {ArrayBuffer} - The image to process
 * @param cid {string} - The comic ID
 * @param eid {string} - The episode ID
 * @param page {number} - The page number
 * @param sourceKey {string} - The source key
 * @returns {Promise<ArrayBuffer> | {image: Promise<ArrayBuffer>, onCancel: () => void}} - The processed image
 */
async function processImage(image, cid, eid, page, sourceKey) {
    let futureImage = new Promise((resolve, reject) => {
        resolve(image);
    });
    return futureImage;
}
''';

const _defaultSourceListUrl = "";
