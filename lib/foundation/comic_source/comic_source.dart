library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_source/collection_source.dart';
import 'package:venera/foundation/comic_source/source_library.dart';
import 'package:venera/foundation/comic_source/webdav_source.dart';
import 'package:venera/foundation/webdav_library_store.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/source_platform.dart';
import 'package:venera/pages/category_comics_page.dart';
import 'package:venera/pages/search_result_page.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/init.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';

import '../js_engine.dart';
import '../log.dart';

part 'category.dart';

part 'favorites.dart';

part 'parser.dart';

part 'models.dart';

part 'types.dart';

class ComicSourceManager with ChangeNotifier, Init {
  final List<ComicSource> _sources = [];

  static ComicSourceManager? _instance;

  ComicSourceManager._create();

  final _recoverableParseWarnings = <String>{};

  /// Keys of the sources this manager registered for WebDAV libraries. Tracked
  /// exactly rather than matched by prefix so a re-registration can never
  /// unregister a user's own script source that happens to be named like one.
  final _webdavLibrarySourceKeys = <String>{};

  /// Keys of the sources this manager registered for comic collections. Same
  /// rationale as [_webdavLibrarySourceKeys]: tracked exactly so refreshing them
  /// can never unregister an unrelated source.
  final _collectionSourceKeys = <String>{};

  factory ComicSourceManager() => _instance ??= ComicSourceManager._create();

  /// User-arranged source order, as a list of source keys. Synced with the rest
  /// of the settings, so the arrangement travels between devices.
  static const orderKey = 'comicSourceOrder';

  List<ComicSource> all() => List.from(_sources);

  /// key -> position in the stored order. Empty when the user never arranged
  /// anything, in which case registration order stands.
  static Map<String, int> _orderRank(dynamic raw) {
    if (raw is! List) return const {};
    final rank = <String, int>{};
    for (final entry in raw) {
      final key = entry?.toString();
      if (key == null || key.isEmpty) continue;
      rank.putIfAbsent(key, () => rank.length);
    }
    return rank;
  }

  /// Positions of [keys] under the arrangement stored in [raw], as indices into
  /// [keys]. Keys with no stored position (a freshly installed source) land
  /// after the arranged ones, keeping their relative order in [keys]. Stored
  /// keys naming a source that is no longer installed are simply absent.
  @visibleForTesting
  static List<int> sortedIndices(List<String> keys, dynamic raw) {
    final rank = _orderRank(raw);
    int rankOf(int i) => rank[keys[i]] ?? rank.length + i;
    return List<int>.generate(keys.length, (i) => i)..sort((a, b) {
      final byRank = rankOf(a).compareTo(rankOf(b));
      // Stable: equal rank can only mean the same key twice, so fall back to
      // the incoming position rather than leaving the result unspecified.
      return byRank != 0 ? byRank : a.compareTo(b);
    });
  }

  /// Sorts [_sources] into the stored order.
  ///
  /// Called from every path that inserts into [_sources] rather than from
  /// [all]: the getter runs on build and image-load paths, where re-sorting on
  /// each call would be pure waste.
  void _applyOrder() {
    final raw = appdata.settings[orderKey];
    if (_orderRank(raw).isEmpty) return;
    final original = List<ComicSource>.from(_sources);
    final order = sortedIndices(original.map((e) => e.key).toList(), raw);
    _sources
      ..clear()
      ..addAll(order.map((i) => original[i]));
  }

  /// Merges [orderedKeys] into [currentKeys]: the named keys are laid back into
  /// the slots they collectively occupy today, so keys absent from
  /// [orderedKeys] keep their current positions.
  @visibleForTesting
  static List<String> mergeOrder(
    List<String> currentKeys,
    List<String> orderedKeys,
  ) {
    final keys = List<String>.from(currentKeys);
    // Drop names that are not registered: writing one into a slot would evict
    // the real key that lives there, losing its position entirely.
    final moving = orderedKeys.where(currentKeys.contains).toList();
    final slots = <int>[];
    for (var i = 0; i < keys.length; i++) {
      if (moving.contains(keys[i])) {
        slots.add(i);
      }
    }
    for (var i = 0; i < slots.length && i < moving.length; i++) {
      keys[slots[i]] = moving[i];
    }
    return keys;
  }

  /// Re-sorts the registered sources from the stored arrangement. For callers
  /// that replaced the settings behind our back (a sync download or backup
  /// restore) without re-registering any source.
  void reapplySourceOrder() {
    _applyOrder();
    notifyListeners();
  }

  /// Records [orderedKeys] as the arrangement of the sources it names, then
  /// re-sorts.
  ///
  /// Only the named sources move: they are laid back into the slots they
  /// collectively occupy today, so sources the caller does not list — the
  /// native library and collection sources, which the manage screen hides —
  /// keep their current positions instead of being pushed to the end.
  void setSourceOrder(List<String> orderedKeys) {
    appdata.settings[orderKey] = mergeOrder(
      _sources.map((e) => e.key).toList(),
      orderedKeys,
    );
    appdata.saveData();
    _applyOrder();
    notifyListeners();
  }

  ComicSource? find(String key) =>
      _findRegistered(key) ?? _adoptWebdavLibrary(key) ?? _adoptCollection(key);

  /// Plain lookup among the sources already registered. Used internally where
  /// [find]'s self-healing must not kick in — notably the duplicate check in
  /// [_addParsedSource], which would otherwise see the source that check is
  /// about to add.
  ComicSource? _findRegistered(String key) =>
      _sources.firstWhereOrNull((element) => element.key == key);

  /// Registers a WebDAV comic library that exists in the configuration but has
  /// no source yet, then returns it.
  ///
  /// Settings can be replaced wholesale behind our back — a sync download, a
  /// backup restore, or a scanned config transfer can all introduce a library
  /// without going through the manage screen that re-registers sources. Without
  /// this, such a library would list and browse fine (those read the config
  /// directly) but fail the moment a comic was opened, since the reader and the
  /// image loader resolve everything through [find]. Healing it here covers
  /// every one of those paths at the single point they all funnel through.
  ///
  /// Deliberately does not notify listeners: [find] is called during builds and
  /// image loads, where a notification would be re-entrant.
  ComicSource? _adoptWebdavLibrary(String key) {
    if (!WebdavLibraryStore.isLibrarySourceKey(key)) return null;
    final config = WebdavLibraryStore.findBySourceKey(key);
    if (config == null) return null;
    final source = buildWebdavComicSource(config);
    _sources.add(source);
    _webdavLibrarySourceKeys.add(key);
    _applyOrder();
    SourcePlatformResolver.registerLegacyIntSourceKey(key.hashCode, key);
    return source;
  }

  /// Registers a comic collection that exists in the configuration but has no
  /// source yet, then returns it. Same self-healing role as
  /// [_adoptWebdavLibrary]: a sync download or backup restore can introduce a
  /// collection without passing through the screen that registers sources, and
  /// every read path (reader, image loader, history) resolves through [find].
  ComicSource? _adoptCollection(String key) {
    if (!ComicCollectionStore.isCollectionSourceKey(key)) return null;
    final collection = ComicCollectionStore.findBySourceKey(key);
    if (collection == null) return null;
    final source = buildComicCollectionSource(collection);
    _sources.add(source);
    _collectionSourceKeys.add(key);
    _applyOrder();
    SourcePlatformResolver.registerLegacyIntSourceKey(key.hashCode, key);
    return source;
  }

  ComicSource? fromIntKey(int key) =>
      _sources.firstWhereOrNull((element) => element.key.hashCode == key) ??
      switch (SourcePlatformResolver.sourceKeyFromLegacyInt(key)) {
        final sourceKey? => find(sourceKey),
        null => null,
      };

  @override
  @protected
  Future<void> doInit() async {
    await JsEngine().ensureInit();
    ComicSourceLibraryManager.migrateIfNeeded();
    adoptSyncedProvenance();
    WebdavLibraryStore.migrateIfNeeded();
    // WebDAV comic libraries are native (non-script) sources, so they are
    // registered directly rather than parsed from disk. Registered before the
    // script scan (which may early-return when no scripts exist) so they are
    // always present.
    _registerWebdavLibrarySources();
    // Same for user-assembled collections: native sources, registered before
    // the script scan so they exist even when no scripts are installed.
    _registerCollectionSources();
    final path = "${App.dataPath}/comic_source";
    if (!(await Directory(path).exists())) {
      await Directory(path).create(recursive: true);
      _applyOrder();
      return;
    }
    final backgroundSources = <ComicSource>[];
    await for (var entity in Directory(path).list()) {
      if (entity is File && entity.path.endsWith(".js")) {
        try {
          var source = await ComicSourceParser().parse(
            await entity.readAsString(),
            entity.absolute.path,
          );
          final added = _addParsedSource(source, entity.name);
          if (added && App.isBackgroundTask) {
            backgroundSources.add(source);
          }
        } catch (e, s) {
          if (e is ComicSourceParseException && e.isRecoverable) {
            _logRecoverableParseWarning(entity.name, e);
          } else {
            Log.error("ComicSource", e, s);
          }
        }
      }
    }
    // Directory listing order is filesystem-defined, so the arrangement has to
    // be re-applied after the scan on every startup and reload.
    _applyOrder();
    // Register all sources before init; slow sources share one timeout window.
    await Future.wait(
      backgroundSources.map((source) async {
        try {
          final initialized = JsEngine().runCode(
            'ComicSource.sources.${source.key}.init()',
          );
          if (initialized is Future) {
            await initialized.timeout(const Duration(seconds: 20));
          }
        } catch (e, s) {
          Log.error('ComicSource', e, s);
        }
      }),
    );
  }

  Future reload() async {
    _sources.clear();
    _recoverableParseWarnings.clear();
    _webdavLibrarySourceKeys.clear();
    _collectionSourceKeys.clear();
    JsEngine().runCode("ComicSource.sources = {};");
    await doInit();
    notifyListeners();
  }

  /// Registers one native source per configured WebDAV comic library.
  void _registerWebdavLibrarySources() {
    for (final config in WebdavLibraryStore.effective()) {
      if (_addParsedSource(buildWebdavComicSource(config), config.sourceKey)) {
        _webdavLibrarySourceKeys.add(config.sourceKey);
      }
    }
  }

  /// Re-registers the WebDAV library sources after the user added, edited,
  /// removed or reordered libraries.
  ///
  /// Only these sources are rebuilt — a full [reload] would re-parse every
  /// script and reset the JS engine, dropping source login state for an edit
  /// that has nothing to do with scripts. A library that was deleted loses its
  /// source, which is intended: its comics are no longer reachable, and the
  /// detail/reader pages already handle an unknown source key.
  void refreshWebdavLibrarySources() {
    _sources.removeWhere((e) => _webdavLibrarySourceKeys.contains(e.key));
    _webdavLibrarySourceKeys.clear();
    _registerWebdavLibrarySources();
    _applyOrder();
    notifyListeners();
  }

  /// Registers one native source per comic collection.
  void _registerCollectionSources() {
    for (final collection in ComicCollectionStore.all()) {
      if (_addParsedSource(
        buildComicCollectionSource(collection),
        collection.sourceKey,
      )) {
        _collectionSourceKeys.add(collection.sourceKey);
      }
    }
  }

  /// Re-registers the collection sources after the user created, edited or
  /// deleted a collection. Same narrow-rebuild rationale as
  /// [refreshWebdavLibrarySources].
  ///
  /// Must be called after any change to a collection's members or display mode:
  /// the built source captures the configuration, so a stale one would keep
  /// serving the previous chapter layout.
  void refreshCollectionSources() {
    _sources.removeWhere((e) => _collectionSourceKeys.contains(e.key));
    _collectionSourceKeys.clear();
    _registerCollectionSources();
    _applyOrder();
    notifyListeners();
  }

  /// Adds a parsed source. Returns false if a source with the same key is
  /// already installed (the duplicate is rejected), so callers can clean up the
  /// just-downloaded script and surface a message instead of silently
  /// half-installing it.
  bool add(ComicSource source) {
    final added = _addParsedSource(source, source.filePath);
    if (added) {
      _applyOrder();
      notifyListeners();
    }
    return added;
  }

  bool _addParsedSource(ComicSource source, String sourceName) {
    if (_findRegistered(source.key) != null) {
      _logRecoverableParseWarning(
        sourceName,
        ComicSourceParseException(
          "key(${source.key}) already exists",
          isRecoverable: true,
        ),
      );
      return false;
    }
    _sources.add(source);
    SourcePlatformResolver.registerLegacyIntSourceKey(
      source.key.hashCode,
      source.key,
    );
    return true;
  }

  void _logRecoverableParseWarning(
    String sourceName,
    ComicSourceParseException error,
  ) {
    if (error.message == "Invalid Content") {
      return;
    }
    if (error.message.startsWith("key(") &&
        error.message.endsWith("already exists")) {
      return;
    }
    final warningKey = "$sourceName:${error.message}";
    if (!_recoverableParseWarnings.add(warningKey)) {
      return;
    }
    Log.warning("ComicSource", "Skipped $sourceName: $error");
  }

  void remove(String key) {
    _sources.removeWhere((element) => element.key == key);
    _webdavLibrarySourceKeys.remove(key);
    // Drop cached update state so a reinstalled source with the same key does
    // not inherit a stale version badge, download URL, or switch hint.
    _availableUpdates.remove(key);
    _updateUrls.remove(key);
    _newerElsewhere.remove(key);
    notifyListeners();
  }

  bool get isEmpty => _sources.isEmpty;

  /// Key is the source key, value is the version.
  final _availableUpdates = <String, String>{};

  /// Key is the source key, value is the download URL resolved from the source
  /// list during the last update check. Single-source updates prefer this over
  /// the URL baked into the installed script, so a migrated source list points
  /// downloads at the new address instead of the dead old one.
  final _updateUrls = <String, String>{};

  /// Replaces the entire pending-update set. Used by the multi-library check so
  /// that a source whose update is no longer offered (origin library removed or
  /// disabled, or it was just updated) does not linger as a stale badge.
  void replaceAvailableUpdates(Map<String, String> updates) {
    _availableUpdates
      ..clear()
      ..addAll(updates);
    notifyListeners();
  }

  /// Transient (never persisted) record of sources whose update-governing
  /// library version is beaten by a DIFFERENT library offering the same key.
  /// Drives a "newer version exists in another library" hint and the explicit
  /// switch action; it never triggers an automatic update.
  final _newerElsewhere = <String, ({String libraryId, String version})>{};

  ({String libraryId, String version})? newerElsewhereFor(String key) =>
      _newerElsewhere[key];

  void setNewerElsewhere(
    Map<String, ({String libraryId, String version})> data,
  ) {
    _newerElsewhere
      ..clear()
      ..addAll(data);
  }

  Map<String, String> get availableUpdates => Map.from(_availableUpdates);

  /// Records the download URL for [key] resolved from the source list.
  void setUpdateUrl(String key, String url) {
    _updateUrls[key] = url;
  }

  /// Returns the source-list-derived download URL for [key], if known.
  String? updateUrlFor(String key) => _updateUrls[key];

  void clearAvailableUpdate(String key) {
    final hadUpdate = _availableUpdates.remove(key) != null;
    _updateUrls.remove(key);
    if (hadUpdate) {
      notifyListeners();
    }
  }

  /// Origin/offering libraries for an installed source. Backed by the settings
  /// store, so it survives an update-reload (which removes and re-adds the same
  /// key) and only clears on a genuine uninstall. The offering list and the
  /// resolved winner are device-local; the install origin travels with backups
  /// and sync, see [adoptSyncedProvenance].
  SourceProvenance? provenanceFor(String key) =>
      ComicSourceLibraryManager.provenanceFor(key);

  void updateProvenance(String key, SourceProvenance provenance) {
    ComicSourceLibraryManager.setProvenance(key, provenance);
    notifyListeners();
  }

  /// Adopts the install-origin declarations carried by an imported backup or a
  /// sync download, then drops the cached update state of every source whose
  /// governing library changed: a pending badge or a download URL resolved for
  /// the previous library would otherwise install that library's variant before
  /// the next check recomputes the winner.
  void adoptSyncedProvenance() {
    final changed = ComicSourceLibraryManager.adoptSyncedOrigins();
    if (changed.isEmpty) return;
    for (final key in changed) {
      clearAvailableUpdate(key);
    }
    notifyListeners();
  }

  void notifyStateChange() {
    notifyListeners();
  }
}

class ComicSource {
  static List<ComicSource> all() => ComicSourceManager().all();

  static ComicSource? find(String key) => ComicSourceManager().find(key);

  static ComicSource? fromIntKey(int key) =>
      ComicSourceManager().fromIntKey(key);

  static bool get isEmpty => ComicSourceManager().isEmpty;

  /// Name of this source.
  final String name;

  /// Identifier of this source.
  final String key;

  int get intKey {
    return key.hashCode;
  }

  /// Account config.
  final AccountConfig? account;

  /// Category data used to build a static category tags page.
  final CategoryData? categoryData;

  /// Category comics data used to build a comics page with a category tag.
  final CategoryComicsData? categoryComicsData;

  /// Favorite data used to build favorite page.
  final FavoriteData? favoriteData;

  /// Explore pages.
  final List<ExplorePageData> explorePages;

  /// Search page.
  final SearchPageData? searchPageData;

  /// Load comic info.
  final LoadComicFunc? loadComicInfo;

  /// App preference, independent of source script updates.
  String get followUpdatesMode {
    final modes = appdata.settings['followUpdatesSourceModes'];
    return modes is Map && modes[key] == 'chapter' ? 'chapter' : 'date';
  }

  set followUpdatesMode(String mode) {
    if (mode != 'date' && mode != 'chapter') {
      throw ArgumentError.value(mode, 'mode');
    }
    final modes = appdata.settings['followUpdatesSourceModes'];
    appdata.settings['followUpdatesSourceModes'] = <String, dynamic>{
      if (modes is Map) ...Map<String, dynamic>.from(modes),
      key: mode,
    };
  }

  final ComicThumbnailLoader? loadComicThumbnail;

  /// Load comic pages.
  final LoadComicPagesFunc? loadComicPages;

  final GetImageLoadingConfigFunc? getImageLoadingConfig;

  final GetThumbnailLoadingConfigFunc? getThumbnailLoadingConfig;

  var data = <String, dynamic>{};

  bool get isLogged => data["account"] != null;

  final String filePath;

  final String url;

  final String version;

  final CommentsLoader? commentsLoader;

  final SendCommentFunc? sendCommentFunc;

  final ChapterCommentsLoader? chapterCommentsLoader;

  final SendChapterCommentFunc? sendChapterCommentFunc;

  final RegExp? idMatcher;

  final LikeOrUnlikeComicFunc? likeOrUnlikeComic;

  final VoteCommentFunc? voteCommentFunc;

  final LikeCommentFunc? likeCommentFunc;

  final Map<String, Map<String, dynamic>>? settings;

  final Map<String, Map<String, String>>? translations;

  final HandleClickTagEvent? handleClickTagEvent;

  /// Callback when a tag suggestion is selected in search.
  final TagSuggestionSelectFunc? onTagSuggestionSelected;

  final LinkHandler? linkHandler;

  final bool enableTagsSuggestions;

  final bool enableTagsTranslate;

  final StarRatingFunc? starRatingFunc;

  final ArchiveDownloader? archiveDownloader;

  Future<void> loadData() async {
    var file = File("${App.dataPath}/comic_source/$key.data");
    if (await file.exists()) {
      try {
        data = Map.from(jsonDecode(await file.readAsString()));
      } catch (e) {
        // A corrupt data file must not abort parsing: losing the stored
        // account/settings is recoverable (re-login), losing the whole
        // source at startup is not.
        Log.error("ComicSource", "Failed to load data for $key: $e");
      }
    }
  }

  bool _isSaving = false;
  bool _haveWaitingTask = false;

  Future<void> saveData() async {
    if (App.isBackgroundTask) {
      final file = File("${App.dataPath}/comic_source/$key.data");
      file.parent.createSync(recursive: true);
      writeStringAtomicSync(file.path, jsonEncode(data));
      DataSync().requestAutoUpload();
      return;
    }
    if (_haveWaitingTask) return;
    while (_isSaving) {
      _haveWaitingTask = true;
      await Future.delayed(const Duration(milliseconds: 20));
      _haveWaitingTask = false;
    }
    _isSaving = true;
    try {
      var file = File("${App.dataPath}/comic_source/$key.data");
      await file.parent.create(recursive: true);
      // Atomic replace: this file holds the account/login state; a kill
      // mid-write would truncate it and log the user out (or worse, before
      // loadData tolerated corrupt json, break source loading entirely).
      await writeStringAtomic(file.path, jsonEncode(data));
    } finally {
      // Without try/finally a single IO error left _isSaving stuck true and
      // every later saveData (and its sync trigger) spun forever.
      _isSaving = false;
    }
    DataSync().requestAutoUpload();
  }

  Future<bool> reLogin() async {
    if (data["account"] == null) {
      return false;
    }
    final List accountData = data["account"];
    var res = await account!.login!(accountData[0], accountData[1]);
    if (res.error) {
      Log.error("Failed to re-login", res.errorMessage ?? "Error");
    }
    return !res.error;
  }

  /// Get settings dynamically from JavaScript source.
  /// This allows sources to use getters for dynamic settings that can change at runtime.
  Map<String, Map<String, dynamic>>? getSettingsDynamic() {
    try {
      var value = JsEngine().runCode("ComicSource.sources.$key.settings");
      if (value is Map) {
        var newMap = <String, Map<String, dynamic>>{};
        for (var e in value.entries) {
          if (e.key is! String) {
            continue;
          }
          var v = <String, dynamic>{};
          for (var e2 in e.value.entries) {
            if (e2.key is! String) {
              continue;
            }
            var v2 = e2.value;
            if (v2 is JSInvokable) {
              v2 = JSAutoFreeFunction(v2);
            }
            v[e2.key] = v2;
          }
          newMap[e.key] = v;
        }
        return newMap;
      }
      return null;
    } catch (e) {
      Log.error("ComicSource", "Failed to get dynamic settings: $e");
      return settings;
    }
  }

  ComicSource(
    this.name,
    this.key,
    this.account,
    this.categoryData,
    this.categoryComicsData,
    this.favoriteData,
    this.explorePages,
    this.searchPageData,
    this.settings,
    this.loadComicInfo,
    this.loadComicThumbnail,
    LoadComicPagesFunc? loadComicPages,
    this.getImageLoadingConfig,
    this.getThumbnailLoadingConfig,
    this.filePath,
    this.url,
    this.version,
    this.commentsLoader,
    this.sendCommentFunc,
    this.chapterCommentsLoader,
    this.sendChapterCommentFunc,
    this.likeOrUnlikeComic,
    this.voteCommentFunc,
    this.likeCommentFunc,
    this.idMatcher,
    this.translations,
    this.handleClickTagEvent,
    this.onTagSuggestionSelected,
    this.linkHandler,
    this.enableTagsSuggestions,
    this.enableTagsTranslate,
    this.starRatingFunc,
    this.archiveDownloader,
  ) : loadComicPages = loadComicPages == null
           ? null
           : ((id, ep) async {
               final result = await loadComicPages(id, ep);
               // A collection can return an incomplete downloaded member.
               final localCollection =
                   ComicCollectionStore.isCollectionSourceKey(key) &&
                   !result.error &&
                   result.data.any((page) => page.startsWith('file://'));
               if (!result.error && !localCollection) {
                 final store = TranslationStore();
                 if (store.recordChapterPageCount(
                       key,
                       id,
                       ep ?? '0',
                       result.data.length,
                     ) &&
                     store.hasTranslationsForComic(key, id)) {
                   DataSync().onTranslationsChanged();
                 }
               }
               return result;
             });
}

class AccountConfig {
  final LoginFunction? login;

  final String? loginWebsite;

  final String? registerWebsite;

  final void Function() logout;

  final List<AccountInfoItem> infoItems;

  final bool Function(String url, String title)? checkLoginStatus;

  final void Function()? onLoginWithWebviewSuccess;

  final List<String>? cookieFields;

  final Future<bool> Function(List<String>)? validateCookies;

  const AccountConfig(
    this.login,
    this.loginWebsite,
    this.registerWebsite,
    this.logout,
    this.checkLoginStatus,
    this.onLoginWithWebviewSuccess,
    this.cookieFields,
    this.validateCookies,
  ) : infoItems = const [];
}

class AccountInfoItem {
  final String title;
  final String Function()? data;
  final void Function()? onTap;
  final WidgetBuilder? builder;

  AccountInfoItem({required this.title, this.data, this.onTap, this.builder});
}

class LoadImageRequest {
  String url;

  Map<String, String> headers;

  LoadImageRequest(this.url, this.headers);
}

class ExplorePageData {
  final String title;

  final ExplorePageType type;

  final ComicListBuilder? loadPage;

  final ComicListBuilderWithNext? loadNext;

  final Future<Res<List<ExplorePagePart>>> Function()? loadMultiPart;

  /// return a `List` contains `List<Comic>` or `ExplorePagePart`
  final Future<Res<List<Object>>> Function(int index)? loadMixed;

  ExplorePageData(
    this.title,
    this.type,
    this.loadPage,
    this.loadNext,
    this.loadMultiPart,
    this.loadMixed,
  );
}

class ExplorePagePart {
  final String title;

  final List<Comic> comics;

  /// If this is not null, the [ExplorePagePart] will show a button to jump to new page.
  ///
  /// Value of this field should match the following format:
  ///   - search:keyword
  ///   - category:categoryName
  ///
  /// End with `@`+`param` if the category has a parameter.
  final PageJumpTarget? viewMore;

  const ExplorePagePart(this.title, this.comics, this.viewMore);
}

enum ExplorePageType {
  multiPageComicList,
  singlePageWithMultiPart,
  mixed,
  override,
}

typedef SearchFunction =
    Future<Res<List<Comic>>> Function(
      String keyword,
      int page,
      List<String> searchOption,
    );

typedef SearchNextFunction =
    Future<Res<List<Comic>>> Function(
      String keyword,
      String? next,
      List<String> searchOption,
    );

class SearchPageData {
  /// If this is not null, the default value of search options will be first element.
  final List<SearchOptions>? searchOptions;

  final SearchFunction? loadPage;

  final SearchNextFunction? loadNext;

  const SearchPageData(this.searchOptions, this.loadPage, this.loadNext);
}

class SearchOptions {
  final LinkedHashMap<String, String> options;

  final String label;

  final String type;

  final String? defaultVal;

  const SearchOptions(this.options, this.label, this.type, this.defaultVal);

  String get defaultValue => defaultVal ?? options.keys.firstOrNull ?? "";
}

typedef CategoryComicsLoader =
    Future<Res<List<Comic>>> Function(
      String category,
      String? param,
      List<String> options,
      int page,
    );

typedef CategoryOptionsLoader =
    Future<Res<List<CategoryComicsOptions>>> Function(
      String category,
      String? param,
    );

class CategoryComicsData {
  /// options
  final List<CategoryComicsOptions>? options;

  final CategoryOptionsLoader? optionsLoader;

  /// [category] is the one clicked by the user on the category page.
  ///
  /// if [BaseCategoryPart.categoryParams] is not null, [param] will be not null.
  ///
  /// [Res.subData] should be maxPage or null if there is no limit.
  final CategoryComicsLoader load;

  final RankingData? rankingData;

  const CategoryComicsData({
    this.options,
    this.optionsLoader,
    required this.load,
    this.rankingData,
  });
}

class RankingData {
  final Map<String, String> options;

  final Future<Res<List<Comic>>> Function(String option, int page)? load;

  final Future<Res<List<Comic>>> Function(String option, String? next)?
  loadWithNext;

  const RankingData(this.options, this.load, this.loadWithNext);
}

class CategoryComicsOptions {
  // The label will not be displayed if it is empty.
  final String label;

  /// Use a [LinkedHashMap] to describe an option list.
  /// key is for loading comics, value is the name displayed on screen.
  /// Default value will be the first of the Map.
  final LinkedHashMap<String, String> options;

  /// If [notShowWhen] contains category's name, the option will not be shown.
  final List<String> notShowWhen;

  final List<String>? showWhen;

  const CategoryComicsOptions(
    this.label,
    this.options,
    this.notShowWhen,
    this.showWhen,
  );
}

class LinkHandler {
  final List<String> domains;

  final String? Function(String url) linkToId;

  const LinkHandler(this.domains, this.linkToId);
}

class ArchiveDownloader {
  final Future<Res<List<ArchiveInfo>>> Function(String cid) getArchives;

  final Future<Res<String>> Function(String cid, String aid) getDownloadUrl;

  const ArchiveDownloader(this.getArchives, this.getDownloadUrl);
}
