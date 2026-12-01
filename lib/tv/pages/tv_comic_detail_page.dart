import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/chapter_duplicates.dart';
import 'package:venera/foundation/comic_details_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_state_repository.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart'
    show comicDetailCoverProvider;
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/theme/tv_theme.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/tv/widgets/tv_key_hints.dart';
import 'package:venera/tv/widgets/tv_overlay_drawer.dart';
import 'package:venera/utils/translations.dart';

/// 100% TV-native Comic Detail Page.
///
/// Replaces the mobile [ComicPage] on Android TV so every control, chapter cell,
/// group tab, and description view has crisp 10-foot focus feedback, zero
/// `SelectableText` focus traps, and range-chunk navigation for long series.
class TvComicDetailPage extends StatefulWidget {
  const TvComicDetailPage({
    super.key,
    required this.id,
    required this.sourceKey,
    this.title,
    this.cover,
  });

  final String id;
  final String sourceKey;
  final String? title;
  final String? cover;

  @override
  State<TvComicDetailPage> createState() => _TvComicDetailPageState();
}

class _TvComicDetailPageState extends State<TvComicDetailPage> {
  static const int _rangeChunkSize = 50;

  final ComicStateRepository _repo = const ComicStateRepository();
  late final String _resolvedId = _resolveId();

  ComicDetails? _comic;
  LocalComic? _localComic;
  History? _history;
  bool _loading = true;
  bool _refreshing = false;
  String? _error;

  bool _reverseChapters = false;
  int _selectedGroup = 0;
  int _selectedChunk = 0;

  String _resolveId() {
    if (widget.sourceKey != 'local') return widget.id;
    final state = _repo.load(widget.sourceKey, widget.id);
    return state.localComic?.id ?? widget.id;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool forceNetwork = false}) async {
    final state = _repo.load(widget.sourceKey, _resolvedId);
    _localComic = state.localComic;
    _history = state.history;

    if (!forceNetwork && _localComic != null && _comic == null) {
      _comic = _detailsFromLocal(_localComic!, state.isLocalFavorite);
      if (mounted) {
        setState(() {
          _loading = false;
          _error = null;
        });
      }
      if (widget.sourceKey == 'local') return;
    }

    final source = ComicSource.find(widget.sourceKey);
    if (source?.loadComicInfo == null) {
      if (_comic == null && mounted) {
        setState(() {
          _loading = false;
          _error = 'This comic is no longer available'.tl;
        });
      }
      return;
    }

    // Details from an earlier visit render instantly; the fetch below refreshes.
    if (!forceNetwork && _comic == null) {
      _comic = ComicDetailsCache().find(widget.sourceKey, _resolvedId);
    }

    if (mounted) {
      setState(() {
        if (_comic == null) {
          _loading = true;
        } else {
          _refreshing = true;
        }
        _error = null;
      });
    }

    try {
      final res = await source!.loadComicInfo!(_resolvedId);
      if (!mounted) return;
      if (res.error) {
        setState(() {
          _loading = false;
          _refreshing = false;
          if (_comic == null) {
            _error = res.errorMessage ?? 'Load failed'.tl;
          }
        });
        return;
      }
      final details = res.data;
      setState(() {
        _comic = details;
        _history = _repo.load(widget.sourceKey, _resolvedId).history;
        _loading = false;
        _refreshing = false;
        _error = null;
      });
      // Same bookkeeping as the phone details page after a live fetch.
      ComicDetailsCache().update(widget.sourceKey, _resolvedId, details);
      await _repo.updateStoredSourceMetadata(
        _resolvedId,
        ComicType.fromKey(widget.sourceKey),
        details,
      );
      _repo.mirrorComicDetails(details);
      TranslationStore().updateComicMetadata(
        details.sourceKey,
        details.comicId,
        comicTitle: details.title,
        comicCover: details.cover,
        chapterTitles: details.chapters?.allChapters ?? const {},
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        if (_comic == null) _error = e.toString();
      });
    }
  }

  ComicDetails _detailsFromLocal(LocalComic local, bool isFavorite) {
    final tagsMap = <String, List<String>>{};
    for (final tag in local.tags) {
      final parts = tag.split(':');
      final key = parts.length > 1 ? parts.first : 'Tags';
      final value = parts.length > 1 ? parts.sublist(1).join(':') : tag;
      tagsMap.putIfAbsent(key, () => []).add(value);
    }
    return ComicDetails.fromJson({
      'title': local.title,
      'subtitle': local.subtitle,
      'cover': local.cover,
      'description': local.description,
      'tags': tagsMap,
      'chapters': local.chapters?.toJson(),
      'sourceKey': widget.sourceKey,
      'comicId': _resolvedId,
      'isFavorite': isFavorite,
    });
  }

  void _reloadHistory() {
    if (!mounted) return;
    setState(() {
      _history = _repo.load(widget.sourceKey, _resolvedId).history;
    });
  }

  void _openReader({int? chapter, int? page, int? group}) {
    final comic = _comic;
    if (comic == null) return;
    if (_history != null) {
      _history!.title = comic.title;
      _history!.subtitle = comic.subTitle ?? '';
      _history!.cover = comic.cover;
    }
    context
        .to(
          () => Reader(
            type: comic.comicType,
            cid: comic.id,
            name: comic.title,
            chapters: comic.chapters,
            initialChapter: chapter,
            initialPage: page,
            initialChapterGroup: group,
            history:
                _history ?? History.fromModel(model: comic, ep: 0, page: 0),
            author: comic.findAuthor() ?? '',
            tags: comic.plainTags,
          ),
        )
        .then((_) => _reloadHistory());
  }

  void _continueReading() {
    _openReader(
      chapter: _history?.ep,
      page: _history?.page,
      group: _history?.group,
    );
  }

  Future<void> _toggleReadLater() async {
    final comic = _comic;
    if (comic == null) return;
    final mgr = ReadLaterManager();
    if (mgr.isExist(comic.id, comic.comicType)) {
      await mgr.remove(comic.id, comic.comicType);
    } else {
      await mgr.addItem(
        ReadLaterItem(
          id: comic.id,
          title: comic.title,
          subtitle: comic.subTitle,
          cover: comic.cover,
          type: comic.comicType,
          tags: comic.plainTags,
          time: DateTime.now(),
        ),
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _openFavorites() async {
    final comic = _comic;
    if (comic == null) return;
    final entry = TvComicEntry(
      Comic(
        comic.title,
        comic.cover,
        comic.id,
        comic.findAuthor() ?? comic.subTitle,
        comic.plainTags,
        comic.description ?? '',
        comic.sourceKey,
        comic.maxPage,
        null,
      ),
    );
    await TvComicActions.editLocalFavoriteFolders(
      context,
      entry,
      onMutated: () {
        if (mounted) setState(() {});
      },
    );
  }

  Future<void> _showFullDescription(String description) {
    return showTvSideDrawer<void>(
      context: context,
      title: 'Description'.tl,
      subtitle: _comic?.title,
      maxWidth: 520,
      builder: (ctx) => _TvDescriptionBody(
        description: description,
        onClose: () => Navigator.of(ctx).pop(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final padding = TvTokens.overscanPadding(context);

    if (_loading) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                if (widget.title != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    widget.title!,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (_comic == null) {
      return Scaffold(
        body: SafeArea(
          child: Padding(
            padding: padding,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline_rounded, size: 48),
                  const SizedBox(height: 12),
                  Text(
                    _error ?? 'Load failed'.tl,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 12,
                    children: [
                      TvFocusButton(
                        autofocus: true,
                        icon: Icons.refresh_rounded,
                        label: 'Retry'.tl,
                        variant: TvButtonVariant.primary,
                        onPressed: () => _load(forceNetwork: true),
                      ),
                      TvFocusButton(
                        icon: Icons.arrow_back_rounded,
                        label: 'Back'.tl,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final comic = _comic!;
    final coverUrl = comic.cover.isNotEmpty
        ? comic.cover
        : (widget.cover ?? '');
    final coverProvider = comicDetailCoverProvider(
      sourceKey: comic.sourceKey,
      id: comic.id,
      cover: coverUrl,
      localComic: _localComic,
    );
    final hasHistory =
        _history != null && (_history!.ep > 0 || _history!.page > 0);
    final isFav = LocalFavoritesManager()
        .find(comic.id, comic.comicType)
        .isNotEmpty;
    final isLater = ReadLaterManager().isExist(comic.id, comic.comicType);
    final author = comic.findAuthor() ?? comic.subTitle ?? comic.uploader ?? '';
    final sourceName = ComicSource.find(comic.sourceKey)?.name;
    final description = comic.description?.trim() ?? '';

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Compact top bar
              Row(
                children: [
                  TvFocusButton(
                    icon: Icons.arrow_back_rounded,
                    label: 'Back'.tl,
                    variant: TvButtonVariant.subtle,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      comic.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (_refreshing)
                    const Padding(
                      padding: EdgeInsets.only(right: 12),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  TvFocusButton(
                    icon: Icons.refresh_rounded,
                    label: 'Refresh'.tl,
                    variant: TvButtonVariant.subtle,
                    onPressed: _refreshing
                        ? null
                        : () => _load(forceNetwork: true),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: _buildHeroHeader(
                        context,
                        comic: comic,
                        coverProvider: coverProvider,
                        author: author,
                        sourceName: sourceName,
                        description: description,
                        hasHistory: hasHistory,
                        isFav: isFav,
                        isLater: isLater,
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 20)),
                    if (comic.chapters != null && comic.chapters!.length > 0)
                      ..._buildChaptersSlivers(context, comic.chapters!),
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              TvKeyHintsBar(
                hints: [
                  TvKeyHint('D-PAD'.tl, 'Navigate'.tl),
                  TvKeyHint('OK', 'Select / Read'.tl),
                  TvKeyHint('BACK'.tl, 'Return'.tl),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroHeader(
    BuildContext context, {
    required ComicDetails comic,
    required ImageProvider coverProvider,
    required String author,
    required String? sourceName,
    required String description,
    required bool hasHistory,
    required bool isFav,
    required bool isLater,
  }) {
    final colors = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 820;

    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: compact ? 124 : 162,
        height: compact ? 172 : 226,
        child: Image(
          image: ResizeImage.resizeIfNeeded(360, null, coverProvider),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => ColoredBox(
            color: colors.surfaceContainer,
            child: const Icon(Icons.menu_book_outlined, size: 42),
          ),
        ),
      ),
    );

    final meta = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          comic.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        if (author.isNotEmpty || sourceName != null) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (sourceName != null && sourceName.isNotEmpty)
                _metaPill(context, sourceName, highlight: true),
              if (author.isNotEmpty) _metaPill(context, author),
              if (_history?.description.isNotEmpty == true)
                _metaPill(context, _history!.description),
            ],
          ),
        ],
        if (comic.plainTags.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in comic.plainTags.take(8))
                _metaPill(context, tag),
            ],
          ),
        ],
        if (description.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            description,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ],
    );

    final actions = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasHistory) ...[
          TvFocusButton(
            autofocus: true,
            expand: true,
            variant: TvButtonVariant.primary,
            icon: Icons.play_arrow_rounded,
            label: 'Continue'.tl,
            subtitle: _history?.description,
            onPressed: _continueReading,
          ),
          const SizedBox(height: 10),
          TvFocusButton(
            expand: true,
            icon: Icons.restart_alt_rounded,
            label: 'Start'.tl,
            onPressed: () => _openReader(),
          ),
        ] else
          TvFocusButton(
            autofocus: true,
            expand: true,
            variant: TvButtonVariant.primary,
            icon: Icons.play_arrow_rounded,
            label: 'Read'.tl,
            onPressed: () => _openReader(),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TvFocusButton(
                expand: true,
                icon: isFav
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_border_rounded,
                label: 'Favorite'.tl,
                selected: isFav,
                onPressed: _openFavorites,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TvFocusButton(
                expand: true,
                icon: isLater
                    ? Icons.watch_later_rounded
                    : Icons.watch_later_outlined,
                label: 'Read Later'.tl,
                selected: isLater,
                onPressed: _toggleReadLater,
              ),
            ),
          ],
        ),
        if (description.isNotEmpty) ...[
          const SizedBox(height: 10),
          TvFocusButton(
            expand: true,
            icon: Icons.article_outlined,
            label: 'Description'.tl,
            onPressed: () => _showFullDescription(description),
          ),
        ],
      ],
    );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    cover,
                    const SizedBox(width: 16),
                    Expanded(child: meta),
                  ],
                ),
                const SizedBox(height: 16),
                actions,
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                cover,
                const SizedBox(width: 22),
                Expanded(child: meta),
                const SizedBox(width: 24),
                SizedBox(width: 270, child: actions),
              ],
            ),
    );
  }

  Widget _metaPill(
    BuildContext context,
    String text, {
    bool highlight = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: highlight ? colors.primaryContainer : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
          color: highlight
              ? colors.onPrimaryContainer
              : colors.onSurfaceVariant,
        ),
      ),
    );
  }

  List<Widget> _buildChaptersSlivers(
    BuildContext context,
    ComicChapters chapters,
  ) {
    final isGrouped = chapters.isGrouped;
    final groupCount = isGrouped ? chapters.groupCount : 1;
    final groupIdx = _selectedGroup.clamp(0, groupCount - 1);
    final comic = _comic!;
    // Follow the user's custom order and duplicate hiding like the phone list;
    // chapters keep their original numbers for the reader and history keys.
    final hidden = ChapterDuplicatePrefs.isHidden(comic.id, comic.sourceKey)
        ? chapters.duplicateTitleIndices()
        : const <int>{};

    final List<_TvChapterEntry> entries;
    if (isGrouped) {
      final offset = _groupOffset(chapters, groupIdx);
      final titles = chapters.getGroupByIndex(groupIdx).values.toList();
      entries = [
        for (final i in ChapterOrderPrefs.orderedIndicesForGroup(
          chapters,
          comic.id,
          comic.sourceKey,
          groupIdx,
        ))
          if (!hidden.contains(offset + i))
            _TvChapterEntry(
              number: i + 1,
              flatIndex: offset + i + 1,
              title: titles[i],
              groupNum: groupIdx + 1,
            ),
      ];
    } else {
      final titles = chapters.titles.toList();
      entries = [
        for (final i in ChapterOrderPrefs.orderedIndices(
          chapters,
          comic.id,
          comic.sourceKey,
        ))
          if (!hidden.contains(i))
            _TvChapterEntry(number: i + 1, flatIndex: i + 1, title: titles[i]),
      ];
    }

    final ordered = _reverseChapters ? entries.reversed.toList() : entries;
    final totalChunks = (ordered.length / _rangeChunkSize).ceil().clamp(1, 999);
    final chunkIdx = _selectedChunk.clamp(0, totalChunks - 1);
    final start = (chunkIdx * _rangeChunkSize).clamp(0, ordered.length);
    final end = (start + _rangeChunkSize).clamp(0, ordered.length);
    final slice = ordered.sublist(start, end);

    final readSet = _history?.readEpisode ?? const <String>{};
    final history = _history;
    final colors = Theme.of(context).colorScheme;

    bool isCurrentChapter(_TvChapterEntry ch) {
      if (history == null || history.ep < 1) return false;
      // Grouped histories store the in-group number; older ones a flat index.
      if (ch.groupNum != null && history.group != null) {
        return history.group == ch.groupNum && history.ep == ch.number;
      }
      return history.ep == ch.flatIndex;
    }

    bool isVisited(_TvChapterEntry ch) {
      if (ch.groupNum != null &&
          readSet.contains('${ch.groupNum}-${ch.number}')) {
        return true;
      }
      return readSet.contains('${ch.flatIndex}');
    }

    return [
      SliverToBoxAdapter(
        child: Row(
          children: [
            Icon(Icons.view_list_rounded, size: 22, color: colors.primary),
            const SizedBox(width: 8),
            Text(
              '${"Chapters".tl} (${ordered.length})',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const Spacer(),
            TvFocusChip(
              icon: _reverseChapters
                  ? Icons.arrow_upward_rounded
                  : Icons.arrow_downward_rounded,
              label: _reverseChapters ? 'Reverse'.tl : 'Order'.tl,
              onPressed: () => setState(() {
                _reverseChapters = !_reverseChapters;
                _selectedChunk = 0;
              }),
            ),
          ],
        ),
      ),
      if (isGrouped && groupCount > 1)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SizedBox(
              height: 46,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: groupCount,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (_, g) => TvFocusChip(
                  label: chapters.groups.elementAt(g),
                  selected: g == groupIdx,
                  onPressed: () => setState(() {
                    _selectedGroup = g;
                    _selectedChunk = 0;
                  }),
                ),
              ),
            ),
          ),
        ),
      if (totalChunks > 1)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: totalChunks,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, c) {
                  // Label by chapter numbers so reversed lists read naturally.
                  final first = ordered[c * _rangeChunkSize];
                  final last =
                      ordered[((c + 1) * _rangeChunkSize).clamp(
                            1,
                            ordered.length,
                          ) -
                          1];
                  return TvFocusChip(
                    label: '${first.number} – ${last.number}',
                    selected: c == chunkIdx,
                    onPressed: () => setState(() => _selectedChunk = c),
                  );
                },
              ),
            ),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 12)),
      SliverLayoutBuilder(
        builder: (context, constraints) {
          final cols = (constraints.crossAxisExtent / 210).floor().clamp(2, 6);
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisExtent: 56,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
            ),
            itemCount: slice.length,
            itemBuilder: (context, index) {
              final ch = slice[index];
              final visited = isVisited(ch);
              final isCurrent = isCurrentChapter(ch);
              return TvFocusSurface(
                selected: isCurrent,
                borderRadius: 11,
                scale: 1.03,
                backgroundColor: colors.surfaceContainer,
                selectedBackgroundColor: colors.primaryContainer,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                // The reader takes the in-group number together with a group.
                onPressed: () => _openReader(
                  chapter: ch.number,
                  page: 1,
                  group: ch.groupNum,
                ),
                child: Row(
                  children: [
                    if (isCurrent) ...[
                      Icon(
                        Icons.play_arrow_rounded,
                        size: 16,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(
                        ch.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: isCurrent
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: isCurrent
                              ? colors.onPrimaryContainer
                              : visited
                              ? colors.onSurfaceVariant
                              : colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    ];
  }

  int _groupOffset(ComicChapters chapters, int groupIdx) {
    var offset = 0;
    for (var g = 0; g < groupIdx; g++) {
      offset += chapters.getGroupByIndex(g).length;
    }
    return offset;
  }
}

class _TvChapterEntry {
  const _TvChapterEntry({
    required this.number,
    required this.flatIndex,
    required this.title,
    this.groupNum,
  });

  /// 1-based number inside its group (equals [flatIndex] when ungrouped).
  final int number;

  /// 1-based index across all groups.
  final int flatIndex;
  final String title;

  /// 1-based group number, null when the comic has no groups.
  final int? groupNum;
}

/// Remote-scrollable description; Up/Down scroll the text and hand focus to
/// the Close button once the text cannot scroll further that way.
class _TvDescriptionBody extends StatefulWidget {
  const _TvDescriptionBody({required this.description, required this.onClose});

  final String description;
  final VoidCallback onClose;

  @override
  State<_TvDescriptionBody> createState() => _TvDescriptionBodyState();
}

class _TvDescriptionBodyState extends State<_TvDescriptionBody> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final down = event.logicalKey == LogicalKeyboardKey.arrowDown;
    if (!down && event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    if (!_scroll.hasClients) return KeyEventResult.ignored;
    final position = _scroll.position;
    final atEdge = down
        ? position.pixels >= position.maxScrollExtent
        : position.pixels <= position.minScrollExtent;
    if (atEdge) return KeyEventResult.ignored;
    if (event is! KeyUpEvent) {
      final delta = position.viewportDimension * 0.55;
      _scroll.jumpTo(
        (position.pixels + (down ? delta : -delta)).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Focus(
            autofocus: true,
            onKeyEvent: _onKey,
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _scroll,
                child: Text(
                  widget.description,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyLarge?.copyWith(height: 1.65),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        TvFocusButton(
          expand: true,
          label: 'Close'.tl,
          variant: TvButtonVariant.primary,
          onPressed: widget.onClose,
        ),
      ],
    );
  }
}
