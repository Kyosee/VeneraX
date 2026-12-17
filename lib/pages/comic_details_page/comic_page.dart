import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_view/photo_view.dart';
import 'package:shimmer_animation/shimmer_animation.dart';
import 'package:sliver_tools/sliver_tools.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/translation_progress_surface.dart';
import 'package:venera/pages/tasks_page.dart';
import 'package:venera/components/related_sources_dialog.dart';
import 'package:venera/components/rich_comment_content.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/chapter_duplicates.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_cover_store.dart';
import 'package:venera/foundation/comic_details_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_source/collection_source.dart';
import 'package:venera/foundation/comic_state_repository.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/domain_database.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/favorites_meta.dart';
import 'package:venera/foundation/follow_update_scope.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_translation/pre_translation_tasks.dart';
import 'package:venera/foundation/image_translation/llm_translator.dart';
import 'package:venera/foundation/image_translation/translation_config.dart';
import 'package:venera/foundation/image_translation/translation_models.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/image_provider/history_image_provider.dart';
import 'package:venera/foundation/image_provider/local_comic_image.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/download.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/network/cache.dart';
import 'package:venera/pages/aggregated_search_page.dart';
import 'package:venera/pages/comic_collection_edit_page.dart';
import 'package:venera/pages/comic_details_page/chapter_order_editor.dart';
import 'package:venera/pages/comic_details_page/glossary_editor.dart';
import 'package:venera/pages/comic_details_page/related_sources_section.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/webdav_migration_dialog.dart';
import 'package:venera/pages/search_result_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/file_type.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/local_comic_scanner.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';
import 'dart:math' as math;

part 'comments_page.dart';

part 'chapters.dart';

part 'thumbnails.dart';

part 'favorite.dart';

part 'comments_preview.dart';

part 'actions.dart';

part 'cover_viewer.dart';

part 'download_chapter_picker.dart';

part 'pre_translate_chapter_picker.dart';

part 'translation_workspace.dart';

part 'translation_workspace_layout.dart';

const double _comicDetailsWideBreakpoint = 760;

double _comicDetailsPageInset(BuildContext context) {
  // 主区域自适应窗口宽度：只保留基础边距，不再把内容夹在固定最大宽度内，
  // 避免宽屏/大分辨率下两侧留出大片空白。
  return context.width < 700 ? 12.0 : 24.0;
}

/// Chooses the cover image provider for the comic detail header / viewer.
///
/// A pure local import ([ComicType.local]) stores a relative cover path such as
/// "cover.jpg" and has no network source able to turn it into a URL, so routing
/// it through the cached/network loader fails with "relative URL without a
/// base" (issue #38). Such covers load straight from the comic's own files —
/// the same way the local library grid does. Downloaded comics keep a
/// resolvable network source, so they continue using the cached/network path.
/// A collection's cover always comes from its configuration, never from the
/// cover the caller navigated with: that one was frozen when the tile was built
/// (or when the comic was favourited), so changing the custom cover — or
/// reordering members, which changes whose cover is borrowed — left the detail
/// page showing a different image than the list it was opened from.
ImageProvider comicDetailCoverProvider({
  required String sourceKey,
  required String id,
  required String cover,
  required LocalComic? localComic,
}) {
  final custom = ComicCoverStore.fileFor(ComicCoverStore.reference(sourceKey, id));
  if (custom != null) return CachedImageProvider('file://${custom.path}');
  if (ComicCollectionStore.isCollectionSourceKey(sourceKey)) {
    final current = ComicCollectionStore.find(id)?.displayCover;
    return CachedImageProvider(
      current?.isNotEmpty == true ? current! : cover,
      sourceKey: sourceKey,
      cid: id,
    );
  }
  if (localComic != null && localComic.comicType == ComicType.local) {
    return LocalComicImageProvider(localComic);
  }
  return CachedImageProvider(cover, sourceKey: sourceKey, cid: id);
}

class ComicPage extends StatefulWidget {
  const ComicPage({
    super.key,
    required this.id,
    required this.sourceKey,
    this.cover,
    this.title,
    this.heroID,
  });

  final String id;

  final String sourceKey;

  final String? cover;

  final String? title;

  final Object? heroID;

  @override
  State<ComicPage> createState() => _ComicPageState();
}

class _ComicPageState extends LoadingState<ComicPage, ComicDetails>
    with _ComicPageActions {
  @override
  History? history;

  bool showAppbarTitle = false;

  var scrollController = ScrollController();

  bool isDownloaded = false;

  bool showFAB = false;

  String? detailsLoadError;

  bool _detailsRefreshing = false;

  Future<bool>? _detailsRefreshFuture;

  int _detailsRefreshGeneration = 0;

  int _coverRefreshVersion = 0;

  bool _hasLoadedDetails = false;
  final _chapterSectionKey = GlobalKey();

  @override
  bool get hasReadableDetails => _hasLoadedDetails;

  @override
  void revealChapters() {
    final target = _chapterSectionKey.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 250),
      );
    }
  }

  @override
  Future<bool> ensureDetailsForReading({bool refresh = false}) async {
    if (!refresh && hasReadableDetails) return true;
    final running = _detailsRefreshFuture;
    bool success = false;
    if (running != null) {
      success = await running;
    } else if (widget.sourceKey == 'local' && _localComic != null) {
      success = await _refreshLocalDetails(_localComic!);
    } else {
      final source = ComicSource.find(widget.sourceKey);
      if (source?.loadComicInfo != null) {
        success = await _refreshNetworkDetails(source!);
      }
    }
    if (!mounted) return false;
    if (!success || !hasReadableDetails) {
      context.showMessage(message: (detailsLoadError ?? 'Network error').tl);
      return false;
    }
    _onHistoryChanged();
    return true;
  }

  String get _coverUrl =>
      comic.cover.isNotEmpty ? comic.cover : widget.cover ?? '';

  @override
  bool get isDetailsLoading => _detailsRefreshing;

  /// The backing local-library comic for this page, when there is one. Lets the
  /// cover load directly from disk for pure local imports (issue #38).
  LocalComic? _localComic;

  bool descriptionExpanded = false;

  /// Set when the user chooses to view a comic that matched their tag blocklist,
  /// so the notice doesn't come back while the page is open.
  bool _blockOverridden = false;

  final ComicStateRepository _comicStateRepository =
      const ComicStateRepository();

  /// The comic id this page works with. A local id synced from another device
  /// resolves to this device's copy of the comic (issue #348).
  late final String _id = _resolveComicId();

  String _resolveComicId() {
    if (widget.sourceKey != 'local') return widget.id;
    final state = _comicStateRepository.load(widget.sourceKey, widget.id);
    return state.localComic?.id ?? widget.id;
  }

  List<DomainComicSourceLink> _relatedSourceLinks = const [];
  bool _relatedSourcesLoaded = false;

  @override
  void onReadEnd() {
    _onHistoryChanged();
  }

  void _onHistoryChanged() {
    if (!mounted) return;
    history = _comicStateRepository.load(widget.sourceKey, _id).history;
    update();
  }

  @override
  Widget buildLoading() {
    return _ComicPageLoadingPlaceHolder(
      cover: widget.cover,
      title: widget.title,
      sourceKey: widget.sourceKey,
      cid: _id,
      heroID: widget.heroID,
    );
  }

  @override
  Widget buildError() {
    final isDownloaded = LocalManager().isDownloaded(
      _id,
      ComicType.fromKey(widget.sourceKey),
    );

    // 构建基本的操作按钮
    final actions = <Widget>[];

    // 如果已下载，显示阅读按钮
    if (isDownloaded) {
      actions.add(
        FilledButton.tonal(
          child: Text("Read".tl),
          onPressed: () {
            final localComic = _comicStateRepository
                .load(widget.sourceKey, _id)
                .localComic;
            if (localComic == null) {
              context.showMessage(message: "Local comic not found".tl);
              return;
            }
            localComic.read();
          },
        ),
      );
    }

    // 查询已关联的源
    List<DomainComicSourceLink> relatedLinks = [];
    if (_comicStateRepository.isDomainReady) {
      try {
        // 构建一个临时的 Comic 对象用于查询
        final tempComic = Comic(
          widget.title ?? '',
          widget.cover ?? '',
          _id,
          null,
          null,
          '',
          widget.sourceKey,
          null,
          null,
        );
        relatedLinks = _comicStateRepository
            .relatedSourcesFor(tempComic)
            .where((link) => link.status == 'accepted')
            .toList();
      } catch (e) {
        // 忽略错误，继续显示基本错误页面
      }
    }

    return NetworkError(
      message: error!,
      retry: retry,
      action: actions.isEmpty
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: actions
                  .map(
                    (action) => Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: action,
                    ),
                  )
                  .toList(),
            ),
      relatedLinks: relatedLinks,
      comic: widget.title != null || widget.cover != null
          ? Comic(
              widget.title ?? _id,
              widget.cover ?? '',
              _id,
              null,
              null,
              '',
              widget.sourceKey,
              null,
              null,
            )
          : null,
    );
  }

  @override
  void initState() {
    scrollController.addListener(onScroll);
    HistoryManager().addListener(_onHistoryChanged);
    ComicCollectionStore.changes.addListener(_onCollectionChanged);
    ComicCoverStore.changes.addListener(update);
    PreTranslationTaskManager.instance.addListener(update);
    // The per-comic translation toggle lives in the service; listen so the
    // pre-translate button appears/disappears the moment it changes.
    ImageTranslationService.instance.addListener(update);
    super.initState();
  }

  @override
  void dispose() {
    scrollController.removeListener(onScroll);
    HistoryManager().removeListener(_onHistoryChanged);
    ComicCollectionStore.changes.removeListener(_onCollectionChanged);
    ComicCoverStore.changes.removeListener(update);
    PreTranslationTaskManager.instance.removeListener(update);
    ImageTranslationService.instance.removeListener(update);
    super.dispose();
  }

  @override
  void update() {
    if (!mounted) return;
    setState(() {});
  }

  void _onCollectionChanged() {
    if (mounted &&
        ComicCollectionStore.isCollectionSourceKey(widget.sourceKey)) {
      setState(() {});
    }
  }

  ComicCollection? get _collection => ComicCollectionStore.find(_id);

  void _toggleCollectionDetailMode() {
    final collection = _collection;
    if (collection == null) return;
    final mode =
        ComicCollectionStore.detailDisplayMode ==
            CollectionDetailDisplayMode.chapters
        ? CollectionDetailDisplayMode.covers
        : CollectionDetailDisplayMode.chapters;
    ComicCollectionStore.setDetailDisplayMode(mode);
    ComicSourceManager().refreshCollectionSources();
  }

  @override
  void reloadDetails() {
    if (!mounted) return;
    final source = ComicSource.find(widget.sourceKey);
    if (source == null || source.loadComicInfo == null) return;
    unawaited(_refreshNetworkDetails(source, supersede: true));
  }

  @override
  ComicDetails get comic => data!;

  void onScroll() {
    var offset =
        scrollController.position.pixels -
        scrollController.position.minScrollExtent;
    var showFAB = offset > 0;
    if (showFAB != this.showFAB) {
      setState(() {
        this.showFAB = showFAB;
      });
    }
    if (offset > 100) {
      if (!showAppbarTitle) {
        setState(() {
          showAppbarTitle = true;
        });
      }
    } else {
      if (showAppbarTitle) {
        setState(() {
          showAppbarTitle = false;
        });
      }
    }
  }

  @override
  Widget buildContent(BuildContext context, ComicDetails data) {
    // The comic grids can only filter on the tags a list item happens to carry,
    // and most sources send none — tags arrive with the details request. This is
    // the first point where the full tag set is known, so it is where a blocked
    // tag actually takes effect.
    if (!_blockOverridden) {
      var blockedTag = blockedTagOf(data.plainTags);
      if (blockedTag != null) {
        return _buildBlockedGate(blockedTag);
      }
    }

    final horizontalInset = _comicDetailsPageInset(context);

    Widget inset(Widget sliver) {
      return SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: horizontalInset),
        sliver: sliver,
      );
    }

    return Scaffold(
      floatingActionButton: showFAB
          ? FloatingActionButton(
              onPressed: () {
                scrollController.animateTo(
                  0,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.ease,
                );
              },
              child: const Icon(Icons.arrow_upward),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _refreshComicDetails,
        child: SmoothCustomScrollView(
          controller: scrollController,
          physics: App.isDesktop ? null : const AlwaysScrollableScrollPhysics(),
          // The SliverAppbar scrolls with the content, so inset the thumb by the
          // top bar height to clear it.
          scrollbarTopPadding: context.padding.top + 56,
          slivers: [
            ...buildTitle(horizontalInset),
            inset(buildActions()),
            inset(buildRelatedSources()),
            inset(buildDescription()),
            inset(buildChapters()),
            inset(buildComments()),
            inset(buildThumbnails()),
            inset(buildRecommend()),
            SliverPadding(
              padding: EdgeInsets.only(
                bottom: context.padding.bottom + 80,
              ), // Add additional padding for FAB
            ),
          ],
        ),
      ),
    );
  }

  Widget buildRelatedSources() {
    if (ComicCollectionStore.isCollectionSourceKey(comic.sourceKey) ||
        !_comicStateRepository.isDomainReady) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    if (!_relatedSourcesLoaded) {
      _loadRelatedSources();
    }
    final currentComicId = _comicStateRepository
        .identityFor(comic.sourceKey, comic.id)
        .comicId;
    return SliverToBoxAdapter(
      child: ComicRelatedSourcesSection(
        links: _relatedSourceLinks,
        currentComicId: currentComicId,
        onManage: _showRelatedSourcesManager,
        onOpenSource: _openRelatedSource,
      ),
    );
  }

  Comic _detailComic() => Comic(
    comic.title,
    comic.cover,
    comic.id,
    comic.subTitle,
    comic.plainTags,
    comic.description ?? '',
    comic.sourceKey,
    comic.maxPage,
    null,
  );

  @override
  void _showBlockingMatches() {
    final favorites = LocalFavoritesManager();
    final id = comic.id;
    final type = comic.comicType;
    // Favorites and follow updates can keep metadata older than the detail page.
    final entries = [
      _detailComic(),
      for (final folder in favorites.find(id, type))
        favorites.getComic(folder, id, type),
      ...favorites.getComicsWithUpdatesInfoIn(
        FollowUpdateScope.folders(),
        onlyComic: (id: id, type: type),
      ),
    ];
    final words = entries.expand(matchingBlockedWords).toSet();
    final tags = entries.expand((item) => matchingBlockedTags(item.tags)).toSet();
    showDialog<void>(
      context: context,
      builder: (context) => ContentDialog(
        title: 'Matched blocking rules'.tl,
        tone: DialogTone.info,
        icon: Icons.info_outline,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (words.isEmpty && tags.isEmpty)
              Text('No matching blocking rules'.tl),
            if (words.isNotEmpty) ...[
              Text('Keyword blocking'.tl, style: Theme.of(context).textTheme.titleSmall),
              SelectableText(words.join('\n')),
            ],
            if (words.isNotEmpty && tags.isNotEmpty) const SizedBox(height: 16),
            if (tags.isNotEmpty) ...[
              Text('Tag blocking'.tl, style: Theme.of(context).textTheme.titleSmall),
              SelectableText(tags.join('\n')),
            ],
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close'.tl),
          ),
        ],
      ),
    );
  }

  void _loadRelatedSources() {
    _relatedSourcesLoaded = true;
    if (ComicCollectionStore.isCollectionSourceKey(comic.sourceKey) ||
        !_comicStateRepository.isDomainReady) {
      _relatedSourceLinks = const [];
      return;
    }
    _relatedSourceLinks = _comicStateRepository.relatedSourcesFor(
      _detailComic(),
    );
  }

  @override
  Future<void> _showRelatedSourcesManager() async {
    await showRelatedSourcesDialog(context, _detailComic());
    if (!mounted) return;
    setState(_loadRelatedSources);
  }

  void _openRelatedSource(DomainComicSourceLink link) {
    final sourceKey = sourceKeyFromRelatedPlatformId(link.platformId);
    context.to(
      () => ComicPage(
        id: link.sourceComicId,
        sourceKey: sourceKey,
        cover: link.comicCoverUri,
        title: link.comicTitle,
      ),
    );
  }

  /// Shown in place of the details when one of the comic's tags is on the
  /// blocklist. It is a gate rather than a hard refusal: the user set the rule
  /// and may still have opened the comic on purpose.
  Widget _buildBlockedGate(String tag) {
    return Scaffold(
      appBar: Appbar(title: const Text("")),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.block, size: 48, color: context.colorScheme.outline),
            const SizedBox(height: 16),
            Text("Blocked comic".tl, style: ts.s18),
            const SizedBox(height: 8),
            Text(
              "Matched blocked tag: @tag".tlParams({
                "tag": tag.translateTagIfNeed,
              }),
              style: ts.s14.withColor(context.colorScheme.outline),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            TextButton(
              onPressed: _showBlockingMatches,
              child: Text('Matched blocking rules'.tl),
            ),
            Button.outlined(
              onPressed: () => setState(() => _blockOverridden = true),
              child: Text("View anyway".tl),
            ),
          ],
        ).paddingHorizontal(32),
      ),
    );
  }

  @override
  Future<Res<ComicDetails>> loadData() async {
    _hasLoadedDetails = false;
    var state = _comicStateRepository.load(widget.sourceKey, _id);
    var localComic = state.localComic;

    // Local-first: if the comic is already in the local library (whether a
    // purely local import or downloaded from a source), show its details
    // immediately so it opens instantly and can be read offline. The network
    // fetch (if a source is available) still runs in the background to enrich
    // comments/recommendations.
    if (localComic != null) {
      _comicStateRepository.mirrorLocalComic(localComic);
      _localComic = localComic;
      isAddToLocalFav = state.isLocalFavorite;
      history = state.history;
      detailsLoadError = null;
      var comicSource = ComicSource.find(widget.sourceKey);
      // A multi-chapter comic on disk may hold only some chapters; keep the
      // download entry while a source can still fetch the rest.
      isDownloaded = localComic.chapters == null || comicSource == null;
      if (comicSource != null && comicSource.loadComicInfo != null) {
        scheduleMicrotask(() => _refreshNetworkDetails(comicSource));
      }
      _hasLoadedDetails = true;
      return Res(_localDetails(localComic, state));
    }

    if (widget.sourceKey == 'local') {
      return const Res.error('Local comic not found');
    }

    isAddToLocalFav = state.isLocalFavorite;
    history = state.history;
    detailsLoadError = null;
    var comicSource = ComicSource.find(widget.sourceKey);
    if (comicSource == null || comicSource.loadComicInfo == null) {
      detailsLoadError = 'Comic source not found';
      return Res(_fallbackDetails(state));
    }
    // Return local data immediately, fetch network data in background
    scheduleMicrotask(() => _refreshNetworkDetails(comicSource));
    // Cached details from an earlier visit render the chapter list (and group
    // tabs) instantly; the background fetch above refreshes them.
    final cached = ComicDetailsCache().find(widget.sourceKey, _id);
    if (cached != null) {
      _hasLoadedDetails = true;
      return Res(cached);
    }
    return Res(_fallbackDetails(state));
  }

  ComicDetails _localDetails(LocalComic localComic, ComicState state) {
    var tagsMap = <String, List<String>>{};
    for (var tag in localComic.tags) {
      var parts = tag.split(':');
      var key = parts.length > 1 ? parts.first : 'Tags';
      var value = parts.length > 1 ? parts.sublist(1).join(':') : tag;
      tagsMap.putIfAbsent(key, () => []).add(value);
    }
    return ComicDetails.fromJson({
      'title': localComic.title,
      'subtitle': localComic.subtitle,
      'cover': localComic.cover,
      'description': localComic.description,
      'tags': tagsMap,
      'chapters': localComic.chapters?.toJson(),
      'sourceKey': widget.sourceKey,
      'comicId': _id,
      'thumbnails': null,
      'recommend': null,
      'isFavorite': state.isLocalFavorite,
      'subId': null,
      'likesCount': null,
      'isLiked': null,
      'commentCount': null,
      'uploader': null,
      'uploadTime': null,
      'updateTime': null,
      'url': null,
      'stars': null,
      'maxPage': null,
      'comments': null,
    });
  }

  /// Re-attempt the background network fetch after it failed (issue #105).
  /// Useful when the user switched networks and wants to reload chapters
  /// without leaving and re-entering the page.
  void retryLoadDetails() {
    var source = ComicSource.find(widget.sourceKey);
    if (source == null || source.loadComicInfo == null) return;
    unawaited(_refreshNetworkDetails(source));
  }

  Future<void> _refreshComicDetails() async {
    // Wait for an in-flight background load before invalidating and reloading
    // the cover requested by pull-to-refresh.
    final running = _detailsRefreshFuture;
    if (running != null) await running;
    if (!mounted) return;
    final localComic =
        _localComic ??
        _comicStateRepository.load(widget.sourceKey, _id).localComic;
    final bool success;
    if (widget.sourceKey == 'local' ||
        localComic?.comicType == ComicType.local) {
      success = localComic != null && await _refreshLocalDetails(localComic);
    } else {
      final source = ComicSource.find(widget.sourceKey);
      success =
          source != null &&
          source.loadComicInfo != null &&
          await _refreshNetworkDetails(source, refreshCover: true);
    }
    if (!success && mounted) {
      context.showMessage(message: 'Refresh Failed'.tl);
    }
  }

  Future<bool> _startDetailsRefresh(
    Future<bool> Function(int generation) operation, {
    bool supersede = false,
  }) {
    final running = _detailsRefreshFuture;
    if (running != null && !supersede) return running;

    final generation = ++_detailsRefreshGeneration;
    if (mounted) {
      setState(() {
        detailsLoadError = null;
        _detailsRefreshing = true;
      });
    } else {
      detailsLoadError = null;
      _detailsRefreshing = true;
    }

    late Future<bool> future;
    future = operation(generation).whenComplete(() {
      if (!mounted || generation != _detailsRefreshGeneration) return;
      _detailsRefreshFuture = null;
      setState(() {
        _detailsRefreshing = false;
      });
    });
    _detailsRefreshFuture = future;
    return future;
  }

  Future<bool> _refreshNetworkDetails(
    ComicSource source, {
    bool supersede = false,
    bool refreshCover = false,
  }) {
    return _startDetailsRefresh(
      (generation) =>
          _fetchNetworkDetails(source, generation, refreshCover: refreshCover),
      supersede: supersede,
    );
  }

  Future<bool> _refreshLocalDetails(LocalComic current) {
    return _startDetailsRefresh((generation) async {
      try {
        final directory = Directory(current.baseDir);
        if (!await directory.exists()) {
          detailsLoadError = 'Local path not found'.tl;
          return false;
        }
        final refreshed = await scanLocalComicDirectory(
          directory,
          previous: current,
          rejectExisting: false,
        );
        if (refreshed == null) {
          detailsLoadError = 'Invalid Comic'.tl;
          return false;
        }
        if (!mounted || generation != _detailsRefreshGeneration) return false;

        await LocalComicImageProvider(current).evict();
        LocalManager().replaceLocalComic(refreshed);
        final state = _comicStateRepository.load(widget.sourceKey, _id);
        if (!mounted || generation != _detailsRefreshGeneration) return false;
        setState(() {
          _localComic = refreshed;
          data = _localDetails(refreshed, state);
          _hasLoadedDetails = true;
          detailsLoadError = null;
        });
        return true;
      } catch (error, stackTrace) {
        Log.error('Local Comic Refresh', error, stackTrace);
        if (generation == _detailsRefreshGeneration) {
          detailsLoadError = error.toString();
        }
        return false;
      }
    });
  }

  Future<bool> _fetchNetworkDetails(
    ComicSource source,
    int generation, {
    bool refreshCover = false,
  }) async {
    int retryCount = 0;
    String lastError = 'Load failed';
    while (retryCount < 3) {
      try {
        final res = await source.loadComicInfo!(_id);
        if (!mounted || generation != _detailsRefreshGeneration) return false;
        if (res.success) {
          if (refreshCover) {
            final provider = comicDetailCoverProvider(
              sourceKey: widget.sourceKey,
              id: _id,
              cover: res.data.cover.isNotEmpty ? res.data.cover : _coverUrl,
              localComic: _localComic,
            );
            if (provider is CachedImageProvider) await provider.refresh();
            if (history != null) await HistoryImageProvider(history!).evict();
            if (!mounted || generation != _detailsRefreshGeneration) {
              return false;
            }
          }
          detailsLoadError = null;
          setState(() {
            data = res.data;
            _hasLoadedDetails = true;
            if (refreshCover) _coverRefreshVersion++;
          });
          ComicDetailsCache().update(widget.sourceKey, _id, res.data);
          await _comicStateRepository.updateStoredSourceMetadata(
            _id,
            ComicType.fromKey(widget.sourceKey),
            res.data,
          );
          if (!mounted || generation != _detailsRefreshGeneration) return false;
          await onDataLoaded();
          return true;
        }
        lastError = res.errorMessage ?? lastError;
        retryCount++;
        if (retryCount < 3) {
          await Future.delayed(const Duration(milliseconds: 200));
        }
      } catch (error) {
        if (!mounted || generation != _detailsRefreshGeneration) return false;
        lastError = error.toString();
        retryCount++;
        if (retryCount < 3) {
          await Future.delayed(const Duration(milliseconds: 200));
        }
      }
    }
    if (!mounted || generation != _detailsRefreshGeneration) return false;
    detailsLoadError = lastError;
    return false;
  }

  ComicDetails _fallbackDetails(ComicState state) {
    return ComicDetails.fromJson({
      'title': state.title ?? widget.title ?? _id,
      'subtitle': null,
      'cover': state.cover ?? widget.cover ?? '',
      'description': null,
      'tags': <String, List<String>>{},
      'chapters': null,
      'sourceKey': widget.sourceKey,
      'comicId': _id,
      'thumbnails': null,
      'recommend': null,
      'isFavorite': state.isLocalFavorite,
      'subId': null,
      'likesCount': null,
      'isLiked': null,
      'commentCount': null,
      'uploader': null,
      'uploadTime': null,
      'updateTime': null,
      'url': null,
      'stars': null,
      'maxPage': null,
      'comments': null,
    });
  }

  @override
  Future<void> onDataLoaded() async {
    _comicStateRepository.mirrorComicDetails(comic);
    _loadRelatedSources();
    TranslationStore().updateComicMetadata(
      comic.sourceKey,
      comic.comicId,
      comicTitle: comic.title,
      comicCover: comic.cover,
      chapterTitles: comic.chapters?.allChapters ?? const {},
    );
    isLiked = comic.isLiked ?? false;
    isFavorite = comic.isFavorite ?? false;
    // For sources with multi-folder favorites, prefer querying folders to get accurate favorite status
    // Some sources may not set isFavorite reliably when multi-folder is enabled
    final source = ComicSource.find(comic.sourceKey);
    if (source?.favoriteData?.loadFolders != null && source!.isLogged) {
      var res = await source.favoriteData!.loadFolders!(comic.id);
      if (!res.error) {
        if (res.subData is List) {
          var list = List<String>.from(res.subData);
          isFavorite = list.isNotEmpty;
          update();
        }
      }
    }
    if (comic.chapters == null) {
      isDownloaded = LocalManager().isDownloaded(comic.id, comic.comicType, 0);
    }
  }

  Iterable<Widget> buildTitle(double horizontalInset) sync* {
    yield SliverAppbar(
      title: AnimatedOpacity(
        opacity: showAppbarTitle ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 200),
        child: Text(comic.title),
      ),
      actions: [
        if (ComicCollectionStore.isCollectionSourceKey(widget.sourceKey))
          IconButton(
            icon: Icon(
              ComicCollectionStore.detailDisplayMode ==
                      CollectionDetailDisplayMode.covers
                  ? Icons.view_list_outlined
                  : Icons.grid_view_outlined,
            ),
            tooltip:
                (ComicCollectionStore.detailDisplayMode ==
                            CollectionDetailDisplayMode.covers
                        ? 'Show chapters'
                        : 'Show covers')
                    .tl,
            onPressed: _toggleCollectionDetailMode,
          ),
        if (!isDownloaded)
          IconButton(
            onPressed: download,
            icon: const Icon(Icons.download_outlined),
            tooltip: 'Download'.tl,
          ),
        IconButton(
          onPressed: share,
          icon: const Icon(Icons.share),
          tooltip: 'Share'.tl,
        ),
        if (widget.sourceKey == 'local' ||
            ComicSource.find(widget.sourceKey)?.loadComicInfo != null)
          IconButton(
            onPressed: _detailsRefreshing
                ? null
                : () => unawaited(_refreshComicDetails()),
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh'.tl,
          ),
        IconButton(
          onPressed: showMoreActions,
          icon: const Icon(Icons.more_horiz),
        ),
      ],
    );

    yield SliverPadding(
      padding: EdgeInsets.fromLTRB(horizontalInset, 12, horizontalInset, 0),
      sliver: SliverLazyToBoxAdapter(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= _comicDetailsWideBreakpoint;
            // 宽屏/大分辨率下封面缩小 10%（180 → 162）。
            final coverWidth = isWide
                ? 162.0
                : constraints.maxWidth < 400
                ? 96.0
                : 112.0;
            final coverHeight = coverWidth / 0.72;
            final cover = _buildDetailsCover(coverWidth);
            final summary = _buildComicSummary(isWide);
            // 宽屏时把阅读按钮的高度对齐封面高度，多按钮竖排时均分该高度。
            final readingActions = _buildReadingActions(
              isWide: isWide,
              maxHeight: coverHeight,
            );

            return isWide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      cover,
                      const SizedBox(width: 24),
                      Expanded(child: summary),
                      const SizedBox(width: 24),
                      SizedBox(width: 220, child: readingActions),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          cover,
                          const SizedBox(width: 16),
                          Expanded(child: summary),
                        ],
                      ),
                      const SizedBox(height: 18),
                      readingActions,
                    ],
                  );
          },
        ),
      ),
    );
  }

  Widget _buildDetailsCover(double width) {
    Widget cover = AnimatedImage(
      key: ValueKey(_coverRefreshVersion),
      image: comicDetailCoverProvider(
        sourceKey: comic.sourceKey,
        id: comic.id,
        cover: _coverUrl,
        localComic: _localComic,
      ),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
    );
    // Same marker the list tiles carry, for the page the user actually opens to
    // check before filing a comic a second time (#279).
    if (!_isCollection &&
        appdata.settings['showCollectionStatusOnTile'] == true) {
      cover = Stack(
        fit: StackFit.expand,
        children: [
          cover,
          Positioned(
            right: 6,
            top: 6,
            child: CollectionMemberMarker(
              sourceKey: comic.sourceKey,
              comicId: comic.id,
              size: 16,
              padding: 4,
            ),
          ),
        ],
      );
    }
    return GestureDetector(
      onTap: () => _viewCover(context),
      onLongPress: () => _saveCover(context),
      child: Hero(
        tag: "cover${widget.heroID}",
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(width: width, height: width / 0.72, child: cover),
        ),
      ),
    );
  }

  Widget _buildComicSummary(bool isWide) {
    final chapterProgress = _comicStateRepository.chapterProgressFromDetails(
      comic,
      history,
    );
    final titleStyle =
        (isWide
                ? Theme.of(context).textTheme.titleLarge
                : Theme.of(context).textTheme.titleMedium)
            ?.copyWith(height: 1.2);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(comic.title, style: titleStyle),
        if (comic.subTitle?.trim().isNotEmpty == true) ...[
          const SizedBox(height: 6),
          SelectableText(
            comic.subTitle!,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: context.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 12),
        ComicDescription(
          title: comic.title,
          subtitle:
              comic.findAuthor() ?? comic.subTitle ?? comic.uploader ?? '',
          description: comic.description ?? '',
          badge: ComicSource.find(comic.sourceKey)?.name,
          tags: comic.plainTags,
          maxLines: isWide ? 5 : 4,
          enableTranslate:
              ComicSource.find(comic.sourceKey)?.enableTagsTranslate ?? false,
          rating: comic.stars,
          updateText: comic.findUpdateTime() ?? comic.updateTime,
          progressText: chapterProgress.currentTitle ?? history?.description,
          pagesText: comic.maxPage?.toString(),
          showTitle: false,
          showDescription: false,
          onTapAuthor: (author, namespace) {
            onTapTag(author, namespace ?? 'author');
          },
          onTapTag: onTapTag,
          enableLongPressCopy: true,
        ),
      ],
    );
  }

  Widget _buildReadingActions({bool isWide = false, double? maxHeight}) {
    // 按钮拉高后 M3 默认 StadiumBorder 会变成椭圆/胶囊，统一用矩形圆角。
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    // 宽屏按钮被拉到封面高度，默认 14/19 的字号图标偏小、比例失衡；
    // 宽屏统一放大一档（16/24），窄屏保持原样。
    final double labelSize = isWide ? 16 : 14;
    final double iconSize = isWide ? 24 : 19;
    final filledStyle = FilledButton.styleFrom(
      shape: buttonShape,
      textStyle: TextStyle(fontSize: labelSize, fontWeight: FontWeight.w600),
      iconSize: iconSize,
    );
    final outlinedStyle = OutlinedButton.styleFrom(
      shape: buttonShape,
      textStyle: TextStyle(fontSize: labelSize, fontWeight: FontWeight.w600),
      iconSize: iconSize,
    );
    // Any recorded progress counts — a comic left at chapter 1 page 1 still
    // has a history entry, and the user expects a Continue button whenever
    // the history list shows one (issue #135).
    final hasHistory =
        history != null && (history!.ep > 0 || history!.page > 0);
    if (!hasHistory) {
      // 单按钮：宽屏下独占整个封面高度（100%），窄屏保持固定高度。
      return SizedBox(
        height: isWide && maxHeight != null ? maxHeight : 52,
        child: FilledButton.icon(
          onPressed: isOpeningReader ? null : read,
          style: filledStyle,
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text("Read".tl),
        ),
      );
    }
    // With reading history: "Start" (from the beginning) sits on top and
    // "Continue" (resume progress) below it. Continue keeps the filled/primary
    // emphasis despite being the lower button.
    final startButton = OutlinedButton.icon(
      onPressed: isOpeningReader ? null : read,
      style: outlinedStyle,
      icon: const Icon(Icons.restart_alt_rounded),
      label: Text("Start".tl),
    );
    final continueButton = FilledButton.icon(
      onPressed: isOpeningReader ? null : continueRead,
      style: filledStyle,
      icon: isOpeningReader
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.menu_book_rounded),
      label: Text("Continue".tl),
    );
    // 宽屏且多按钮竖排：把封面高度均分给两个按钮，填满整列。
    if (isWide && maxHeight != null) {
      return SizedBox(
        height: maxHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: startButton),
            const SizedBox(height: 10),
            Expanded(child: continueButton),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 52, child: startButton),
        const SizedBox(height: 10),
        SizedBox(height: 52, child: continueButton),
      ],
    );
  }

  Widget buildActions() {
    final source = ComicSource.find(comic.sourceKey);
    return SliverLazyToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (data!.isLiked != null)
                  _ActionButton(
                    icon: const Icon(Icons.favorite_border_rounded),
                    activeIcon: const Icon(Icons.favorite_rounded),
                    isActive: isLiked,
                    text:
                        ((data!.likesCount != null)
                                ? (data!.likesCount! + (isLiked ? 1 : 0))
                                : (isLiked ? 'Liked'.tl : 'Like'.tl))
                            .toString(),
                    isLoading: isLiking,
                    onPressed: likeOrUnlike,
                  ),
                _ActionButton(
                  icon: const Icon(Icons.bookmark_border_rounded),
                  activeIcon: const Icon(Icons.bookmark_rounded),
                  isActive: isFavorite || isAddToLocalFav,
                  text: 'Favorite'.tl,
                  onPressed: openFavPanel,
                  onLongPressed: quickFavorite,
                ),
                _ActionButton(
                  icon: const Icon(Icons.schedule_rounded),
                  activeIcon: const Icon(Icons.watch_later_rounded),
                  isActive: isInReadLater,
                  text: 'Read Later'.tl,
                  onPressed: toggleReadLater,
                ),
                if (source?.commentsLoader != null)
                  _ActionButton(
                    icon: const Icon(Icons.chat_bubble_outline_rounded),
                    text: (comic.commentCount ?? 'Comments'.tl).toString(),
                    onPressed: showComments,
                  ),
                // Only the per-comic switch gates visibility. Readiness (OCR
                // models on this device, a configured LLM) deliberately does
                // not: neither rides the backup, so a comic enabled on one
                // device showed no button at all on another, with nothing to
                // tap and no hint why. preTranslate explains and offers to fix.
                if (ImageTranslationService.isEnabledForComic(
                  comic.id,
                  comic.sourceKey,
                ))
                  Builder(
                    builder: (context) {
                      final manager = PreTranslationTaskManager.instance;
                      final task = manager.runningTaskFor(
                        comic.id,
                        comic.sourceKey,
                      );
                      final translating = 'Translating'.tl;
                      var label = task == null
                          ? 'Pre-translate'.tl
                          : translating;
                      if (task != null && task.total != 0) {
                        // Include in-flight groups, just like the tasks page.
                        final progress =
                            manager.activityOf(task.id)?.liveProgress(task) ??
                            task.progress;
                        final pct = (progress * 100)
                            .clamp(0, 100)
                            .toStringAsFixed(0);
                        label = '$translating $pct%';
                      }
                      return _ActionButton(
                        icon: const Icon(Icons.translate_rounded),
                        isActive: task != null,
                        text: label,
                        reserveText: '$translating 100%',
                        onPressed: preTranslate,
                        onLongPressed: showTranslationMenu,
                      );
                    },
                  ),
              ],
            ),
            if (history != null) ...[
              const SizedBox(height: 12),
              _buildHistorySummary(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHistorySummary() {
    final page = history!.page;
    var ep = history!.ep;
    var group = history!.group;
    final resolved = history!.resolveChapter(comic.chapters);
    if (history!.chapterId != null && resolved != null) {
      ep = resolved;
      group = null;
      if (comic.chapters?.isGrouped == true) {
        var remaining = resolved;
        for (var i = 0; i < comic.chapters!.groupCount; i++) {
          final length = comic.chapters!.getGroupByIndex(i).length;
          if (remaining <= length) {
            ep = remaining;
            group = i + 1;
            break;
          }
          remaining -= length;
        }
      }
    }
    String text;
    if (history!.chapterId != null && resolved == null) {
      text = '${"Last Reading".tl}: ${"Chapter unavailable".tl} P$page';
    } else if (comic.chapters != null) {
      final groupName = group == null
          ? null
          : comic.chapters!.groupTitleAt(group);
      final chapterTitle = comic.chapters!.titleAt(ep, group: group);
      final epName = chapterTitle?.isNotEmpty == true ? chapterTitle! : "E$ep";
      text = groupName == null
          ? "${"Last Reading".tl}: $epName P$page"
          : "${"Last Reading".tl}: $groupName $epName P$page";
    } else {
      text = "${"Last Reading".tl}: P$page";
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.history_rounded,
            size: 18,
            color: context.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget buildDescription() {
    final description = comic.description?.trim() ?? '';
    if (description.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    final textStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      height: 1.55,
      color: context.colorScheme.onSurfaceVariant,
    );
    // Horizontal padding around the description text (see the Padding below);
    // subtracted from the card width when measuring whether it overflows.
    const textHPadding = 0.0;
    return SliverLazyToBoxAdapter(
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Only surface the expand/collapse toggle when the text actually
            // spills past a single line. Previously the toggle was always shown
            // yet did nothing for short descriptions: SelectableText ignores
            // maxLines' ellipsis, so a "collapsed" description still rendered in
            // full. Measure the real line count up front and drive both the
            // toggle's visibility and the collapsed rendering from it.
            final painter = TextPainter(
              text: TextSpan(text: description, style: textStyle),
              maxLines: 1,
              textDirection: Directionality.of(context),
            )..layout(maxWidth: constraints.maxWidth - textHPadding);
            final overflows = painter.didExceedMaxLines;
            final collapsed = overflows && !descriptionExpanded;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ComicSectionHeader(
                  icon: Icons.notes_rounded,
                  title: "Description".tl,
                  horizontalPadding: 0,
                  trailing: overflows
                      ? TextButton.icon(
                          onPressed: () {
                            setState(() {
                              descriptionExpanded = !descriptionExpanded;
                            });
                          },
                          icon: Icon(
                            descriptionExpanded
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                          ),
                          label: Text(
                            descriptionExpanded ? 'Collapse'.tl : 'Expand'.tl,
                          ),
                        )
                      : null,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 2, 0, 12),
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    alignment: Alignment.topCenter,
                    child: collapsed
                        // Truncated preview: a plain Text renders the ellipsis
                        // SelectableText can't. Selection isn't useful on
                        // clipped text anyway — the full text below is
                        // selectable once expanded.
                        ? Text(
                            description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textStyle,
                          )
                        : SelectableText(
                            description,
                            style: textStyle,
                          ).fixWidth(double.infinity),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget buildInfo() {
    if (comic.tags.isEmpty &&
        comic.uploader == null &&
        comic.uploadTime == null &&
        comic.uploadTime == null &&
        comic.maxPage == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }

    int i = 0;

    Widget buildTag({
      required String text,
      VoidCallback? onTap,
      bool isTitle = false,
    }) {
      Color color;
      if (isTitle) {
        const colors = [
          Colors.blue,
          Colors.cyan,
          Colors.red,
          Colors.pink,
          Colors.purple,
          Colors.indigo,
          Colors.teal,
          Colors.green,
          Colors.lime,
          Colors.yellow,
        ];
        color = context.useBackgroundColor(colors[(i++) % (colors.length)]);
      } else {
        color = context.colorScheme.surfaceContainerLow;
      }

      final borderRadius = BorderRadius.circular(12);

      const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 6);

      if (onTap != null) {
        return Material(
          color: color,
          borderRadius: borderRadius,
          child: InkWell(
            borderRadius: borderRadius,
            onTap: onTap,
            onLongPress: () {
              Clipboard.setData(ClipboardData(text: text));
              context.showMessage(message: "Copied".tl);
            },
            onSecondaryTapDown: (details) {
              showMenuX(context, details.globalPosition, [
                MenuEntry(
                  icon: Icons.remove_red_eye,
                  text: "View".tl,
                  onClick: onTap,
                ),
                MenuEntry(
                  icon: Icons.copy,
                  text: "Copy".tl,
                  onClick: () {
                    Clipboard.setData(ClipboardData(text: text));
                    context.showMessage(message: "Copied".tl);
                  },
                ),
              ]);
            },
            child: Text(text).padding(padding),
          ),
        );
      } else {
        Widget tag = Container(
          decoration: BoxDecoration(color: color, borderRadius: borderRadius),
          child: Text(text).padding(padding),
        );
        // Namespace headers (isTitle) are just labels — only the actual values
        // are worth copying.
        if (!isTitle) {
          tag = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: () {
              Clipboard.setData(ClipboardData(text: text));
              context.showMessage(message: "Copied".tl);
            },
            child: tag,
          );
        }
        return tag;
      }
    }

    String formatTime(String time) {
      if (int.tryParse(time) != null) {
        var t = int.tryParse(time);
        if (t! > 1000000000000) {
          return DateTime.fromMillisecondsSinceEpoch(
            t,
          ).toString().substring(0, 19);
        } else {
          return DateTime.fromMillisecondsSinceEpoch(
            t * 1000,
          ).toString().substring(0, 19);
        }
      }
      if (time.contains('T') || time.contains('Z')) {
        var t = DateTime.parse(time);
        return t.toString().substring(0, 19);
      }
      return time;
    }

    Widget buildWrap({required List<Widget> children}) {
      return Wrap(
        runSpacing: 8,
        spacing: 8,
        children: children,
      ).paddingHorizontal(16).paddingBottom(8);
    }

    final source = comicSource;
    bool enableTranslation =
        App.locale.languageCode == 'zh' && source?.enableTagsTranslate == true;

    return SliverLazyToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(title: Text("Information".tl)),
          if (comic.stars != null)
            Row(
              children: [
                StarRating(value: comic.stars!, size: 24, onTap: starRating),
                const SizedBox(width: 8),
                Text(comic.stars!.toStringAsFixed(2)),
              ],
            ).paddingLeft(16).paddingVertical(8),
          for (var e in comic.tags.entries)
            buildWrap(
              children: [
                if (e.value.isNotEmpty)
                  buildTag(
                    text: source == null ? e.key : e.key.ts(source.key),
                    isTitle: true,
                  ),
                for (var tag in e.value)
                  buildTag(
                    text: enableTranslation
                        ? TagsTranslation.translationTagWithNamespace(
                            tag,
                            e.key.toLowerCase(),
                          )
                        : tag,
                    onTap: () => onTapTag(tag, e.key),
                  ),
              ],
            ),
          if (comic.uploader != null)
            buildWrap(
              children: [
                buildTag(text: 'Uploader'.tl, isTitle: true),
                buildTag(text: comic.uploader!),
              ],
            ),
          if (comic.uploadTime != null)
            buildWrap(
              children: [
                buildTag(text: 'Upload Time'.tl, isTitle: true),
                buildTag(text: formatTime(comic.uploadTime!)),
              ],
            ),
          if (comic.updateTime != null)
            buildWrap(
              children: [
                buildTag(text: 'Update Time'.tl, isTitle: true),
                buildTag(text: formatTime(comic.updateTime!)),
              ],
            ),
          if (comic.maxPage != null)
            buildWrap(
              children: [
                buildTag(text: 'Pages'.tl, isTitle: true),
                buildTag(text: comic.maxPage.toString()),
              ],
            ),
          const SizedBox(height: 12),
          const Divider(),
        ],
      ),
    );
  }

  Widget buildChapters() {
    if (ComicCollectionStore.isCollectionSourceKey(comic.sourceKey) &&
        ComicCollectionStore.detailDisplayMode ==
            CollectionDetailDisplayMode.covers) {
      return _buildCollectionCovers();
    }
    if (comic.chapters == null) {
      if (detailsLoadError != null) {
        return SliverLazyToBoxAdapter(
          child: Container(
            margin: const EdgeInsets.only(top: 16, bottom: 8),
            decoration: BoxDecoration(
              color: context.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ComicSectionHeader(
                  icon: Icons.view_list_rounded,
                  title: "Chapters".tl,
                ),
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: context.colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Chapter load failed: @message".tlParams({
                          "message": detailsLoadError!,
                        }),
                        style: TextStyle(
                          color: context.colorScheme.onErrorContainer,
                        ),
                      ),
                      if (comicSource?.loadComicInfo != null) ...[
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.tonal(
                            onPressed: retryLoadDetails,
                            child: Text("Retry".tl),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }
      if (_detailsRefreshing) {
        return SliverLazyToBoxAdapter(
          child: Container(
            margin: const EdgeInsets.only(top: 16, bottom: 8),
            decoration: BoxDecoration(
              color: context.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                _ComicSectionHeader(
                  icon: Icons.view_list_rounded,
                  title: "Chapters".tl,
                ),
                const Center(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(0, 12, 0, 28),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return _ComicChapters(
      key: _chapterSectionKey,
      history: history,
      groupedMode: comic.chapters!.isGrouped,
    );
  }

  Widget _buildCollectionCovers() {
    final collection = _collection;
    if (collection == null || collection.members.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    final comics = [
      for (final member in collection.members)
        Comic(
          member.label,
          member.cachedCover,
          member.comicId,
          member.cachedSubtitle.isEmpty ? null : member.cachedSubtitle,
          const ['Collection member'],
          '',
          member.sourceKey,
          null,
          null,
        ),
    ];
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: _ComicSectionHeader(
            icon: Icons.collections_bookmark_outlined,
            title: 'Comics in collection'.tl,
            trailing: Text(
              '${comics.length}',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: context.colorScheme.outline,
              ),
            ),
          ),
        ),
        SliverGridComics(
          comics: comics,
          onTap: (comic, heroID) {
            final member = collection.members.firstWhere(
              (item) =>
                  item.sourceKey == comic.sourceKey && item.comicId == comic.id,
            );
            context.to(
              () => ComicPage(
                id: member.comicId,
                sourceKey: member.sourceKey,
                cover: member.cachedCover,
                title: member.label,
                heroID: heroID,
              ),
            );
          },
          badgeBuilder: (comic) => ComicSource.find(comic.sourceKey)?.name,
        ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 12)),
      ],
    );
  }

  Widget buildThumbnails() {
    final source = comicSource;
    if (comic.thumbnails == null &&
        (source == null || source.loadComicThumbnail == null)) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return const _ComicThumbnails();
  }

  Widget buildRecommend() {
    if (comic.recommend == null || comic.recommend!.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: _ComicSectionHeader(
            icon: Icons.auto_awesome_mosaic_outlined,
            title: "Related".tl,
          ).paddingTop(20),
        ),
        SliverGridComics(comics: comic.recommend!),
        const SliverPadding(padding: EdgeInsets.only(bottom: 12)),
      ],
    );
  }

  Widget buildComments() {
    if (comic.comments == null || comic.comments!.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return _CommentsPart(comments: comic.comments!, showMore: showComments);
  }

  void _viewCover(BuildContext context) {
    final imageProvider = comicDetailCoverProvider(
      sourceKey: comic.sourceKey,
      id: comic.id,
      cover: _coverUrl,
      localComic: _localComic,
    );

    context.to(
      () => _CoverViewer(
        imageProvider: imageProvider,
        title: comic.title,
        heroTag: "cover${widget.heroID}",
      ),
    );
  }

  void _saveCover(BuildContext context) async {
    try {
      final imageProvider = comicDetailCoverProvider(
        sourceKey: comic.sourceKey,
        id: comic.id,
        cover: _coverUrl,
        localComic: _localComic,
      );

      final imageStream = imageProvider.resolve(const ImageConfiguration());
      final completer = Completer<Uint8List>();

      imageStream.addListener(
        ImageStreamListener((ImageInfo info, bool _) async {
          final byteData = await info.image.toByteData(
            format: ImageByteFormat.png,
          );
          if (byteData != null) {
            completer.complete(byteData.buffer.asUint8List());
          }
        }),
      );

      final data = await completer.future;
      final fileType = detectFileType(data);
      await saveFile(filename: "cover${fileType.ext}", data: data);
    } catch (e) {
      if (context.mounted) {
        context.showMessage(message: "Error".tl);
      }
    }
  }
}

class _ComicSectionHeader extends StatelessWidget {
  const _ComicSectionHeader({
    required this.icon,
    required this.title,
    this.titleBadge,
    this.trailing,
    this.horizontalPadding,
  });

  final IconData icon;
  final String title;

  /// Small inline status widget right after the title, e.g. the chapters
  /// background-refresh indicator.
  final Widget? titleBadge;

  final Widget? trailing;

  /// Overrides the header's left/right padding when provided. Defaults keep the
  /// original asymmetric inset (12 / 8) used by the thumbnail & comment panels.
  final double? horizontalPadding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding ?? 12,
        10,
        horizontalPadding ?? 8,
        6,
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: context.colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              icon,
              size: 19,
              color: context.colorScheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (titleBadge != null) ...[
                  const SizedBox(width: 8),
                  titleBadge!,
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.text,
    required this.onPressed,
    this.reserveText,
    this.onLongPressed,
    this.activeIcon,
    this.isActive,
    this.isLoading,
  });

  final Widget icon;

  final Widget? activeIcon;

  final bool? isActive;

  final String text;

  final String? reserveText;

  final void Function() onPressed;

  final bool? isLoading;

  final void Function()? onLongPressed;

  @override
  Widget build(BuildContext context) {
    final active = isActive ?? false;
    final foreground = active
        ? context.colorScheme.primary
        : context.colorScheme.onSurfaceVariant;
    final compact = reserveText != null;
    final style = TextStyle(
      color: active ? context.colorScheme.onPrimaryContainer : foreground,
      fontWeight: FontWeight.w600,
      fontFeatures: compact ? const [FontFeature.tabularFigures()] : null,
    );
    final label = Text(text, style: style);
    return Material(
      color: active
          ? context.colorScheme.primaryContainer
          : context.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: () {
          if (!(isLoading ?? false)) {
            onPressed();
          }
        },
        onLongPress: onLongPressed,
        borderRadius: BorderRadius.circular(12),
        child: IconTheme.merge(
          data: IconThemeData(size: 19, color: foreground),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isLoading ?? false)
                    SizedBox(
                      width: 19,
                      height: 19,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: foreground,
                      ),
                    )
                  else
                    active ? (activeIcon ?? icon) : icon,
                  SizedBox(width: compact ? 4 : 8),
                  Flexible(
                    // Only the live label is painted and read aloud.
                    child: reserveText == null
                        ? label
                        : IndexedStack(
                            alignment: AlignmentDirectional.centerStart,
                            children: [
                              label,
                              Text(reserveText!, style: style),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ComicPageLoadingPlaceHolder extends StatelessWidget {
  const _ComicPageLoadingPlaceHolder({
    this.cover,
    this.title,
    required this.sourceKey,
    required this.cid,
    this.heroID,
  });

  final String? cover;

  final String? title;

  final String sourceKey;

  final String cid;

  final Object? heroID;

  @override
  Widget build(BuildContext context) {
    Widget buildContainer(
      double? width,
      double? height, {
      Color? color,
      double? radius,
    }) {
      return Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: color ?? context.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(radius ?? 10),
        ),
      );
    }

    return Shimmer(
      color: context.isDarkMode ? Colors.grey.shade700 : Colors.white,
      child: Column(
        children: [
          Appbar(title: Text(""), backgroundColor: context.colorScheme.surface),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: _comicDetailsPageInset(context)),
              buildImage(context, context.width >= 840 ? 162 : 112),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null)
                      Text(title ?? "", style: ts.s18)
                    else
                      buildContainer(200, 25),
                    const SizedBox(height: 8),
                    buildContainer(80, 20),
                  ],
                ),
              ),
              if (context.width >= 840) ...[
                const SizedBox(width: 24),
                SizedBox(
                  width: 220,
                  child: Column(
                    children: [
                      buildContainer(null, 52, radius: 14),
                      const SizedBox(height: 10),
                      buildContainer(null, 52, radius: 14),
                    ],
                  ),
                ),
              ],
              SizedBox(width: _comicDetailsPageInset(context)),
            ],
          ),
          const SizedBox(height: 8),
          if (context.width < 840)
            Column(
              children: [
                buildContainer(null, 52, radius: 14),
                const SizedBox(height: 10),
                buildContainer(null, 52, radius: 14),
              ],
            ).paddingHorizontal(_comicDetailsPageInset(context)),
          const SizedBox(height: 20),
          Center(
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
            ).fixHeight(24).fixWidth(24),
          ),
        ],
      ),
    );
  }

  Widget buildImage(BuildContext context, double width) {
    Widget child;
    if (cover != null) {
      child = AnimatedImage(
        image: comicDetailCoverProvider(
          sourceKey: sourceKey,
          id: cid,
          cover: cover!,
          localComic: LocalManager().find(cid, ComicType.fromKey(sourceKey)),
        ),
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
      );
    } else {
      child = const SizedBox();
    }

    return Hero(
      tag: "cover$heroID",
      child: Container(
        decoration: BoxDecoration(
          color: context.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(14),
        ),
        height: width / 0.72,
        width: width,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}
