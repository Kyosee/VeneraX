import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:venera/utils/translations.dart';
import 'cbz.dart';
import 'io.dart';
import 'local_comic_scanner.dart';
import 'pdf_import.dart';
import 'venera_comics.dart';

/// Where a running comic import is, for the import dialog and the background
/// notification (issue #347).
class ImportComicProgress {
  const ImportComicProgress(
    this.message, {
    required this.done,
    required this.total,
    this.current,
  });

  /// Localized phase with its count, e.g. "Scanning folders 3/90".
  final String message;
  final int done;
  final int total;

  /// The comic, folder or file being worked on.
  final String? current;

  double? get value => total <= 0 ? null : (done / total).clamp(0.0, 1.0);
}

class ImportComic {
  final String? selectedFolder;
  final bool copyToLocal;
  final void Function(ImportComicProgress progress)? onProgress;

  const ImportComic({
    this.selectedFolder,
    this.copyToLocal = true,
    this.onProgress,
  });

  static const _scanningPhase = 'Scanning folders @done/@total';
  static const _copyingPhase = 'Copying to local storage @done/@total';
  static const _addingPhase = 'Adding to library @done/@total';
  static const _importingPhase = 'Importing @done/@total';

  void _report(
    String phase,
    int done,
    int total, {
    String? current,
    LoadingDialogController? dialog,
  }) {
    if (onProgress == null && dialog == null) return;
    final progress = ImportComicProgress(
      phase.tlParams({'done': done, 'total': total}),
      done: done,
      total: total,
      current: current,
    );
    onProgress?.call(progress);
    dialog?.setMessage(progress.message);
    dialog?.setProgress(progress.value);
  }

  Future<bool> cbz() async {
    var file = await selectFile(ext: ['cbz', 'zip', '7z', 'cb7']);
    if (file == null) {
      return false;
    }
    return cbzFile(File(file.path));
  }

  Future<bool> cbzFile(File file) => _importFiles([file]);

  Future<bool> files() async {
    _report('Preparing', 0, 0);
    final List<FileSelectResult> selected;
    try {
      selected = await selectComicFiles();
    } catch (error, stack) {
      Log.error('Import Comic', error.toString(), stack);
      App.rootContext.showMessage(
        message: (diskFullMessageKey(error) ?? 'Failed to read local files').tl,
      );
      return false;
    }
    if (selected.isEmpty) return false;
    try {
      if (selected.length == 1) {
        final source = File(selected.single.path);
        final name = selected.single.name.toLowerCase();
        if (name.endsWith('.pdf')) return await pdfFile(source);
        if (name.endsWith('.venera_comics')) {
          return await _importFiles([source], selectedName: name);
        }
        if (CBZ.isImportFile(source)) return await cbzFile(source);
      }
      final files = selected.map((item) => File(item.path)).toList();
      return await _importFiles(files);
    } finally {
      for (final file in selected) {
        await file.release();
      }
    }
  }

  Future<bool> pdfFile(File file) async {
    final controller = showLoadingDialog(
      App.rootContext,
      allowCancel: false,
      barrierDismissible: false,
      withProgress: true,
      message: 'Import Comics'.tl,
    );
    LocalComic comic;
    try {
      comic = await importPdfComic(
        file,
        localPath: LocalManager().path,
        cachePath: App.cachePath,
        onProgress: controller.setProgress,
      );
    } catch (e, s) {
      Log.error('Import PDF', e.toString(), s);
      App.rootContext.showMessage(
        message:
            (diskFullMessageKey(e) ??
                    'Unable to import PDF. The file may be damaged or require a password.')
                .tl,
      );
      return false;
    } finally {
      controller.close();
    }
    return registerComics({
      selectedFolder: [comic],
    }, false);
  }

  Future<bool> _importFiles(List<File> files, {String? selectedName}) async {
    files.sort((first, second) => CBZ.naturalCompare(first.name, second.name));
    final controller = onProgress == null
        ? showLoadingDialog(
            App.rootContext,
            allowCancel: false,
            barrierDismissible: false,
          )
        : null;
    final comics = <LocalComic>[];
    var restored = 0;
    final timer = Stopwatch()..start();
    String? failure;
    void failed(Object error) {
      failure = diskFullMessageKey(error) ?? failure ?? 'Import failed';
    }

    try {
      for (final (index, file) in files.indexed) {
        final name = selectedName ?? file.name;
        final bundle = name.toLowerCase().endsWith('.venera_comics');
        _report(
          bundle ? 'Extracting' : _importingPhase,
          index,
          bundle && files.length == 1 ? 0 : files.length,
          current: files.length > 1 ? name : null,
          dialog: controller,
        );
        try {
          if (bundle) {
            await importVeneraComics(
              file,
              onFileProgress: (done, total, title) {
                if (total == 0) return;
                if (done > 0 && done < total && timer.elapsedMilliseconds < 250) {
                  return;
                }
                timer.reset();
                _report(_copyingPhase, done, total, current: title);
              },
              onProgress: (done, total) {
                restored++;
                _report(_addingPhase, done, total);
              },
              onTranslations: () => _report('Importing translations', 0, 0),
            );
          } else if (CBZ.isImportFile(file)) {
            comics.addAll(await CBZ.importAll(
              file,
              onPdfProgress: (name, progress) {
                final percent = (progress * 100).round();
                _report('Converting PDF @done%', percent, 100,
                    current: name, dialog: controller);
              },
              onFailure: failed,
            ));
          } else {
            failure ??= 'No valid comics found';
          }
        } catch (error, stack) {
          Log.error('Import Comic', error.toString(), stack);
          failed(error);
        }
        if (failure == 'Not enough storage space') break;
      }
    } finally {
      controller?.close();
    }
    if (comics.isEmpty && restored == 0) {
      App.rootContext.showMessage(message: (failure ?? 'No valid comics found').tl);
      return false;
    }
    return registerComics(
      {selectedFolder: comics},
      false,
      restored: restored,
      warning: failure == null || failure == 'Not enough storage space'
          ? failure
          : 'Some files could not be imported',
    );
  }

  Future<bool> ehViewer() async {
    var dbFile = await selectFile(ext: ['db']);
    final picker = DirectoryPicker();
    final comicSrc = await picker.pickDirectory();
    Map<String?, List<LocalComic>> imported = {};
    if (dbFile == null || comicSrc == null) {
      return false;
    }

    bool cancelled = false;
    var controller = showLoadingDialog(App.rootContext, onCancel: () {
      cancelled = true;
    });

    try {
      var db = openRawDatabase(dbFile.path);

      var scanned = 0;
      var total = 0;

      Future<List<LocalComic>> validateComics(List<sql.Row> comics) async {
        List<LocalComic> imported = [];
        for (var comic in comics) {
          if (cancelled) {
            return imported;
          }
          var comicDir = Directory(
              FilePath.join(comicSrc.path, comic['DIRNAME'] as String));
          String titleJP =
              comic['TITLE_JPN'] == null ? "" : comic['TITLE_JPN'] as String;
          String title = titleJP == "" ? comic['TITLE'] as String : titleJP;
          _report(
            _scanningPhase,
            scanned++,
            total,
            current: title,
            dialog: controller,
          );
          int timeStamp = comic['TIME'] as int;
          DateTime downloadTime = timeStamp != 0
              ? DateTime.fromMillisecondsSinceEpoch(timeStamp)
              : DateTime.now();
          var comicObj = await _checkSingleComic(comicDir,
              title: title,
              tags: [
                //1 >> x
                [
                  "MISC",
                  "DOUJINSHI",
                  "MANGA",
                  "ARTISTCG",
                  "GAMECG",
                  "IMAGE SET",
                  "COSPLAY",
                  "ASIAN PORN",
                  "NON-H",
                  "WESTERN",
                ][(log(comic['CATEGORY'] as int) / ln2).floor()]
              ],
              createTime: downloadTime);
          if (comicObj == null) {
            continue;
          }
          imported.add(comicObj);
        }
        return imported;
      }

      var tags = <String>[""];
      tags.addAll(db.select("""
            SELECT * FROM DOWNLOAD_LABELS LB
            ORDER BY  LB.TIME DESC;
          """).map((r) => r['LABEL'] as String).toList());

      // Query every label up front so the scan knows its total.
      final comicLists = <String, List<sql.Row>>{
        for (var tag in tags)
          tag: db.select("""
              SELECT *
              FROM DOWNLOAD_DIRNAME DN
              LEFT JOIN DOWNLOADS DL
              ON DL.GID = DN.GID
              WHERE DL.LABEL ${tag == '' ? 'IS NULL' : '= \'$tag\''} AND DL.STATE = 3
              ORDER BY DL.TIME DESC
            """).toList(),
      };
      total = comicLists.values.fold(0, (sum, list) => sum + list.length);

      for (var tag in tags) {
        if (cancelled) {
          break;
        }
        var folderName = tag == '' ? '(EhViewer)Default'.tl : '(EhViewer)$tag';
        var comicList = comicLists[tag]!;

        var validComics = await validateComics(comicList);
        imported[folderName] = validComics;
        if (validComics.isNotEmpty &&
            !LocalFavoritesManager().existsFolder(folderName)) {
          LocalFavoritesManager().createFolder(folderName);
        }
      }
      db.dispose();

      //Android specific
      var cache = FilePath.join(App.cachePath, dbFile.name);
      await File(cache).deleteIgnoreError();
    } catch (e, s) {
      Log.error("Import Comic", e.toString(), s);
      App.rootContext.showMessage(message: e.toString());
    }
    controller.close();
    if (cancelled) return false;
    return registerComics(imported, copyToLocal);
  }

  Future<bool> directoryAt(Directory path, {required bool single}) async {
    Map<String?, List<LocalComic>> imported = {selectedFolder: []};
    try {
      if (single) {
        _report(_scanningPhase, 0, 1, current: path.name);
        var result = await _checkSingleComic(path);
        if (result != null) {
          imported[selectedFolder]!.add(result);
        } else {
          App.rootContext.showMessage(message: "Invalid Comic".tl);
          return false;
        }
      } else {
        // List first so the scan can report how far it has got.
        final folders = (await path.list().toList())
            .whereType<Directory>()
            .toList();
        for (var i = 0; i < folders.length; i++) {
          _report(_scanningPhase, i, folders.length, current: folders[i].name);
          var result = await _checkSingleComic(folders[i]);
          if (result != null) {
            imported[selectedFolder]!.add(result);
          }
        }
      }
    } catch (e, s) {
      Log.error("Import Comic", e.toString(), s);
      App.rootContext.showMessage(message: 'Failed to read local files'.tl);
      return false;
    }
    if (imported[selectedFolder]!.isEmpty) {
      App.rootContext.showMessage(message: 'No valid comics found'.tl);
      return false;
    }
    return registerComics(imported, copyToLocal);
  }

  Future<bool> importFolder(Future<bool?> Function(bool) chooseMultiple) async {
    final picker = DirectoryPicker();
    try {
      final path = await picker.pickDirectory();
      if (path == null) return false;
      final files = <File>[];
      var hasPages = false;
      var hasMetadata = false;
      var hasFolders = false;
      const metadata = ['details.json', 'comicinfo.xml', 'metadata.json'];
      await for (final entry in path.list()) {
        final name = entry.name.toLowerCase();
        if (name.startsWith('._') || name == '__macosx') continue;
        if (entry is Directory) {
          hasFolders = true;
        } else if (entry is File) {
          if (CBZ.isImportFile(entry) || name.endsWith('.venera_comics')) files.add(entry);
          if (isLocalComicImage(entry)) hasPages = true;
          if (metadata.contains(name)) hasMetadata = true;
        }
      }
      if (files.isNotEmpty) return await _importFiles(files);
      if (!hasPages && !hasFolders) {
        App.rootContext.showMessage(message: 'No valid comics found'.tl);
        return false;
      }
      final multiple = await chooseMultiple(!hasMetadata && !hasPages);
      if (multiple == null) return false;
      return await directoryAt(path, single: !multiple);
    } catch (error, stack) {
      Log.error('Import Comic', error.toString(), stack);
      App.rootContext.showMessage(
        message: (diskFullMessageKey(error) ?? 'Failed to read local files').tl,
      );
      return false;
    } finally {
      await picker.release();
    }
  }

  Future<bool> localDownloads() async {
    var localDir = LocalManager().directory;
    Map<String?, List<LocalComic>> imported = {null: []};
    bool cancelled = false;
    var controller = showLoadingDialog(App.rootContext, onCancel: () {
      cancelled = true;
    });
    try {
      if (!await localDir.exists()) {
        App.rootContext.showMessage(message: "Local path not found".tl);
        controller.close();
        return false;
      }
      final folders = (await localDir.list().toList())
          .whereType<Directory>()
          .toList();
      for (var i = 0; i < folders.length; i++) {
        if (cancelled) {
          break;
        }
        final entry = folders[i];
        _report(
          _scanningPhase,
          i,
          folders.length,
          current: entry.name,
          dialog: controller,
        );
        var result = await _checkSingleComic(
          entry,
          useRelativePath: true,
        );
        if (result != null) {
          imported[null]!.add(result);
        }
      }
      if (!cancelled && imported[null]!.isEmpty) {
        App.rootContext.showMessage(message: "No valid comics found".tl);
      }
    } catch (e, s) {
      Log.error("Import Comic", e.toString(), s);
      App.rootContext.showMessage(message: e.toString());
    }
    controller.close();
    if (cancelled) return false;
    return registerComics(imported, false);
  }

  //Automatically search for cover image and chapters
  Future<LocalComic?> _checkSingleComic(Directory directory,
      {String? id,
      String? title,
      String? subtitle,
      List<String>? tags,
      DateTime? createTime,
      bool useRelativePath = false}) {
    return scanLocalComicDirectory(
      directory,
      id: id,
      title: title,
      subtitle: subtitle,
      tags: tags,
      createTime: createTime,
      useRelativePath: useRelativePath,
    );
  }

  static Future<Map<String, String>> _copyDirectories(
      Map<String, dynamic> data) async {
    return overrideIO(() async {
      var toBeCopied = data['toBeCopied'] as List<String>;
      var destination = data['destination'] as String;
      Map<String, String> result = {};
      for (var dir in toBeCopied) {
        var source = Directory(dir);
        var dest = Directory("$destination/${source.name}");
        if (dest.existsSync()) {
          // The destination directory already exists, and it is not managed by the app.
          // Rename the old directory to avoid conflicts.
          Log.info("Import Comic",
              "Directory already exists: ${source.name}\nRenaming the old directory.");
          dest.renameSync(
              findValidDirectoryName(dest.parent.path, "${dest.path}_old"));
        }
        dest.createSync();
        await copyDirectory(source, dest);
        result[source.path] = dest.path;
      }
      return result;
    });
  }

  Future<Map<String?, List<LocalComic>>> _copyComicsToLocalDir(
      Map<String?, List<LocalComic>> comics) async {
    var destPath = LocalManager().path;
    Map<String?, List<LocalComic>> result = {};
    final total = comics.values
        .expand((list) => list)
        .where((c) => !c.directory.startsWith(destPath))
        .length;
    var copied = 0;
    for (var favoriteFolder in comics.keys) {
      result[favoriteFolder] = comics[favoriteFolder]!
          .where((c) => c.directory.startsWith(destPath))
          .toList();
      comics[favoriteFolder]!
          .removeWhere((c) => c.directory.startsWith(destPath));

      // One comic per isolate run, so progress can be reported between them.
      for (var c in comics[favoriteFolder]!) {
        _report(_copyingPhase, copied, total, current: c.title);
        try {
          var pathMap =
              await compute<Map<String, dynamic>, Map<String, String>>(
                  _copyDirectories, {
            'toBeCopied': [c.directory],
            'destination': destPath,
          });
          //Construct a new object since LocalComic.directory is a final String
          result[favoriteFolder]!.add(LocalComic(
            id: c.id,
            title: c.title,
            subtitle: c.subtitle,
            tags: c.tags,
            directory: pathMap[c.directory]!,
            chapters: c.chapters,
            cover: c.cover,
            comicType: c.comicType,
            downloadedChapters: c.downloadedChapters,
            createdAt: c.createdAt,
            description: c.description,
            chapterDirectories: c.chapterDirectories,
          ));
          copied++;
        } catch (e, s) {
          App.rootContext.showMessage(message: "Failed to copy comics".tl);
          Log.error("Import Comic", e.toString(), s);
          return result;
        }
      }
    }
    return result;
  }

  Future<bool> registerComics(
    Map<String?, List<LocalComic>> importedComics,
    bool copy, {
    int restored = 0,
    String? warning,
  }) async {
    try {
      if (copy) {
        importedComics = await _copyComicsToLocalDir(importedComics);
      }
      int importedCount = 0;
      final total = importedComics.values.fold(
        0,
        (sum, list) => sum + list.length,
      );
      if (total + restored == 0) return false;
      for (var folder in importedComics.keys) {
        for (var comic in importedComics[folder]!) {
          _report(_addingPhase, importedCount, total, current: comic.title);
          // Let the dialog repaint between comics; each add is synchronous.
          await Future<void>.delayed(Duration.zero);
          var id = LocalManager().findValidId(ComicType.local);
          await LocalManager().add(comic, id);
          importedCount++;
          if (folder != null) {
            LocalFavoritesManager().addComic(
                folder,
                FavoriteItem(
                    id: id,
                    name: comic.title,
                    coverPath: comic.cover,
                    author: comic.subtitle,
                    type: comic.comicType,
                    tags: comic.tags,
                    favoriteTime: comic.createdAt));
          }
        }
      }
      final message = 'Imported @a comics'.tlParams({'a': importedCount + restored});
      App.rootContext.showMessage(
        message: warning == null ? message : '$message\n${warning.tl}',
      );
    } catch (e, s) {
      App.rootContext.showMessage(message: "Failed to register comics".tl);
      Log.error("Import Comic", e.toString(), s);
      return false;
    }
    return true;
  }
}
