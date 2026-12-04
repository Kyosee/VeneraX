import 'dart:convert';
import 'dart:isolate';
import 'package:path/path.dart' as p;

import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_cover_store.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/utils/archive.dart';
import 'package:venera/utils/data.dart';
import 'package:venera/utils/file_type.dart';
import 'package:venera/utils/io.dart';
import 'package:zip_flutter/zip_flutter.dart';

/// Coarse phase of a local-comic export, surfaced so the UI can show what the
/// export is actually doing instead of freezing the bar at 100% during the
/// (often longest) packaging and destination-write steps (issue #92).
///
/// Defined here — the leaf module — so both [exportVeneraComics] and
/// `export_tasks.dart` (which imports this file) can reference it without a
/// circular import.
enum ExportPhase {
  /// Setting up temp dirs / manifest before any comic is processed.
  preparing,

  /// Copying one comic's metadata and images into the staging tree.
  processing,

  /// Zipping the staged tree into the archive (runs in an isolate; not
  /// sub-divisible, so the bar shows an indeterminate state here).
  packaging,

  /// Streaming the finished archive into the user-chosen destination folder
  /// (SAF on Android) — byte-level progress is available for this step.
  writing,
}

class VeneraComicsManifest {
  final int version;
  final int exportedAt;
  final List<VeneraComicEntry> comics;

  VeneraComicsManifest({
    required this.version,
    required this.exportedAt,
    required this.comics,
  });

  factory VeneraComicsManifest.fromJson(Map<String, dynamic> json) {
    return VeneraComicsManifest(
      version: json['version'] as int,
      exportedAt: json['exportedAt'] as int,
      comics: (json['comics'] as List)
          .map((e) => VeneraComicEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'exportedAt': exportedAt,
    'comics': comics.map((e) => e.toJson()).toList(),
  };
}

class VeneraComicEntry {
  final String id;
  final int comicType;
  final String title;
  final bool hasImages;

  VeneraComicEntry({
    required this.id,
    required this.comicType,
    required this.title,
    required this.hasImages,
  });

  factory VeneraComicEntry.fromJson(Map<String, dynamic> json) {
    return VeneraComicEntry(
      id: json['id'] as String,
      comicType: json['comicType'] as int,
      title: json['title'] as String,
      hasImages: json['hasImages'] as bool,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'comicType': comicType,
    'title': title,
    'hasImages': hasImages,
  };
}

String _archivePath(String root, String relative) {
  final portable = relative.replaceAll('\\', '/');
  if (portable.isEmpty ||
      p.posix.isAbsolute(portable) ||
      p.windows.isAbsolute(relative) ||
      portable.split('/').contains('..') ||
      portable.contains(':') ||
      portable.contains('\u0000')) {
    throw const FormatException('Invalid comic archive path');
  }
  final normalized = p.posix.normalize(portable);
  if (normalized == '.') {
    throw const FormatException('Invalid comic archive path');
  }
  // SAF roots are opaque; normalizing them destroys the android:// prefix.
  return FilePath.join(root, normalized);
}

/// Matches stored source keys even when a selected comic's source is uninstalled.
List<(String, String)> translationComicsForExport(Iterable<LocalComic> comics) {
  final selected = {for (final comic in comics) (comic.comicType, comic.id)};
  return {
    for (final comic in TranslationStore().comics)
      if (selected.contains((ComicType.fromKey(comic.sourceKey), comic.comicId)))
        (comic.sourceKey, comic.comicId),
  }.toList();
}

/// Packs selected comics into a .venera_comics zip file.
/// Returns the created file in cache directory.
Future<File> exportVeneraComics(
  List<LocalComic> comics, {
  bool includeImages = true,
  bool includeTranslations = true,
  bool includeCustomCovers = true,
  void Function(int current, int total)? onProgress,
  void Function(ExportPhase phase, String? detail)? onPhase,
}) async {
  // Unique staging dir per call. This function has two independent callers —
  // the export task and WebDAV image-pack sync (data_sync.dart) — that are not
  // mutually serialized, so a fixed shared dir let a concurrent run wipe the
  // other's staging tree mid-export. A per-call dir also can't collide with a
  // leftover from a crashed run.
  final exportDir = Directory(
    FilePath.join(
      App.cachePath,
      'venera_comics_export_${DateTime.now().microsecondsSinceEpoch}',
    ),
  );
  if (exportDir.existsSync()) {
    exportDir.deleteSync(recursive: true);
  }
  exportDir.createSync(recursive: true);
  File? archiveFile;
  var completed = false;
  try {
    // Build manifest
    final entries = <VeneraComicEntry>[];
    for (final comic in comics) {
      final hasImages =
          includeImages && comic.status == LocalComicStatus.downloaded;
      entries.add(
        VeneraComicEntry(
          id: comic.id,
          comicType: comic.comicType.value,
          title: comic.title,
          hasImages: hasImages,
        ),
      );
    }

    final manifest = VeneraComicsManifest(
      version: 1,
      exportedAt: DateTime.now().millisecondsSinceEpoch,
      comics: entries,
    );

    // Write manifest
    final manifestFile = File(FilePath.join(exportDir.path, 'manifest.json'));
    manifestFile.writeAsStringSync(jsonEncode(manifest.toJson()));

    final coverChoices = includeCustomCovers
        ? await ComicCoverStore.forExport(collectionIds: comics.map((c) => c.id).toSet())
        : const {};
    final collectionCovers = coverChoices[ComicCollectionStore.settingsKey] as Map?;
    final comicCovers = coverChoices[ComicCoverStore.settingsKey] as Map?;
    final storedSources = {
      for (final key in comicCovers?.keys.whereType<String>() ?? const <String>[])
        ComicCoverStore.sourceType(key): key,
    };
    // Write each comic
    for (var i = 0; i < comics.length; i++) {
      final comic = comics[i];
      final entry = entries[i];
      onPhase?.call(ExportPhase.processing, comic.title);
      final comicDir = Directory(
        _archivePath(
          FilePath.join(exportDir.path, 'comics'),
          '${comic.id}_${comic.comicType.value}',
        ),
      );
      comicDir.createSync(recursive: true);

      final sourceKey = storedSources[comic.comicType] ?? comic.comicType.sourceKey;
      final choices = ComicCollectionStore.isCollectionSourceKey(sourceKey)
          ? collectionCovers
          : comicCovers?[sourceKey] as Map?;
      final customCover = choices?[comic.id];
      if (customCover is String) {
        final file = ComicCoverStore.fileFor(customCover);
        if (file != null) {
          final dir = Directory(FilePath.join(exportDir.path, ComicCollectionStore.coverDirName));
          await dir.create(recursive: true);
          await file.copy(FilePath.join(dir.path, file.name));
        }
      }
      // Write meta.json
      final meta = <String, dynamic>{
        'id': comic.id,
        'title': comic.title,
        'subtitle': comic.subtitle,
        'description': comic.description,
        'tags': comic.tags,
        'directory': comic.directory,
        'chapters': comic.chapters?.toJson(),
        if (comic.cover.isNotEmpty) 'cover': comic.cover,
        if (customCover is String) 'customCover': customCover,
        if (customCover is String) 'coverSourceKey': sourceKey,
        'comicType': comic.comicType.value,
        'downloadedChapters': comic.downloadedChapters,
        'createdAt': comic.createdAt.millisecondsSinceEpoch,
      };
      File(
        FilePath.join(comicDir.path, 'meta.json'),
      ).writeAsStringSync(jsonEncode(meta));

      // Copy cover. Use async copyMem (not copySync) so the per-image byte work
      // yields to the event loop instead of freezing the UI on a large export
      // (issue #54), and so it works for SAF-backed files.
      final coverFile = comic.cover.isEmpty ? null : File(_archivePath(comic.baseDir, comic.cover));
      if (coverFile != null && coverFile.existsSync()) {
        final destination = File(_archivePath(comicDir.path, comic.cover));
        await destination.parent.create(recursive: true);
        await coverFile.copyMem(destination.path);
      }

      // Copy chapter images if needed
      if (entry.hasImages) {
        for (final chapterId
            in comic.hasChapters ? comic.downloadedChapters : ['']) {
          final source = Directory(comic.chapterDirectory(chapterId));
          if (!source.existsSync()) continue;
          final destination = comic.hasChapters
              ? Directory(
                  FilePath.join(
                    comicDir.path,
                    LocalManager.getChapterDirectoryName(chapterId),
                  ),
                )
              : comicDir;
          destination.createSync(recursive: true);
          for (final entity in source.listSync()) {
            if (entity is File &&
                !entity.name.startsWith('cover.') &&
                FileType.fromExtension(
                  entity.extension.toLowerCase(),
                ).mime.startsWith('image/')) {
              await entity.copyMem(
                FilePath.join(destination.path, entity.name),
              );
            }
          }
        }
      }

      onProgress?.call(i + 1, comics.length);
    }

    if (includeTranslations) {
      final selected = translationComicsForExport(comics);
      final translations = selected.isEmpty
          ? null
          : await exportTranslations(comics: selected);
      if (translations != null) {
        try {
          await translations.copyMem(
            FilePath.join(exportDir.path, 'translations.venera'),
          );
        } finally {
          await translations.deleteIgnoreError();
        }
      }
    }

    // Create zip. This runs in an isolate and can't report sub-progress, so the
    // UI shows an indeterminate bar for this phase rather than a frozen 100%.
    onPhase?.call(ExportPhase.packaging, null);
    // Microsecond stamp: two exports in the same second would otherwise write to
    // the same output path and clobber each other.
    final time = DateTime.now().microsecondsSinceEpoch;
    final zipPath = FilePath.join(App.cachePath, '$time.venera_comics');
    archiveFile = File(zipPath);
    final exportDirPath = exportDir.path;
    await Isolate.run(() {
      final zipFile = ZipFile.open(zipPath);
      try {
        _addDirectoryToZip(zipFile, exportDirPath, exportDirPath);
      } finally {
        zipFile.close();
      }
    });

    completed = true;
    return archiveFile;
  } finally {
    if (!completed) await archiveFile?.deleteIgnoreError();
    // Always clean the staging tree, even if building/zipping threw.
    await exportDir.deleteIgnoreError(recursive: true);
  }
}

void _addDirectoryToZip(ZipFile zipFile, String dirPath, String basePath) {
  final dir = Directory(dirPath);
  for (final entity in dir.listSync(recursive: true)) {
    if (entity is File) {
      final relativePath = entity.path
          .substring(basePath.length + 1)
          .replaceAll('\\', '/');
      zipFile.addFile(relativePath, entity.path);
    }
  }
}

/// Reads manifest from a .venera_comics file without full extraction.
Future<VeneraComicsManifest> readVeneraComicsManifest(File file) async {
  final tempDir = Directory(
    FilePath.join(
      App.cachePath,
      'venera_comics_preview_${DateTime.now().microsecondsSinceEpoch}',
    ),
  );
  if (tempDir.existsSync()) {
    tempDir.deleteSync(recursive: true);
  }
  tempDir.createSync(recursive: true);

  try {
    final tempDirPath = tempDir.path;
    final filePath = file.path;
    await Isolate.run(() {
      extractZip(filePath, tempDirPath);
    });

    final manifestFile = File(FilePath.join(tempDirPath, 'manifest.json'));
    final json = jsonDecode(manifestFile.readAsStringSync());
    return VeneraComicsManifest.fromJson(json as Map<String, dynamic>);
  } finally {
    tempDir.deleteIgnoreError(recursive: true);
  }
}

/// Moves [src] to [destPath], falling back to copy when the move fails.
///
/// Importing extracts files into a temporary directory and then transfers them
/// into the local library. Using rename (move) instead of copy+delete keeps the
/// operation atomic on the same volume and avoids the high-volume
/// create/modify/delete file pattern that antivirus heuristics (e.g. 360) flag
/// as ransomware. When the move fails — most commonly because the cache and
/// data directories live on different volumes — we fall back to the original
/// copy behavior so the import still succeeds.
void _moveOrCopyFile(File src, String destPath) {
  try {
    src.renameSync(destPath);
  } catch (_) {
    src.copySync(destPath);
  }
}

/// Imports comics from a .venera_comics file.
/// Returns the number of successfully imported comics.
Future<int> importVeneraComics(
  File file, {
  bool importTranslations = true,
  bool importCustomCovers = true,
  void Function(int current, int total)? onProgress,
}) async {
  // Unique staging dir per call. importVeneraComics has two independent,
  // non-serialized callers — UI file import and WebDAV image-pack download
  // (data_sync.dart) — so a fixed shared dir let one wipe the other mid-import.
  final importDir = Directory(
    FilePath.join(
      App.cachePath,
      'venera_comics_import_${DateTime.now().microsecondsSinceEpoch}',
    ),
  );
  if (importDir.existsSync()) {
    importDir.deleteSync(recursive: true);
  }
  importDir.createSync(recursive: true);
  try {
    final importDirPath = importDir.path;
    final filePath = file.path;
    await Isolate.run(() {
      extractZip(filePath, importDirPath);
    });

    final manifestFile = File(FilePath.join(importDirPath, 'manifest.json'));
    final json = jsonDecode(manifestFile.readAsStringSync());
    final manifest = VeneraComicsManifest.fromJson(
      json as Map<String, dynamic>,
    );

    var imported = 0;
    final total = manifest.comics.length;

    for (var i = 0; i < total; i++) {
      final entry = manifest.comics[i];
      final comicDirName = '${entry.id}_${entry.comicType}';
      final comicDir = Directory(
        _archivePath(FilePath.join(importDirPath, 'comics'), comicDirName),
      );
      if (!comicDir.existsSync()) continue;

      final metaFile = File(FilePath.join(comicDir.path, 'meta.json'));
      if (!metaFile.existsSync()) continue;

      final meta =
          jsonDecode(metaFile.readAsStringSync()) as Map<String, dynamic>;
      if (meta['id'] != entry.id || meta['comicType'] != entry.comicType) {
        throw const FormatException('Comic archive metadata does not match');
      }
      final ref = meta['customCover'];
      final sourceKey = meta['coverSourceKey'];
      final hasCustomCover = importCustomCovers && ref is String && sourceKey is String &&
          ComicCoverStore.sourceType(sourceKey).value == entry.comicType;
      if (hasCustomCover && ComicCoverStore.nameOf(ref) != null) {
        final target = ComicCoverStore.fileFor(ref)!;
        final source = File(FilePath.join(importDirPath, ComicCollectionStore.coverDirName, target.name));
        await ComicCoverStore.installFile(target, (path) async { await source.copy(path); });
      }
      final storedCover = meta['cover'] as String?;
      final coverName = storedCover ?? 'cover.jpg';
      final srcCover = File(_archivePath(comicDir.path, coverName));
      final existing = LocalManager().find(
        entry.id,
        ComicType(entry.comicType),
      );
      final destDir = Directory(
        existing?.baseDir ?? _archivePath(LocalManager().path, comicDirName),
      );
      final coverDestination = File(_archivePath(destDir.path, coverName));
      final importedDirectories = <String, String>{};

      final comic = LocalComic(
        id: meta['id'] as String,
        title: meta['title'] as String,
        subtitle: (meta['subtitle'] as String?) ?? '',
        tags: List<String>.from(meta['tags'] ?? []),
        directory: existing?.directory ?? comicDirName,
        chapters: ComicChapters.fromJsonOrNull(meta['chapters']),
        cover: srcCover.existsSync() ? coverName : existing?.cover ?? coverName,
        description:
            meta['description'] as String? ?? existing?.description ?? '',
        comicType: ComicType(meta['comicType'] as int),
        downloadedChapters: List<String>.from(meta['downloadedChapters'] ?? []),
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (meta['createdAt'] as int?) ?? 0,
        ),
        chapterDirectories: importedDirectories,
      );

      // Copy files to local comics directory
      if (!destDir.existsSync()) {
        destDir.createSync(recursive: true);
      }

      // Move cover file (falls back to copy across volumes)
      if (srcCover.existsSync()) {
        coverDestination.parent.createSync(recursive: true);
        _moveOrCopyFile(srcCover, coverDestination.path);
      }

      // Move chapter directories if hasImages
      if (entry.hasImages) {
        for (final entity in comicDir.listSync()) {
          if (entity is File &&
              !comic.hasChapters &&
              FileType.fromExtension(
                entity.extension.toLowerCase(),
              ).mime.startsWith('image/')) {
            _moveOrCopyFile(entity, FilePath.join(destDir.path, entity.name));
            if (!entity.name.startsWith('cover.')) importedDirectories[''] = '';
          } else if (entity is Directory) {
            final dirName = entity.name;
            if (dirName == 'meta.json') continue;
            final destChapter = Directory(FilePath.join(destDir.path, dirName));
            if (!destChapter.existsSync()) {
              destChapter.createSync();
            }
            for (final file in entity.listSync()) {
              if (file is File) {
                _moveOrCopyFile(
                  file,
                  FilePath.join(destChapter.path, file.name),
                );
                if (!file.name.startsWith('cover.') &&
                    FileType.fromExtension(
                      file.extension.toLowerCase(),
                    ).mime.startsWith('image/')) {
                  for (final chapter in comic.downloadedChapters) {
                    if (LocalManager.getChapterDirectoryName(chapter) ==
                        dirName) {
                      importedDirectories[chapter] = dirName;
                    }
                  }
                }
              }
            }
          }
        }
      }
      await LocalManager().add(comic);

      if (hasCustomCover &&
          (ComicCoverStore.nameOf(ref) != null ||
              (ComicCollectionStore.isCollectionSourceKey(sourceKey) &&
                  ComicCollectionStore.find(entry.id)?.sourceKey == sourceKey))) {
        await ComicCoverStore.setReference(sourceKey, entry.id, ref);
      }
      imported++;
      onProgress?.call(i + 1, total);
    }

    final translations = File(
      FilePath.join(importDir.path, 'translations.venera'),
    );
    if (importTranslations && await translations.exists()) {
      await importAppData(translations, requireTranslationsOnly: true);
    }
    return imported;
  } finally {
    // Always clean the staging tree, even if extraction/import threw partway.
    importDir.deleteIgnoreError(recursive: true);
  }
}
