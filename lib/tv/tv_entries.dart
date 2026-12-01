import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_state_repository.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/reading_widget.dart';
import 'package:venera/foundation/webdav_library_store.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/tv/pages/tv_comic_detail_page.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/widgets/tv_overlay_drawer.dart';
import 'package:venera/utils/translations.dart';

/// Resolved TV shelf/grid comic item carrying disk availability, progress,
/// source badge, and content-filter visibility.
class TvComicEntry {
  TvComicEntry(this.comic);

  final Comic comic;
  late final ComicType type = comic is ReadLaterItem
      ? (comic as ReadLaterItem).type
      : readingWidgetComicType(comic);
  late final LocalComic? local = resolveLocal();
  bool onDisk = false;

  (ComicType, String) get identity => (type, comic.id);

  LocalComic? resolveLocal() {
    final copy = App.local.find(comic.id, type);
    if (type != ComicType.local) return copy;
    if (copy != null) return copy.title == comic.title ? copy : null;
    return App.local.findSyncedCopy(comic.id, comic.title);
  }

  bool get canRead => onDisk || type.comicSource?.loadComicInfo != null;

  bool get canOpenDetails =>
      local != null || type.comicSource?.loadComicInfo != null;

  String? get badgeLabel {
    if (type == ComicType.local || onDisk) return 'Local'.tl;
    if (WebdavLibraryStore.isLibrarySourceKey(type.sourceKey)) {
      return 'WebDAV';
    }
    return type.comicSource?.name;
  }

  History? get progress {
    if (local != null || comic is! History) {
      return HistoryManager().find(local?.id ?? comic.id, type);
    }
    return comic as History;
  }

  double? get progressFraction {
    final p = progress;
    if (p == null) return null;
    if (p.maxPage != null && p.maxPage! > 0 && p.page > 0) {
      return (p.page / p.maxPage!).clamp(0.0, 1.0);
    }
    return null;
  }

  String get subtitleText {
    if (!canRead) return 'This comic is no longer available'.tl;
    return progress?.description ?? 'Start reading'.tl;
  }

  ImageProvider? get coverProvider =>
      canRead ? findImageProvider(local ?? comic) : null;

  bool get visible {
    if ((appdata.settings['blockedWords'] as List).isEmpty &&
        (appdata.settings['blockedTags'] as List).isEmpty) {
      return true;
    }
    if (isBlocked(comic) != null) return false;
    final target = local ?? comic;
    if (canOpenDetails) return isReadingWidgetHistoryVisible(target);
    final info = const ComicStateRepository().displayInfoFor(comic);
    if ((appdata.settings['blockedTags'] as List).isNotEmpty &&
        info.tags.isEmpty) {
      return false;
    }
    return isBlocked(
          Comic(
            comic.title,
            '',
            comic.id,
            comic.subtitle,
            info.tags,
            info.description ?? '',
            type.sourceKey,
            null,
            null,
          ),
        ) ==
        null;
  }

  /// Resolves a list of [Comic]s into visible [TvComicEntry]s with disk status.
  static Future<List<TvComicEntry>> resolveAll(
    Iterable<Comic> comics, {
    bool readableOnly = false,
  }) async {
    final items = <TvComicEntry>[];
    final toProbe = <TvComicEntry>[];
    for (final comic in comics) {
      final entry = TvComicEntry(comic);
      if (!entry.visible) continue;
      items.add(entry);
      if (!entry.canRead && entry.local != null) {
        toProbe.add(entry);
      }
    }
    if (toProbe.isNotEmpty) {
      final statuses = await loadLocalComicStatuses([
        for (final item in toProbe) item.local!,
      ]);
      for (var i = 0; i < statuses.length; i++) {
        toProbe[i].onDisk = statuses[i] == LocalComicStatus.downloaded;
      }
    }
    return readableOnly ? items.where((e) => e.canRead).toList() : items;
  }
}

/// Shared TV comic actions (read, open TV detail page, contextual side drawer).
abstract final class TvComicActions {
  static Future<void> read(
    BuildContext context,
    TvComicEntry item, {
    VoidCallback? onBeforeNavigate,
    VoidCallback? onUnavailable,
  }) async {
    final local = item.resolveLocal();
    if (local != null) {
      final status = (await loadLocalComicStatuses([local])).single;
      if (!context.mounted) return;
      if (status == LocalComicStatus.downloaded) {
        onBeforeNavigate?.call();
        local.read();
        return;
      }
    }
    if (item.type.comicSource?.loadComicInfo == null) {
      context.showMessage(message: 'This comic is no longer available'.tl);
      onUnavailable?.call();
      return;
    }
    onBeforeNavigate?.call();
    await context.to(
      () =>
          ReaderWithLoading(id: item.comic.id, sourceKey: item.type.sourceKey),
    );
  }

  static Future<void> openDetails(
    BuildContext context,
    TvComicEntry item, {
    VoidCallback? onBeforeNavigate,
  }) async {
    final local = item.resolveLocal();
    if (local == null && item.type.comicSource?.loadComicInfo == null) {
      context.showMessage(message: 'This comic is no longer available'.tl);
      return;
    }
    onBeforeNavigate?.call();
    await context.to(
      () => TvComicDetailPage(
        id: local?.id ?? item.comic.id,
        sourceKey: item.type.sourceKey,
        title: item.comic.title,
        cover: item.comic.cover,
      ),
    );
  }

  static Future<void> showCardMenu(
    BuildContext context,
    TvComicEntry item, {
    VoidCallback? onBeforeNavigate,
    VoidCallback? onMutated,
  }) async {
    final readLater = ReadLaterManager();
    final isLater = readLater.isExist(item.comic.id, item.type);
    final actions = <TvSheetAction>[
      if (item.canRead)
        TvSheetAction(
          label: item.progress != null ? 'Continue'.tl : 'Read'.tl,
          icon: Icons.play_arrow_rounded,
          onSelected: () => read(
            context,
            item,
            onBeforeNavigate: onBeforeNavigate,
            onUnavailable: onMutated,
          ),
        ),
      if (item.canOpenDetails)
        TvSheetAction(
          label: 'Details'.tl,
          icon: Icons.info_outline_rounded,
          onSelected: () =>
              openDetails(context, item, onBeforeNavigate: onBeforeNavigate),
        ),
      TvSheetAction(
        label: 'Favorite'.tl,
        icon: Icons.bookmark_outline_rounded,
        onSelected: () =>
            editLocalFavoriteFolders(context, item, onMutated: onMutated),
      ),
      if (item.canOpenDetails)
        TvSheetAction(
          label: isLater ? 'Remove from Read Later'.tl : 'Read Later'.tl,
          icon: isLater
              ? Icons.watch_later_rounded
              : Icons.watch_later_outlined,
          onSelected: () async {
            if (isLater) {
              await readLater.remove(item.comic.id, item.type);
            } else {
              await readLater.addItem(
                ReadLaterItem(
                  id: item.comic.id,
                  title: item.comic.title,
                  subtitle: item.comic.subtitle,
                  cover: item.comic.cover,
                  type: item.type,
                  tags: item.comic.tags ?? const [],
                  time: DateTime.now(),
                ),
              );
            }
            onMutated?.call();
          },
        ),
      if (item.comic is History)
        TvSheetAction(
          label: 'Remove history'.tl,
          icon: Icons.delete_outline_rounded,
          destructive: true,
          onSelected: () => removeHistory(
            context,
            item.comic as History,
            onMutated: onMutated,
          ),
        ),
    ];

    await showTvActionSheet(
      context: context,
      title: item.comic.title,
      subtitle: item.subtitleText,
      actions: actions,
    );
  }

  static Future<void> editLocalFavoriteFolders(
    BuildContext context,
    TvComicEntry item, {
    VoidCallback? onMutated,
  }) async {
    final manager = LocalFavoritesManager();
    final comic = item.comic;
    final target =
        comic is FavoriteItem || manager.find(comic.id, item.type).isNotEmpty
        ? comic
        : item.resolveLocal() ?? comic;
    final favItem = target is FavoriteItem
        ? target
        : FavoriteItem(
            id: target.id,
            name: target.title,
            coverPath: target.cover,
            author: target.subtitle ?? '',
            type: item.type,
            tags: target.tags ?? [],
          );
    final folders = manager.folderNames;
    if (folders.isEmpty) {
      context.showMessage(message: 'No favorite folders'.tl);
      return;
    }

    await showTvSideDrawer<void>(
      context: context,
      title: 'Favorite'.tl,
      subtitle: target.title,
      builder: (drawerContext) {
        return StatefulBuilder(
          builder: (ctx, refresh) {
            final added = manager.find(target.id, item.type).toSet();
            return ListView.separated(
              itemCount: folders.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, index) {
                final folder = folders[index];
                final isIn = added.contains(folder);
                return TvFocusButton(
                  autofocus: index == 0,
                  expand: true,
                  label: manager.folderTree.pathLabel(folder),
                  icon: isIn
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  selected: isIn,
                  trailing: Icon(
                    isIn
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked,
                    size: 20,
                    color: isIn
                        ? Theme.of(ctx).colorScheme.primary
                        : Theme.of(ctx).colorScheme.onSurfaceVariant,
                  ),
                  onPressed: () {
                    if (isIn) {
                      manager.deleteComicWithId(folder, target.id, item.type);
                    } else {
                      manager.addComic(folder, favItem);
                    }
                    onMutated?.call();
                    refresh(() {});
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  static Future<void> removeHistory(
    BuildContext context,
    History record, {
    VoidCallback? onMutated,
  }) async {
    final clear =
        appdata.settings['clearReadingProgressOnSingleHistoryDelete'] == true;
    final confirmed = await showTvConfirmDialog(
      context: context,
      title: 'Remove history'.tl,
      message: clear
          ? 'Delete this history entry and clear its reading progress? Reading time statistics will be kept.'
                .tl
          : 'Delete @c histories?'.tlParams({'c': 1}),
      confirmLabel: 'Confirm'.tl,
      cancelLabel: 'Cancel'.tl,
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    final manager = HistoryManager();
    try {
      if (clear) {
        await manager.clearReadingProgress(record.id, record.type);
      } else {
        manager.hide(record.id, record.type);
      }
      onMutated?.call();
    } catch (error) {
      if (context.mounted) context.showMessage(message: error.toString());
    }
  }
}
