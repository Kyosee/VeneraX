import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'package:flutter_saf/flutter_saf.dart' show AndroidFile;
import 'package:path/path.dart' as p;

import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_cover_store.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/local.dart';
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

String _archiveRelative(String relative) {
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
  return normalized;
}

String _archivePath(String root, String relative) =>
    FilePath.join(root, _archiveRelative(relative));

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
  final path = file.path;
  return Isolate.run(() {
    final zip = ZipFile.openRead(path);
    try {
      final bytes = zip.getEntryByName('manifest.json').read();
      return VeneraComicsManifest.fromJson(jsonDecode(utf8.decode(bytes)));
    } finally {
      zip.close();
    }
  });
}

Future<void> _extractEntries((String, SendPort) arguments) async {
  final (source, output) = arguments;
  final requests = ReceivePort();
  ZipFile? zip;
  try {
    zip = ZipFile.openRead(source);
    final entries = <String, ZipEntry>{};
    final total = zip.entriesCount;
    for (var index = 0; index < total; index++) {
      final entry = zip.getEntryByIndex(index);
      if (entry.name.isEmpty || (entry.isDir && entry.name == './')) continue;
      final name = _archiveRelative(entry.name);
      if (!entry.isDir) entries[name] = entry;
    }
    output.send((requests.sendPort, entries.keys.toSet()));
    await for (final request in requests) {
      if (request == null) break;
      final (name, destination) = request as (String, String);
      final entry = entries[name];
      if (entry == null) throw const FormatException('Missing archive entry');
      entry.writeToFile(destination);
      output.send(true);
    }
  } catch (error, stack) {
    output.send((error, stack));
  } finally {
    requests.close();
    zip?.close();
  }
}

Future<void> _installPage(File source, String path) async {
  final target = File(path);
  if (path.startsWith('android://')) {
    final replacing = await target.exists();
    if (!replacing) {
      await copyFileStreaming(source, target);
    } else {
      final previous = File(FilePath.join(p.dirname(path), '.${source.parent.name}.previous'));
      await copyFileStreaming(target, previous);
      try {
        await copyFileStreaming(source, target);
      } catch (_) {
        await copyFileStreaming(previous, File(path));
        await previous.deleteIgnoreError();
        rethrow;
      }
      await previous.deleteIgnoreError();
    }
    await source.delete();
    return;
  }
  await target.parent.create(recursive: true);
  try {
    await source.rename(path);
  } on FileSystemException {
    final temp = File('$path.${source.parent.name}.tmp');
    try {
      await source.copy(temp.path);
      await temp.rename(path);
      await source.delete();
    } finally {
      await temp.deleteIgnoreError();
    }
  }
}

/// Imports comics from a .venera_comics file.
/// Returns the number of successfully imported comics.
Future<int> importVeneraComics(
  File file, {
  bool importTranslations = true,
  bool importCustomCovers = true,
  void Function(int current, int total)? onProgress,
  void Function(int done, int total, String title)? onFileProgress,
  void Function()? onTranslations,
}) async {
  final importDir = await Directory(App.cachePath).createTemp('venera_comics_import_');
  final events = ReceivePort();
  final replies = StreamIterator<dynamic>(events);
  SendPort? requests;
  Future<dynamic> receive() async {
    if (!await replies.moveNext() || replies.current == null) {
      throw const FormatException('Unexpected end of comic archive');
    }
    final reply = replies.current;
    if (reply case (Object error, StackTrace stack)) {
      Error.throwWithStackTrace(error, stack);
    }
    return reply;
  }

  try {
    if (file is AndroidFile) {
      final local = importDir.joinFile('source');
      await copyFileStreaming(file, local);
      file = local;
    }
    await Isolate.spawn(
      _extractEntries,
      (file.path, events.sendPort),
      onExit: events.sendPort,
    );
    final (port, names) = await receive() as (SendPort, Set<String>);
    requests = port;
    Future<void> extract(String name, String destination) async {
      port.send((name, destination));
      await receive();
    }

    final staged = importDir.joinFile('entry');
    Future<Map<String, dynamic>> readJson(String name) async {
      await extract(name, staged.path);
      return jsonDecode(await staged.readAsString()) as Map<String, dynamic>;
    }

    final manifest = VeneraComicsManifest.fromJson(await readJson('manifest.json'));
    final filesByComic = <String, List<String>>{
      for (final entry in manifest.comics)
        'comics/${_archiveRelative('${entry.id}_${entry.comicType}')}': [],
    };
    for (final name in names) {
      if (!name.startsWith('comics/')) continue;
      final parent = p.posix.dirname(name);
      final root = filesByComic.containsKey(parent) ? parent : p.posix.dirname(parent);
      filesByComic[root]?.add(name.substring(root.length + 1));
    }
    var imported = 0;
    final total = manifest.comics.length;

    for (var i = 0; i < total; i++) {
      final entry = manifest.comics[i];
      final comicDirName = _archiveRelative('${entry.id}_${entry.comicType}');
      final root = 'comics/$comicDirName';
      final meta = await readJson('$root/meta.json');
      if (meta['id'] != entry.id || meta['comicType'] != entry.comicType) {
        throw const FormatException('Comic archive metadata does not match');
      }
      final ref = meta['customCover'];
      final sourceKey = meta['coverSourceKey'];
      final hasCustomCover = importCustomCovers && ref is String && sourceKey is String &&
          ComicCoverStore.sourceType(sourceKey).value == entry.comicType;
      final storedCover = meta['cover'] as String?;
      final coverName = storedCover ?? 'cover.jpg';
      final cover = _archiveRelative(coverName);
      final hasCover = names.contains('$root/$cover');
      final existing = LocalManager().find(
        entry.id,
        ComicType(entry.comicType),
      );
      final destDir = Directory(
        existing?.baseDir ?? _archivePath(LocalManager().path, comicDirName),
      );
      final importedDirectories = <String, String>{};

      final comic = LocalComic(
        id: meta['id'] as String,
        title: meta['title'] as String,
        subtitle: (meta['subtitle'] as String?) ?? '',
        tags: List<String>.from(meta['tags'] ?? []),
        directory: existing?.directory ?? comicDirName,
        chapters: ComicChapters.fromJsonOrNull(meta['chapters']),
        cover: hasCover ? coverName : existing?.cover ?? coverName,
        description:
            meta['description'] as String? ?? existing?.description ?? '',
        comicType: ComicType(meta['comicType'] as int),
        downloadedChapters: List<String>.from(meta['downloadedChapters'] ?? []),
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (meta['createdAt'] as int?) ?? 0,
        ),
        chapterDirectories: importedDirectories,
      );

      if (hasCustomCover && ComicCoverStore.nameOf(ref) != null) {
        final target = ComicCoverStore.fileFor(ref)!;
        await ComicCoverStore.installFile(target, (path) =>
            extract('${ComicCollectionStore.coverDirName}/${target.name}', path));
      }
      if (!await destDir.exists()) await destDir.create(recursive: true);
      final files = <String>{if (hasCover) cover};
      if (entry.hasImages) {
        final pageDirectories = <String>{};
        for (final relative in filesByComic[root]!) {
          final name = p.posix.basename(relative);
          final directory = p.posix.dirname(relative);
          final image = FileType.fromExtension(p.posix.extension(name).toLowerCase())
              .mime.startsWith('image/');
          if (!image || (directory == '.' && comic.hasChapters)) continue;
          files.add(relative);
          if (!name.startsWith('cover.')) {
            if (directory == '.') {
              importedDirectories[''] = '';
            } else {
              pageDirectories.add(directory);
            }
          }
        }
        for (final chapter in comic.downloadedChapters) {
          final directory = LocalManager.getChapterDirectoryName(chapter);
          if (pageDirectories.contains(directory)) importedDirectories[chapter] = directory;
        }
      }
      var done = 0;
      final created = <String>{};
      onFileProgress?.call(done, files.length, comic.title);
      for (final relative in files) {
        if (destDir.path.startsWith('android://')) {
          var parent = destDir.path;
          for (final part in p.posix.split(relative)..removeLast()) {
            parent = FilePath.join(parent, part);
            if (!created.add(parent)) continue;
            final directory = Directory(parent);
            if (!await directory.exists()) await directory.create();
          }
        }
        await extract('$root/$relative', staged.path);
        await _installPage(staged, _archivePath(destDir.path, relative));
        done++;
        onFileProgress?.call(done, files.length, comic.title);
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

    if (importTranslations && names.contains('translations.venera')) {
      onTranslations?.call();
      final translations = importDir.joinFile('translations.venera');
      await extract('translations.venera', translations.path);
      await importAppData(translations, requireTranslationsOnly: true);
    }
    return imported;
  } finally {
    if (requests != null) {
      requests.send(null);
      if (replies.current != null) await replies.moveNext();
    }
    await replies.cancel();
    events.close();
    await importDir.deleteIgnoreError(recursive: true);
  }
}
