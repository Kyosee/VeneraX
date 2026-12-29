import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/comic_details_cache.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_translation/pre_translation_tasks.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/source_platform.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/utils/translations.dart';

typedef _ComicMetadata = ({String title, String cover});

class _TranslationComicEntry {
  const _TranslationComicEntry({
    required this.sourceKey,
    required this.comicId,
    required this.title,
    required this.cover,
    this.translated,
  });

  final String sourceKey;
  final String comicId;
  final String title;
  final String cover;
  final StoredTranslationComic? translated;
}

final _metadataHydrationInFlight = <String>{};

/// Resolves missing titles, covers and chapter names for rows imported from a
/// database version that only stored page keys. The result is persisted so the
/// home card, the library page and the chapter picker all share the same data.
Future<void> hydrateTranslatedComicMetadata() async {
  for (var item in ImageTranslationService.translatedComics) {
    var storedChapters = TranslationStore().chaptersFor(
      item.sourceKey,
      item.comicId,
      sourceLang: item.sourceLang,
      targetLang: item.targetLang,
      dialogueOnly: item.dialogueOnly,
    );
    var needsChapterNames = storedChapters.any(
      (chapter) => chapter.identity.chapterTitle.isEmpty,
    );
    if (item.title.isNotEmpty && item.cover.isNotEmpty && !needsChapterNames) {
      continue;
    }
    var key = '${item.sourceKey}\u0000${item.comicId}';
    if (!_metadataHydrationInFlight.add(key)) continue;
    try {
      LocalComic? local;
      if (LocalManager().isInitialized) {
        local = LocalManager().find(
          item.sourceKey,
          ComicType.fromKey(item.sourceKey),
        );
      }
      if (local != null) {
        TranslationStore().updateComicMetadata(
          item.sourceKey,
          item.comicId,
          comicTitle: local.title,
          comicCover: local.cover,
          chapterTitles: local.chapters?.allChapters ?? {},
        );
        continue;
      }
      var cached = ComicDetailsCache().find(item.sourceKey, item.comicId);
      if (cached != null) {
        TranslationStore().updateComicMetadata(
          item.sourceKey,
          item.comicId,
          comicTitle: cached.title,
          comicCover: cached.cover,
          chapterTitles: cached.chapters?.allChapters ?? {},
        );
        continue;
      }
      var source = ComicSource.find(item.sourceKey);
      if (source?.loadComicInfo == null) {
        _metadataHydrationInFlight.remove(key);
        continue;
      }
      var details = (await source!.loadComicInfo!(item.comicId)).data;
      ComicDetailsCache().update(item.sourceKey, item.comicId, details);
      TranslationStore().updateComicMetadata(
        item.sourceKey,
        item.comicId,
        comicTitle: details.title,
        comicCover: details.cover,
        chapterTitles: details.chapters?.allChapters ?? {},
      );
    } catch (e, s) {
      _metadataHydrationInFlight.remove(key);
      debugPrint('Failed to hydrate translated comic metadata: $e\n$s');
    }
  }
}

class TranslatedComicsPage extends StatefulWidget {
  const TranslatedComicsPage({super.key});

  @override
  State<TranslatedComicsPage> createState() => _TranslatedComicsPageState();
}

class _TranslatedComicsPageState extends State<TranslatedComicsPage>
    with SingleTickerProviderStateMixin {
  var keyword = '';
  final searchController = TextEditingController();
  late final TabController _tabController;
  final _sources = Listenable.merge([
    TranslationStore(),
    ImageTranslationService.instance,
    HistoryManager(),
    ReadLaterManager(),
    LocalManager(),
    LocalFavoritesManager(),
  ]);
  List<_TranslationComicEntry>? _entries;

  bool get _showTranslated => _tabController.index == 0;

  @override
  void initState() {
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
    _sources.addListener(_reload);
    unawaited(_hydrateMetadata());
    super.initState();
  }

  @override
  void dispose() {
    _sources.removeListener(_reload);
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    searchController.dispose();
    super.dispose();
  }

  void _reload() {
    _entries = null;
    if (mounted) setState(() {});
  }

  void _onTabChanged() {
    if (!_tabController.indexIsChanging) _reload();
  }

  Future<void> _hydrateMetadata() async {
    await hydrateTranslatedComicMetadata();
  }

  String _key(String sourceKey, String comicId) => '$sourceKey\u0000$comicId';

  Map<String, _ComicMetadata> _knownMetadata() {
    var result = <String, _ComicMetadata>{};
    void add(String sourceKey, String comicId, String title, String cover) {
      var key = _key(sourceKey, comicId);
      var old = result[key];
      result[key] = (
        title: title.isNotEmpty ? title : old?.title ?? '',
        cover: cover.isNotEmpty ? cover : old?.cover ?? '',
      );
    }

    if (HistoryManager().isInitialized) {
      for (var history in HistoryManager().getAll()) {
        add(history.sourceKey, history.id, history.title, history.cover);
      }
    }
    if (ReadLaterManager().isInitialized) {
      for (var item in ReadLaterManager().getAll()) {
        add(item.sourceKey, item.id, item.title, item.cover);
      }
    }
    if (LocalManager().isInitialized) {
      for (var comic in LocalManager().getComics(LocalSortType.defaultSort)) {
        add(comic.sourceKey, comic.id, comic.title, comic.cover);
      }
    }
    return result;
  }

  _ComicMetadata _untranslatedMetadata(
    String sourceKey,
    String comicId,
    _ComicMetadata? known,
  ) {
    var title = known?.title.trim() ?? '';
    var cover = known?.cover.trim() ?? '';
    bool missing() => title.isEmpty || cover.isEmpty;
    void fill(String? name, String? image) {
      if (title.isEmpty) title = name?.trim() ?? '';
      if (cover.isEmpty) cover = image?.trim() ?? '';
    }

    if (!missing() || !ComicDetailsCache.isCacheable(sourceKey)) {
      return (title: title, cover: cover);
    }
    final type = ComicType.fromKey(sourceKey);
    final registered = SourcePlatformResolver.sourceKeyFromLegacyInt(
      type.value,
    );
    final matchesType = registered == null || registered == sourceKey;
    if (matchesType) {
      // find also sees retained progress. Never add a hidden row to the list.
      final history = HistoryManager().find(comicId, type);
      fill(history?.title, history?.cover);
    }
    if (missing()) {
      final cached = ComicDetailsCache.peekTitleAndCover(sourceKey, comicId);
      fill(cached?.title, cached?.cover);
    }
    // The favorites manager notifies us when its membership index is ready.
    // Use it only to skip folder scans. The row still has to match both keys.
    final favorites = LocalFavoritesManager();
    if (missing() && matchesType && favorites.isExist(comicId, type)) {
      try {
        for (final folder in favorites.find(comicId, type)) {
          final item = favorites.getComic(folder, comicId, type);
          fill(item.title, item.cover);
          if (!missing()) break;
        }
      } catch (_) {
        // A damaged favorite must not hide the other cards.
      }
    }
    if (missing()) {
      final source = App.domain.sourceTitleAndCover(
        SourcePlatformResolver.fromSourceKey(sourceKey),
        comicId,
      );
      fill(source?.title, source?.cover);
    }
    return (title: title, cover: cover);
  }

  List<_TranslationComicEntry> _loadEntries() {
    var stored = ImageTranslationService.translatedComics;
    var byKey = <String, _TranslationComicEntry>{};
    var metadata = _knownMetadata();
    for (var item in stored) {
      var known = metadata[_key(item.sourceKey, item.comicId)];
      byKey[_key(item.sourceKey, item.comicId)] = _TranslationComicEntry(
        sourceKey: item.sourceKey,
        comicId: item.comicId,
        title: item.title.isNotEmpty ? item.title : known?.title ?? '',
        cover: item.cover.isNotEmpty ? item.cover : known?.cover ?? '',
        translated: item,
      );
    }
    if (!_showTranslated) {
      for (var rawKey in ImageTranslationService.enabledComicKeys) {
        var separator = rawKey.lastIndexOf('@');
        if (separator <= 0 || separator == rawKey.length - 1) continue;
        var comicId = rawKey.substring(0, separator);
        var sourceKey = rawKey.substring(separator + 1);
        var key = _key(sourceKey, comicId);
        if (byKey.containsKey(key)) continue;
        final known = _untranslatedMetadata(sourceKey, comicId, metadata[key]);
        byKey[key] = _TranslationComicEntry(
          sourceKey: sourceKey,
          comicId: comicId,
          title: known.title,
          cover: known.cover,
        );
      }
    }
    return byKey.values
        .where((item) => (item.translated != null) == _showTranslated)
        .toList();
  }

  List<_TranslationComicEntry> get _allItems {
    // Search the current tab without repeating local lookups on every key.
    final entries = _entries ??= _loadEntries();
    var query = keyword.trim().toLowerCase();
    return entries.where((item) {
      if (query.isEmpty) return true;
      var source = ComicSource.find(item.sourceKey)?.name ?? item.sourceKey;
      return item.title.toLowerCase().contains(query) ||
          item.comicId.toLowerCase().contains(query) ||
          source.toLowerCase().contains(query);
    }).toList()..sort((a, b) {
      var aTime =
          a.translated?.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      var bTime =
          b.translated?.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bTime.compareTo(aTime);
    });
  }

  Comic _asComic(_TranslationComicEntry item) {
    var title = item.title.isEmpty ? item.comicId : item.title;
    return Comic(
      title,
      item.cover,
      item.comicId,
      ComicSource.find(item.sourceKey)?.name,
      const [],
      '',
      item.sourceKey,
      null,
      null,
    );
  }

  Future<void> _openDetails(_TranslationComicEntry item) async {
    await context.to(
      () => ComicPage(
        id: item.comicId,
        sourceKey: item.sourceKey,
        cover: item.cover.isEmpty ? null : item.cover,
        title: item.title.isEmpty ? null : item.title,
      ),
    );
    // The details cache can change without a history or translation write.
    if (mounted) _reload();
  }

  void _delete(StoredTranslationComic comic) {
    showConfirmDialog(
      context: context,
      title: 'Delete these translations for this comic?'.tl,
      content:
          'This deletes this comic’s translated text and rendered pages for the selected languages and text scope. The glossary is kept.'
              .tl,
      btnColor: context.colorScheme.error,
      onConfirm: () async {
        final config = comic.config;
        final manager = PreTranslationTaskManager.instance;
        for (final task in manager.currentTasks.toList()) {
          if (task.matchesScope(comic.comicId, comic.sourceKey, config)) {
            manager.cancel(task.id);
          }
        }
        await ImageTranslationService.instance.retranslate(
          comic.comicId,
          comic.sourceKey,
          config: config,
        );
        manager.resetComicStatus(
          comic.comicId,
          comic.sourceKey,
          config: config,
        );
        if (mounted) {
          setState(() {});
          App.rootContext.showMessage(
            message: 'Translation results cleared'.tl,
          );
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    var items = _allItems;
    var comics = items.map(_asComic).toList();
    return Scaffold(
      body: SmoothCustomScrollView(
        scrollbarTopPadding: context.padding.top + 56,
        slivers: [
          SliverAppbar(title: Text('Translation Library'.tl)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: AppSearchField(
                controller: searchController,
                onChanged: (value) => setState(() => keyword = value),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Material(
              child: AppTabBar(
                controller: _tabController,
                tabs: [
                  Tab(text: 'Translated'.tl),
                  Tab(text: 'Not translated'.tl),
                ],
              ),
            ),
          ),
          if (comics.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  ImageTranslationService.translatedComics.isEmpty &&
                          ImageTranslationService.enabledComicKeys.isEmpty
                      ? 'No translation entries'.tl
                      : 'No matching items'.tl,
                  style: ts.s16,
                ),
              ),
            )
          else
            SliverGridComics(
              comics: comics,
              enableHero: false,
              hideBlocked: false,
              badgeBuilder: (comic) {
                var item = items.firstWhere(
                  (entry) =>
                      entry.comicId == comic.id &&
                      entry.sourceKey == comic.sourceKey,
                );
                return item.translated == null
                    ? 'Not translated'.tl
                    : '@count chapters'.tlParams({
                        'count': item.translated!.chapterCount,
                      });
              },
              onTap: (comic, _) {
                var item = items.firstWhere(
                  (entry) =>
                      entry.comicId == comic.id &&
                      entry.sourceKey == comic.sourceKey,
                );
                if (item.translated != null) {
                  openTranslatedChaptersPage(context, item.translated!);
                } else {
                  _openDetails(item);
                }
              },
              menuBuilder: (comic) {
                var item = items.firstWhere(
                  (entry) =>
                      entry.comicId == comic.id &&
                      entry.sourceKey == comic.sourceKey,
                );
                return [
                  MenuEntry(
                    icon: Icons.info_outline_rounded,
                    text: 'Open comic details'.tl,
                    onClick: () => _openDetails(item),
                  ),
                  if (item.translated != null)
                    MenuEntry(
                      icon: Icons.delete_outline_rounded,
                      text: 'Delete all translations'.tl,
                      color: context.colorScheme.error,
                      onClick: () => _delete(item.translated!),
                    ),
                ];
              },
            ),
        ],
      ),
    );
  }
}
