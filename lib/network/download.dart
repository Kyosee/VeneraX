import 'dart:async';
import 'dart:isolate';

import 'package:flutter/widgets.dart' show ChangeNotifier;
import 'package:flutter_saf/flutter_saf.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_collection_chapter_id.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_source/collection_source.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/download_keepalive.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/images.dart';
import 'package:venera/utils/archive.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/file_type.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/io.dart';

import 'file_downloader.dart';

abstract class DownloadTask with ChangeNotifier {
  /// 0-1
  double get progress;

  bool get isError;

  bool get isPaused;

  bool get needsNetworkKeepAlive => !isPaused && !isError;

  /// bytes per second
  int get speed;

  /// Estimated time remaining, or null when it can't be estimated yet (no
  /// throughput sample, unknown total). Shown in the download list (#12).
  Duration? get eta => null;

  void cancel();

  void pause();

  void resume();

  String get title;

  String? get cover;

  String get message;

  /// root path for the comic. If null, the task is not scheduled.
  String? path;

  /// Whether the task was actively running when its state was last persisted.
  /// Lets the queue auto-resume genuinely-interrupted downloads on restart
  /// without reviving tasks the user had manually paused.
  bool wasRunning = false;

  /// How many times the queue has auto-retried this task after it errored.
  /// Bounded by [LocalManager] so a permanently-failing task eventually stops
  /// retrying and waits for the user. Reset when the user retries manually.
  int autoRetryCount = 0;

  /// True when the user explicitly paused this task (vs. it merely waiting its
  /// turn in the queue). The queue won't auto-resume a user-paused task, and it
  /// stays paused across restarts. Set by [pause]/[resume] paths via the queue.
  bool userPaused = false;

  /// The task got every page it could but some kept failing. The user may
  /// accept the comic as it is instead of retrying.
  bool get canKeepDownloadedPages => false;

  void keepDownloadedPages() {}

  /// convert current state to json, which can be used to restore the task
  Map<String, dynamic> toJson();

  LocalComic toLocalComic();

  String get id;

  ComicType get comicType;

  static DownloadTask? fromJson(Map<String, dynamic> json) {
    switch (json["type"]) {
      case "ImagesDownloadTask":
        return ImagesDownloadTask.fromJson(json);
      case "ArchiveDownloadTask":
        return ArchiveDownloadTask.fromJson(json);
      default:
        return null;
    }
  }

  @override
  bool operator ==(Object other) {
    return other is DownloadTask &&
        other.id == id &&
        other.comicType == comicType;
  }

  @override
  int get hashCode => Object.hash(id, comicType);
}

class ImagesDownloadTask extends DownloadTask with _TransferSpeedMixin {
  final ComicSource source;

  final String comicId;

  /// comic details. If null, the comic details will be fetched from the source.
  ComicDetails? comic;

  /// chapters to download. If null, all chapters will be downloaded.
  List<String>? chapters;

  @override
  String get id => comicId;

  @override
  ComicType get comicType => ComicType(source.key.hashCode);

  String? comicTitle;

  /// Cover url already known by whoever created the task. A queued task only
  /// fetches comic details (and the real cover) once it starts running, so
  /// without this the whole queue would render blank covers while waiting.
  final String? comicCover;

  final bool redownload;
  bool _completed = false;
  bool get isComplete => _completed;
  bool _committing = false;
  final _pendingWrites = <Future<File>>{};

  bool _stageIsCommitted(LocalComic? local) {
    final stage = path;
    if (stage == null || local == null) return false;
    return local.chapterDirectories.values.any((value) {
      final directory = FilePath.join(local.baseDir, value);
      return directory == stage ||
          directory.startsWith('$stage${Platform.pathSeparator}');
    });
  }

  bool _validateRepairTarget() {
    if (!redownload) return true;
    final previous = LocalManager().find(id, comicType);
    if (previous != null &&
        previous.hasChapters == (comic!.chapters != null) &&
        (!previous.hasChapters ||
            (chapters?.length == 1 &&
                previous.downloadedChapters.contains(chapters!.single)))) {
      return true;
    }
    _setError(
      'Chapter information has changed. Refresh comic details before downloading.'
          .tl,
    );
    return false;
  }

  ImagesDownloadTask({
    required this.source,
    required this.comicId,
    this.comic,
    this.chapters,
    this.comicTitle,
    this.comicCover,
    this.redownload = false,
  });

  @override
  void cancel() {
    if (_completed || _committing) return;
    _isRunning = false;
    _cancelInFlight();
    stopRecorder();
    if (redownload) {
      final local = LocalManager().find(id, comicType);
      final stage = path;
      final active = _stageIsCommitted(local);
      LocalManager().removeTask(this);
      notifyListeners();
      if (stage != null && !active) {
        unawaited(
          Future.wait(_pendingWrites.toList()).catchError((_) => <File>[]).then(
            (_) {
              return Directory(stage).deleteIgnoreError(recursive: true);
            },
          ),
        );
      }
      return;
    }
    LocalManager().removeTask(this);
    var local = LocalManager().find(id, comicType);
    if (path != null) {
      if (local == null) {
        Future.sync(() async {
          await Future.wait(
            _pendingWrites.toList(),
          ).catchError((_) => <File>[]);
          try {
            await Directory(path!).delete(recursive: true);
          }
          catch(e) {
            Log.error("Download", "Failed to delete directory: $e");
          }
        });
      } else if (chapters != null) {
        unawaited(
          Future.wait(_pendingWrites.toList()).catchError((_) => <File>[]).then(
            (_) async {
              for (var c in chapters!) {
                if (local.downloadedChapters.contains(c)) continue;
                await Directory(
                  local.chapterDirectory(c),
                ).deleteIgnoreError(recursive: true);
              }
            },
          ),
        );
      }
    }
  }

  @override
  String? get cover => _cover ?? comic?.cover ?? comicCover;

  @override
  String get message => _message;

  /// Cancel unfinished pages and forget them, so a later run re-downloads them
  /// instead of racing a stale wrapper for the same file.
  void _cancelInFlight() {
    tasks.removeWhere((_, task) {
      if (task.isComplete) return false;
      task.cancel();
      return true;
    });
  }

  @override
  void pause() {
    if (isPaused || _committing) {
      return;
    }
    _isRunning = false;
    _message = "Paused".tl;
    _currentSpeed = 0;
    _cancelInFlight();
    stopRecorder();
    notifyListeners();
    // Persist the paused state (wasRunning=false) so a manual pause is not
    // auto-resumed on next launch.
    LocalManager().saveCurrentDownloadingTasks();
  }

  @override
  double get progress {
    if (_totalChapters > 0) {
      // Blend whole-chapter progress with the current chapter's in-flight image
      // fraction so the bar advances smoothly instead of jumping a full chapter
      // at a time (#11).
      var base = _chapter / _totalChapters;
      var images = _images;
      var key = (images != null && _chapter < images.keys.length)
          ? images.keys.elementAt(_chapter)
          : null;
      var chapterImages = key == null ? null : images![key];
      if (chapterImages != null && chapterImages.isNotEmpty) {
        base += (_index / chapterImages.length) / _totalChapters;
      }
      return base.clamp(0.0, 1.0);
    }
    return _totalCount == 0 ? 0 : _downloadedCount / _totalCount;
  }

  @override
  Duration? get eta {
    if (isPaused || isError || _imagesPerSecond <= 0) return null;
    final remaining = (_totalCount - _downloadedCount).clamp(0, _totalCount);
    if (remaining <= 0) return null;
    return Duration(seconds: (remaining / _imagesPerSecond).ceil());
  }

  bool _isRunning = false;

  /// Bumped by every [resume]. A run that was paused and superseded while
  /// awaiting must not touch shared progress state once it wakes up.
  int _runId = 0;

  bool _isError = false;

  String _message = "Fetching comic info...".tl;

  String? _cover;

  /// All images to download, key is chapter name
  Map<String, List<String>>? _images;

  /// Complete source lists, including pages whose image download failed.
  Map<String, int> get chapterPageCounts => {
    for (final entry in _images?.entries ?? <MapEntry<String, List<String>>>[])
      if (entry.value.isNotEmpty)
        entry.key.isEmpty ? '0' : entry.key: entry.value.length,
  };

  /// Downloaded image count
  int _downloadedCount = 0;

  /// Total image count
  int _totalCount = 0;

  /// Total chapters to download
  int _totalChapters = 0;

  /// Current downloading image index
  int _index = 0;

  /// Current downloading chapter, index of [_images]
  int _chapter = 0;

  /// Pages that exhausted their retries, by chapter key. They are skipped so
  /// the rest of the comic keeps downloading, and fetched again on retry.
  Map<String, List<int>> _missingPages = {};

  /// Failed pages in a row. A long run means the source or network is broken
  /// rather than a single page, so the task stops instead of skipping them.
  int _consecutiveFailures = 0;

  static const _maxConsecutiveFailures = 5;

  bool _canKeepPages = false;

  int get _missingCount =>
      _missingPages.values.fold(0, (sum, pages) => sum + pages.length);

  @override
  bool get canKeepDownloadedPages =>
      !redownload && _downloadedCount > 0 && _canKeepPages && isError;

  @override
  void keepDownloadedPages() async {
    if (!canKeepDownloadedPages || _committing) return;
    _committing = true;
    try {
      await LocalManager().completeTask(this);
      _canKeepPages = false;
      _missingPages.clear();
      _isError = false;
      _completed = true;
      notifyListeners();
    } catch (e, s) {
      Log.error('Download', 'Could not save downloaded pages', s);
      _setError('Downloaded files are missing or incomplete. Please retry.'.tl);
    } finally {
      _committing = false;
    }
  }

  /// Smoothed images-per-second throughput (EMA), driven once per second from
  /// [onNextSecond]. Used to estimate [eta]. Zero until the first full second.
  double _imagesPerSecond = 0;

  /// Downloaded-count snapshot at the previous tick, to derive per-second rate.
  int _lastDownloadedCount = 0;

  var tasks = <int, _ImageDownloadWrapper>{};

  int get _maxConcurrentTasks =>
      (appdata.settings["downloadThreads"] as num).toInt();

  /// Resolves a chapter's page list for downloading.
  ///
  /// A collection serves already-downloaded chapters as `file://` paths so the
  /// reader can use them offline, but this path feeds the URLs straight to the
  /// HTTP client. Asking the collection for the download variant makes it skip
  /// that shortcut and return real network URLs.
  Future<Res<List<String>>> _loadPagesForDownload(String? ep) async {
    Res<List<String>> checked(Res<List<String>> result) {
      if (!result.error && result.data.isEmpty) {
        Log.warning('Download', 'Source returned an empty chapter image list');
        return Res.error('No images were returned for this chapter'.tl);
      }
      return result;
    }

    if (ComicCollectionStore.isCollectionSourceKey(source.key)) {
      final result = await loadCollectionPages(comicId, ep, forDownload: true);
      if (!result.error) {
        final store = TranslationStore();
        if (store.recordChapterPageCount(
              source.key, comicId, ep ?? '0', result.data.length,
            ) &&
            store.hasTranslationsForComic(source.key, comicId)) {
          DataSync().onTranslationsChanged();
        }
      }
      return checked(result);
    }
    return checked(await source.loadComicPages!(comicId, ep));
  }

  Future<void> _resolveCollectionDownloadChapters(
    bool Function() isCurrent,
  ) async {
    if (!isCurrent()) return;
    final current = comic!.chapters;
    if (current == null) return;
    final pending = current.allChapters.keys
        .where((key) => chapters == null || chapters!.contains(key))
        .skip(_chapter);
    final replacements = <String, Map<String, String>>{};
    for (final key in pending) {
      final ref = decodeCollectionChapterId(key);
      if (ref == null ||
          ref.chapterId.isNotEmpty ||
          _images?[key] != null ||
          ComicType.fromKey(ref.sourceKey) == ComicType.local) {
        continue;
      }
      // Failed member details use the same empty id as single-chapter comics.
      // Resolve it before sending a null chapter argument to the member source.
      final memberSource = ComicSource.find(ref.sourceKey);
      if (memberSource?.loadComicInfo == null) {
        throw 'The source of this comic is not installed'.tl;
      }
      final result = await memberSource!.loadComicInfo!(ref.comicId);
      if (!isCurrent()) return;
      if (result.error) throw result.errorMessage!;
      final memberChapters = result.data.chapters?.allChapters;
      if (memberChapters == null) continue;
      if (memberChapters.isEmpty) throw 'Unknown chapter'.tl;
      replacements[key] = {
        for (final entry in memberChapters.entries)
          encodeCollectionChapterId(
            sourceKey: ref.sourceKey,
            comicId: ref.comicId,
            chapterId: entry.key,
          ): entry.value,
      };
    }
    if (replacements.isEmpty) return;

    Map<String, String> expand(Map<String, String> entries) => {
      for (final entry in entries.entries)
        ...replacements[entry.key] ?? {entry.key: entry.value},
    };
    comic = ComicDetails.fromJson({
      ...comic!.toJson(),
      'subtitle': comic!.subTitle,
      'chapters': current.isGrouped
          ? {
              for (final group in current.groups)
                group: expand(current.getGroup(group)),
            }
          : expand(current.allChapters),
    });
    // Only pending entries expand, so completed chapters keep their positions.
    chapters = chapters
        ?.expand((key) => replacements[key]?.keys ?? [key])
        .toList();
  }

  Directory _chapterDirectory(String chapterKey) {
    final local = redownload ? null : LocalManager().find(id, comicType);
    if (comic!.chapters == null) {
      return Directory(local?.chapterDirectory('') ?? path!);
    }
    final dir = Directory(
      local?.chapterDirectory(chapterKey) ??
          FilePath.join(
            path!,
            LocalManager.getChapterDirectoryName(chapterKey),
          ),
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  void _scheduleTasks() {
    if (!_isRunning ||
        _committing ||
        _images == null ||
        _chapter >= _images!.length) {
      return;
    }
    final runId = _runId;
    final chapterIndex = _chapter;
    final chapterKey = _images!.keys.elementAt(_chapter);
    var images = _images![chapterKey]!;
    Directory? saveTo;
    var downloading = 0;
    for (var i = _index; i < images.length; i++) {
      if (downloading >= _maxConcurrentTasks) {
        return;
      }
      if (tasks[i] != null) {
        // Finished or terminally failed pages free their slot; the chapter
        // pool records failures as missing.
        if (!tasks[i]!.isComplete && tasks[i]!.error == null) {
          downloading++;
        }
        continue;
      }
      saveTo ??= _chapterDirectory(chapterKey);
      var task = _ImageDownloadWrapper(this, chapterKey, images[i], saveTo, i);
      tasks[i] = task;
      task.wait().then((task) {
        if ((task.isComplete || task.error != null) &&
            _isRunning &&
            _runId == runId &&
            _chapter == chapterIndex) {
          _scheduleTasks();
        }
      });
      downloading++;
    }
  }

  /// Download every image of the current chapter with a completion-based
  /// concurrency pool: up to [_maxConcurrentTasks] images are in flight and the
  /// progress frontier advances over whichever finish first, so a single slow
  /// image no longer stalls the rest of the window (#2). Returns false if the
  /// task was paused, cancelled or errored (caller should stop); true when the
  /// whole chapter completed.
  Future<bool> _downloadChapterPool(
    List<String> images,
    String Function() buildMessage,
    bool Function() isCurrent,
  ) async {
    final chapterKey = _images!.keys.elementAt(_chapter);
    while (isCurrent() && _index < images.length) {
      _scheduleTasks();
      final pending = tasks.values
          .where((t) => !t.isComplete && t.error == null)
          .map((t) => t.wait())
          .toList();
      if (pending.isEmpty) {
        // Everything scheduled has finished; advance the frontier and exit.
        if (!_advanceFrontier(chapterKey)) return false;
        break;
      }
      // Wait for ANY in-flight image rather than the head specifically.
      await Future.any(pending);
      if (!isCurrent()) return false;
      if (!_advanceFrontier(chapterKey)) return false;
      _message = buildMessage();
      LocalManager().scheduleSaveDownloadingTasks();
    }
    return isCurrent();
  }

  /// Move past settled pages. A page that exhausted its retries is recorded as
  /// missing so the rest of the comic keeps downloading. Returns false after
  /// failing the task: on a local write error, or when enough pages fail in a
  /// row to point at the source or network rather than one page.
  bool _advanceFrontier(String chapterKey) {
    while (true) {
      final task = tasks[_index];
      if (task == null) return true;
      if (task.isComplete) {
        _consecutiveFailures = 0;
        _downloadedCount++;
      } else if (task.error != null) {
        Log.error("Download", "Page ${_index + 1}: ${task.error}");
        if (task.localWriteFailed ||
            ++_consecutiveFailures >= _maxConsecutiveFailures) {
          _setError("Error: ${task.error}");
          return false;
        }
        (_missingPages[chapterKey] ??= []).add(_index);
      } else {
        return true;
      }
      _index++;
    }
  }

  /// Retry pages recorded as missing by an earlier run. Returns false if the
  /// run was superseded or the task failed.
  Future<bool> _retryMissingPages(
    Map<String, List<int>> missing,
    bool Function() isCurrent,
  ) async {
    final batchSize = _maxConcurrentTasks < 1 ? 1 : _maxConcurrentTasks;
    for (final entry in missing.entries) {
      final images = _images?[entry.key];
      if (images == null) continue;
      final pages = entry.value.where((i) => i < images.length).toList();
      final saveTo = _chapterDirectory(entry.key);
      for (var start = 0; start < pages.length; start += batchSize) {
        if (!isCurrent()) return false;
        tasks.clear();
        final batch = pages.skip(start).take(batchSize);
        for (final i in batch) {
          tasks[i] = _ImageDownloadWrapper(this, entry.key, images[i], saveTo, i);
        }
        await Future.wait(tasks.values.map((t) => t.wait()));
        if (!isCurrent()) return false;
        for (final i in batch) {
          final task = tasks[i]!;
          if (task.localWriteFailed) {
            _setError("Error: ${task.error}");
            return false;
          }
          if (task.isComplete) {
            _missingPages[entry.key]?.remove(i);
            _downloadedCount++;
          }
        }
        _message = "$_downloadedCount/$_totalCount";
        notifyListeners();
      }
    }
    _missingPages.removeWhere((_, pages) => pages.isEmpty);
    LocalManager().scheduleSaveDownloadingTasks();
    return true;
  }

  @override
  void resume() {
    if (_isRunning || _completed || _committing) return;
    final running = _resume();
    final runId = _runId;
    unawaited(
      running.catchError((Object error, StackTrace stack) {
        if (!_isRunning || _runId != runId) return;
        Log.error(
          'Download',
          'Download could not continue (${error.runtimeType})',
          stack,
        );
        _setError(
          'Downloaded files are missing or incomplete. Please retry.'.tl,
        );
      }),
    );
  }

  Future<void> _resume() async {
    if (_isRunning) return;
    final runId = ++_runId;
    bool isCurrent() => _isRunning && _runId == runId;
    // Only pages missed by earlier runs get retried at the end; pages that fail
    // during this run already used their retries.
    final retryMissing = {
      for (final e in _missingPages.entries) e.key: [...e.value],
    };
    _consecutiveFailures = 0;
    _canKeepPages = false;
    _isError = false;
    _message = "Resuming...".tl;
    _isRunning = true;
    notifyListeners();
    runRecorder();
    // Persist wasRunning=true promptly so an interrupted download auto-resumes
    // on next launch even if it crashes before the first progress checkpoint.
    LocalManager().saveCurrentDownloadingTasks();

    await Future.wait(_pendingWrites.toList()).catchError((_) => <File>[]);
    if (!isCurrent()) return;

    // The database switch may survive a crash before the queue save does.
    if (redownload && _stageIsCommitted(LocalManager().find(id, comicType))) {
      _completed = true;
      _isRunning = false;
      stopRecorder();
      LocalManager().removeTask(this);
      notifyListeners();
      return;
    }

    if (comic == null) {
      _message = "Fetching comic info...".tl;
      notifyListeners();
      var res = await _runWithRetry(() async {
        var r = await source.loadComicInfo!(comicId);
        if (r.error) {
          throw r.errorMessage!;
        } else {
          return r.data;
        }
      });
      if (!isCurrent()) {
        return;
      }
      if (res.error) {
        _setError("Error: ${res.errorMessage}");
        return;
      } else {
        comic = res.data;
      }
    }

    if (!_validateRepairTarget()) return;

    if (path == null) {
      try {
        var dir = await LocalManager().findValidDirectory(
          comicId,
          comicType,
          comic!.title,
        );
        if (redownload) {
          dir = Directory(
            FilePath.join(
              dir.path,
              '.redownload-${DateTime.now().microsecondsSinceEpoch}',
            ),
          );
        }
        if (!(await dir.exists())) {
          await dir.create(recursive: true);
        }
        if (!isCurrent()) return;
        path = dir.path;
      } catch (e, s) {
        if (!isCurrent()) return;
        Log.error("Download", e.toString(), s);
        _setError("Error: $e");
        return;
      }
    }

    await LocalManager().saveCurrentDownloadingTasks();
    if (!isCurrent()) return;

    if (_cover != null) {
      try {
        if (!isValidThumbnail(await File(_cover!.substring(7)).readAsBytes())) {
          _cover = null;
        }
      } catch (_) {
        _cover = null;
      }
      if (!isCurrent()) return;
    }
    if (_cover == null) {
      _message = "Downloading cover...".tl;
      notifyListeners();
      var res = await _runWithRetry(() async {
        Uint8List? data;
        await for (var progress
            in ImageDownloader.loadThumbnail(comic!.cover, source.key)) {
          if (progress.imageBytes != null) {
            data = progress.imageBytes;
          }
        }
        if (data == null || !isValidThumbnail(data)) {
          throw 'Invalid cover image'.tl;
        }
        if (!isCurrent()) throw 'Download paused';
        var fileType = detectFileType(data);
        var file = File(FilePath.join(path!, "cover${fileType.ext}"));
        file.writeAsBytesSync(data);
        return "file://${file.path}";
      });
      if (!isCurrent()) return;
      if (res.error) {
        Log.error("Download", res.errorMessage!);
        _setError("Error: ${res.errorMessage}");
        return;
      } else {
        _cover = res.data;
        notifyListeners();
      }
      await LocalManager().saveCurrentDownloadingTasks();
    }

    if (_images == null) {
      if (comic!.chapters == null && source.loadComicInfo != null) {
        // Chapter info may be missing because the task was created from a
        // local-first placeholder (network details not yet resolved) or lost
        // during restore. Fetch authoritative details before deciding whether
        // this is a single- or multi-chapter comic, otherwise a multi-chapter
        // comic would download `chapter/null`. A genuinely single-chapter
        // comic keeps `chapters == null` and falls through to the path below.
        _message = "Fetching comic info...".tl;
        notifyListeners();
        var res = await _runWithRetry(() async {
          var r = await source.loadComicInfo!(comicId);
          if (r.error) {
            throw r.errorMessage!;
          } else {
            return r.data;
          }
        });
        if (!isCurrent()) return;
        if (res.error) {
          _setError("Error: ${res.errorMessage}");
          return;
        }
        comic = res.data;
        if (!_validateRepairTarget()) return;
        await LocalManager().saveCurrentDownloadingTasks();
      }
      if (comic!.chapters == null) {
        _message = "Fetching image list...".tl;
        notifyListeners();
        var res = await _runWithRetry(() async {
          var r = await _loadPagesForDownload(null);
          if (r.error) {
            throw r.errorMessage!;
          } else {
            return r.data;
          }
        });
        if (!isCurrent()) {
          return;
        }
        if (res.error) {
          Log.error("Download", res.errorMessage!);
          _setError("Error: ${res.errorMessage}");
          return;
        } else {
          _images = {'': res.data};
          _totalCount = _images!['']!.length;
        }
      } else {
        _images = {};
        _totalCount = 0;
      }
      _message = "$_downloadedCount/$_totalCount";
      notifyListeners();
      await LocalManager().saveCurrentDownloadingTasks();
    }
    if (!isCurrent()) return;

    if (_images!.values.any((pages) => pages.isEmpty)) {
      _images = null;
      _chapter = _index = _totalCount = _downloadedCount = 0;
      _setError('No images were returned for this chapter'.tl);
      return;
    }

    if (ComicCollectionStore.isCollectionSourceKey(source.key)) {
      final result = await _runWithRetry(
        () => _resolveCollectionDownloadChapters(isCurrent),
      );
      if (!isCurrent()) return;
      if (result.error) {
        _setError("Error: ${result.errorMessage}");
        return;
      }
      await LocalManager().saveCurrentDownloadingTasks();
    }

    if (comic!.chapters != null) {
      var chapterKeys = comic!.chapters!.allChapters.keys
          .where((i) => chapters == null || chapters!.contains(i))
          .toList();
      _totalChapters = chapterKeys.length;
      if (chapterKeys.isEmpty ||
          (chapters != null && !chapterKeys.toSet().containsAll(chapters!))) {
        _setError('No images were returned for this chapter'.tl);
        return;
      }
      var prefetchCount = 3;
      var chapterDelay = Duration.zero;
      var consecutiveFast = 0;
      const throttleThreshold = Duration(seconds: 20);
      var prefetchFutures = <String, Future<Res<List<String>>>>{};
      var prefetchStartTimes = <String, DateTime>{};

      void startPrefetch(int fromIndex) {
        for (var p = fromIndex;
            p < (fromIndex + prefetchCount).clamp(0, chapterKeys.length);
            p++) {
          var key = chapterKeys[p];
          if (_images![key] != null || prefetchFutures.containsKey(key)) {
            continue;
          }
          prefetchStartTimes[key] = DateTime.now();
          prefetchFutures[key] = _runWithRetry(() async {
            var r = await _loadPagesForDownload(key);
            if (r.error) {
              throw r.errorMessage!;
            } else {
              return r.data;
            }
          });
        }
      }

      for (var ci = _chapter; ci < chapterKeys.length; ci++) {
        if (!isCurrent()) return;
        var key = chapterKeys[ci];

        startPrefetch(ci);

        if (_images![key] == null) {
          _message = "Fetching image list (@a/@b)".tlParams({
            "a": ci + 1,
            "b": chapterKeys.length,
          });
          notifyListeners();

          if (chapterDelay > Duration.zero && ci > _chapter) {
            await Future.delayed(chapterDelay);
            if (!isCurrent()) return;
          }

          var startTime = prefetchStartTimes.remove(key) ?? DateTime.now();
          var future = prefetchFutures.remove(key) ?? _runWithRetry(() async {
            var r = await _loadPagesForDownload(key);
            if (r.error) {
              throw r.errorMessage!;
            } else {
              return r.data;
            }
          });
          var res = await future;
          var elapsed = DateTime.now().difference(startTime);
          if (!isCurrent()) return;
          if (res.error) {
            Log.error("Download", res.errorMessage!);
            _setError("Error: ${res.errorMessage}");
            return;
          }

          if (elapsed > throttleThreshold) {
            prefetchCount = 0;
            chapterDelay = const Duration(seconds: 5);
            consecutiveFast = 0;
            prefetchFutures.clear();
            prefetchStartTimes.clear();
          } else {
            consecutiveFast++;
            if (consecutiveFast >= 3 && prefetchCount < 3) {
              prefetchCount = 3;
              chapterDelay = Duration.zero;
            }
          }

          _images![key] = res.data;
          _totalCount += res.data.length;
          await LocalManager().saveCurrentDownloadingTasks();
          // A superseded run must not clear the current run's tasks below.
          if (!isCurrent()) return;
        }

        var images = _images![key]!;
        tasks.clear();
        final ok = await _downloadChapterPool(
          images,
          () => "Ep.@a @b/@c".tlParams({
            "a": ci + 1,
            "b": _index,
            "c": images.length,
          }),
          isCurrent,
        );
        if (!ok) return;
        _index = 0;
        _chapter++;
      }
    } else {
      while (_chapter < _images!.length) {
        if (!isCurrent()) return;
        var images = _images![_images!.keys.elementAt(_chapter)]!;
        tasks.clear();
        final ok = await _downloadChapterPool(
          images,
          () => "$_downloadedCount/$_totalCount",
          isCurrent,
        );
        if (!ok) return;
        _index = 0;
        _chapter++;
      }
    }

    if (retryMissing.isNotEmpty &&
        !await _retryMissingPages(retryMissing, isCurrent)) {
      return;
    }
    if (!isCurrent()) return;
    if (_missingPages.isNotEmpty) {
      // Not marked downloaded: a downloaded chapter can't be re-selected for
      // download, so the gaps could never be filled.
      _canKeepPages = true;
      _setError("Failed pages: @a".tlParams({"a": _missingCount}));
      return;
    }

    try {
      if (!isValidThumbnail(await File(_cover!.substring(7)).readAsBytes())) {
        _cover = null;
        _setError('Invalid cover image'.tl);
        return;
      }
      if (!await _verifyDownloadedFiles(isCurrent)) return;
    } catch (e, s) {
      if (!isCurrent()) return;
      Log.error('Download', 'Could not verify downloaded files', s);
      _setError('Downloaded files are missing or incomplete. Please retry.'.tl);
      return;
    }

    try {
      if (!isCurrent()) return;
      final previous = redownload ? LocalManager().find(id, comicType) : null;
      _committing = true;
      await LocalManager().completeTask(this);
      _completed = true;
      _isRunning = false;
      notifyListeners();
      if (previous != null) unawaited(_removeReplacedFiles(previous));
    } catch (e, s) {
      Log.error('Download', 'Could not save completed download', s);
      _setError('Downloaded files are missing or incomplete. Please retry.'.tl);
    } finally {
      _committing = false;
    }
    stopRecorder();
  }

  Future<bool> _verifyDownloadedFiles(bool Function() isCurrent) async {
    if (_images == null || _images!.isEmpty) {
      _setError('No images were returned for this chapter'.tl);
      return false;
    }
    for (final entry in _images!.entries) {
      if (!isCurrent()) return false;
      final directory = _chapterDirectory(entry.key);
      final saved = <int>{};
      if (await directory.exists()) {
        await for (final file in directory.list()) {
          if (file is! File) continue;
          final index = int.tryParse(file.name.split('.').first);
          if (index != null &&
              isValidDownloadedImage(await file.readAsBytes())) {
            saved.add(index);
          }
        }
      }
      if (!isCurrent()) return false;
      final missing = [
        for (var i = 0; i < entry.value.length; i++)
          if (!saved.contains(i)) i,
      ];
      if (missing.isNotEmpty) _missingPages[entry.key] = missing;
    }
    if (_missingPages.isNotEmpty) {
      _downloadedCount = _totalCount - _missingCount;
      Log.warning(
        'Download',
        'Saved file check found $_missingCount missing or incomplete pages',
      );
      _setError('Downloaded files are missing or incomplete. Please retry.'.tl);
      return false;
    }
    return true;
  }

  Future<void> _removeReplacedFiles(LocalComic previous) async {
    final current = LocalManager().find(id, comicType);
    if (current == null) return;
    for (final key in _images!.keys) {
      final oldPath = previous.chapterDirectory(key);
      if (oldPath == current.chapterDirectory(key)) continue;
      if (oldPath == previous.baseDir) {
        try {
          await for (final entry in Directory(oldPath).list()) {
            if (entry is File &&
                int.tryParse(entry.name.split('.').first) != null) {
              await entry.deleteIgnoreError();
            }
          }
        } catch (_) {}
      } else {
        await Directory(oldPath).deleteIgnoreError(recursive: true);
      }
    }
    if (previous.cover != current.cover &&
        previous.coverFile.name.startsWith('cover.')) {
      await previous.coverFile.deleteIgnoreError();
    }
  }

  @override
  void onNextSecond(Timer t) {
    // Per-second image throughput as an EMA, smoothing out the bursty nature of
    // image completions so the ETA doesn't swing wildly (#12).
    final delta = _downloadedCount - _lastDownloadedCount;
    _lastDownloadedCount = _downloadedCount;
    if (delta >= 0) {
      _imagesPerSecond = _imagesPerSecond == 0
          ? delta.toDouble()
          : _imagesPerSecond * 0.6 + delta * 0.4;
    }
    notifyListeners();
    super.onNextSecond(t);
  }

  void _setError(String message) {
    _isRunning = false;
    _isError = true;
    _cancelInFlight();
    // Surface a clear "out of storage" message instead of a raw errno (#18).
    var key = diskFullMessageKey(message);
    _message = key != null ? key.tl : message;
    notifyListeners();
    stopRecorder();
    LocalManager().onTaskError(this);
  }

  @override
  int get speed => currentSpeed;

  @override
  String get title => comic?.title ?? comicTitle ?? "Loading...";

  @override
  Map<String, dynamic> toJson() {
    return {
      "type": "ImagesDownloadTask",
      "source": source.key,
      "comicId": comicId,
      "comic": comic?.toJson(),
      "chapters": chapters,
      "path": path,
      "cover": _cover,
      "comicCover": comicCover,
      "comicTitle": comicTitle,
      "redownload": redownload,
      "images": _images,
      "downloadedCount": _downloadedCount,
      "totalCount": _totalCount,
      "totalChapters": _totalChapters,
      "index": _index,
      "chapter": _chapter,
      "missingPages": _missingPages,
      "wasRunning": _isRunning,
      "userPaused": userPaused,
    };
  }

  static ImagesDownloadTask? fromJson(Map<String, dynamic> json) {
    if (json["type"] != "ImagesDownloadTask") {
      return null;
    }

    Map<String, List<String>>? images;
    if (json["images"] != null) {
      images = {};
      for (var entry in json["images"].entries) {
        images[entry.key] = List<String>.from(entry.value);
      }
    }
    final missingPages = <String, List<int>>{
      for (final entry in (json["missingPages"] as Map? ?? {}).entries)
        entry.key as String: List<int>.from(entry.value),
    };
    for (final entry in images?.entries ?? <MapEntry<String, List<String>>>[]) {
      TranslationStore().recordChapterPageCount(
        json['source'] as String,
        json['comicId'] as String,
        entry.key.isEmpty ? '0' : entry.key,
        entry.value.length,
        updatedAt: 0,
      );
    }

    return ImagesDownloadTask(
        source: ComicSource.find(json["source"])!,
        comicId: json["comicId"],
        comic: json["comic"] == null
            ? null
            : ComicDetails.fromJson(json["comic"]),
        chapters: ListOrNull.from(json["chapters"]),
        comicCover: json["comicCover"],
        comicTitle: json["comicTitle"],
        redownload: json['redownload'] == true,
      )
      ..path = json["path"]
      ..wasRunning = json["wasRunning"] ?? false
      ..userPaused = json["userPaused"] ?? false
      .._cover = json["cover"]
      .._images = images
      .._downloadedCount = json["downloadedCount"] ?? 0
      .._totalCount = json["totalCount"] ?? 0
      .._totalChapters = json["totalChapters"] ?? 0
      .._index = json["index"] ?? 0
      .._chapter = json["chapter"] ?? 0
      .._missingPages = missingPages;
  }

  @override
  bool get isError => _isError;

  @override
  bool get isPaused => !_isRunning;

  @override
  LocalComic toLocalComic() {
    if (redownload && path != null) {
      final previous = LocalManager().find(id, comicType);
      if (previous == null) {
        throw StateError('Downloaded comic no longer exists');
      }
      final stage = Directory(path!).name;
      return LocalComic(
        id: previous.id,
        title: previous.title,
        subtitle: previous.subtitle,
        tags: previous.tags,
        directory: previous.directory,
        chapters: previous.chapters,
        comicType: previous.comicType,
        downloadedChapters: previous.downloadedChapters,
        createdAt: previous.createdAt,
        description: previous.description,
        cover: _cover == null
            ? previous.cover
            : FilePath.join(stage, File(_cover!.substring(7)).name),
        chapterDirectories: {
          ...previous.chapterDirectories,
          for (final key in _images?.keys ?? <String>[])
            key: comic!.chapters == null
                ? stage
                : FilePath.join(
                    stage,
                    LocalManager.getChapterDirectoryName(key),
                  ),
        },
      );
    }
    String coverName;
    final existing = path == null ? null : LocalManager().find(id, comicType);
    if (path == null) {
      // Not scheduled yet, so there is no directory and no cover file to name.
      // Carry the remote cover url instead; `findImageProvider` recognises such
      // a placeholder by its empty directory and loads it over the network. A
      // record written to the database always has a path, so it never holds a
      // url here.
      coverName = comic?.cover ?? comicCover ?? '';
    } else {
      coverName = _cover == null
          ? ''
          : File(_cover!.split("file://").last).name;
    }
    return LocalComic(
      id: id,
      title: title,
      subtitle: comic?.subTitle ?? '',
      tags: comic?.tags.entries.expand((e) {
            return e.value.map((v) => "${e.key}:$v");
          }).toList() ??
          [],
      directory: path == null
          ? ''
          : (existing?.baseDir == path
                ? existing!.directory
                : Directory(path!).name),
      chapters: comic?.chapters,
      cover: coverName,
      comicType: comicType,
      downloadedChapters: chapters ?? comic?.chapters?.ids.toList() ?? [],
      createdAt: DateTime.now(),
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is ImagesDownloadTask) {
      return other.comicId == comicId && other.source.key == source.key;
    }
    return false;
  }

  @override
  int get hashCode => Object.hash(comicId, source.key);
}

Future<Res<T>> _runWithRetry<T>(Future<T> Function() task,
    {int retry = 3}) async {
  for (var i = 0; i < retry; i++) {
    try {
      return Res(await task());
    } catch (e) {
      if (i == retry - 1) {
        return Res.error(e.toString());
      }
      await Future.delayed(Duration(seconds: i + 1));
    }
  }
  throw UnimplementedError();
}

class _ImageDownloadWrapper {
  final ImagesDownloadTask task;

  final String chapter;

  final int index;

  final String image;

  final Directory saveTo;

  _ImageDownloadWrapper(
    this.task,
    this.chapter,
    this.image,
    this.saveTo,
    this.index,
  ) {
    start();
  }

  bool isComplete = false;

  String? error;

  bool isCancelled = false;

  /// The last attempt failed writing to local storage (disk full, permission).
  /// That fails every page, so the task stops instead of skipping it.
  bool localWriteFailed = false;

  void cancel() {
    isCancelled = true;
  }

  var completers = <Completer<_ImageDownloadWrapper>>[];

  var retry = 3;

  /// Complete every pending waiter. Critically also called on the cancelled
  /// path: otherwise `await wait()` in the download loop and in cancel()'s
  /// cleanup would hang forever on a cancelled image (B1).
  void _notifyWaiters() {
    for (var c in completers) {
      if (!c.isCompleted) {
        c.complete(this);
      }
    }
    completers.clear();
  }

  void start() async {
    int lastBytes = 0;
    localWriteFailed = false;
    try {
      await for (var p in ImageDownloader.loadComicImageUnwrapped(
          image, task.source.key, task.comicId, chapter,
          forDownload: true)) {
        if (isCancelled) {
          _notifyWaiters();
          return;
        }
        task.onData(p.currentBytes - lastBytes);
        lastBytes = p.currentBytes;
        if (p.imageBytes != null) {
          var fileType = detectFileType(p.imageBytes!);
          // Reject garbage before saving it as a page, so it is retried instead
          // of surfacing as a corrupt image offline (#14).
          if (!isValidDownloadedImage(p.imageBytes!)) {
            throw "Invalid image data (${p.imageBytes!.length} bytes, "
                "${fileType.mime})";
          }
          var file = saveTo.joinFile("$index${fileType.ext}");
          try {
            final writing = file.writeAsBytes(p.imageBytes!, flush: true);
            task._pendingWrites.add(writing);
            try {
              await writing;
            } finally {
              task._pendingWrites.remove(writing);
            }
          } catch (_) {
            localWriteFailed = true;
            rethrow;
          }
          if (isCancelled) {
            _notifyWaiters();
            return;
          }
          isComplete = true;
          _notifyWaiters();
        }
      }
    } catch (e, s) {
      if (isCancelled) {
        _notifyWaiters();
        return;
      }
      Log.error("Download", e.toString(), s);
      retry--;
      if (retry > 0) {
        // Exponential-ish backoff (1s, 2s) instead of hammering immediately.
        await Future.delayed(Duration(seconds: 3 - retry));
        if (isCancelled) {
          _notifyWaiters();
          return;
        }
        start();
        return;
      }
      error = e.toString();
      _notifyWaiters();
    }
  }

  Future<_ImageDownloadWrapper> wait() {
    if (isComplete || isCancelled || error != null) {
      return Future.value(this);
    }
    var c = Completer<_ImageDownloadWrapper>();
    completers.add(c);
    return c.future;
  }
}

abstract mixin class _TransferSpeedMixin {
  int _bytesSinceLastSecond = 0;

  int _currentSpeed = 0;

  int get currentSpeed => _currentSpeed;

  Timer? timer;

  void onData(int length) {
    if (timer == null) return;
    if (length < 0) {
      return;
    }
    _bytesSinceLastSecond += length;
  }

  void onNextSecond(Timer t) {
    _currentSpeed = _bytesSinceLastSecond;
    _bytesSinceLastSecond = 0;
  }

  void runRecorder() {
    if (timer != null) {
      timer!.cancel();
    }
    _bytesSinceLastSecond = 0;
    timer = Timer.periodic(const Duration(seconds: 1), onNextSecond);
  }

  void stopRecorder() {
    timer?.cancel();
    timer = null;
    _currentSpeed = 0;
    _bytesSinceLastSecond = 0;
  }
}

class ArchiveDownloadTask extends DownloadTask {
  final String archiveUrl;

  final ComicDetails comic;

  late ComicSource source;

  /// Download comic by archive url
  ///
  /// Currently only support zip file and comics without chapters
  ArchiveDownloadTask(this.archiveUrl, this.comic) {
    source = ComicSource.find(comic.sourceKey)!;
  }

  FileDownloader? _downloader;

  /// Per-task temp path for the archive being downloaded. Keyed by source +
  /// comic so a different archive download can't reuse a leftover partial file
  /// (which would corrupt it). The matching `$path.download` status file lets
  /// [FileDownloader] resume after an interrupted run.
  String get _archiveTempPath => FilePath.join(
        App.dataPath,
        "archive_${source.key.hashCode}_${comic.id.hashCode}.zip",
      );

  String _message = "Fetching comic info...".tl;

  bool _isRunning = false;

  bool _isError = false;

  void _setError(String message) {
    _isRunning = false;
    _isError = true;
    // Surface a clear "out of storage" message instead of a raw errno (#18).
    var key = diskFullMessageKey(message);
    _message = key != null ? key.tl : message;
    notifyListeners();
    Log.error("Download", message);
    LocalManager().onTaskError(this);
  }

  @override
  void cancel() async {
    _isRunning = false;
    await _downloader?.stop();
    if (path != null) {
      Directory(path!).deleteIgnoreError(recursive: true);
    }
    path = null;
    // Drop the partial archive + its resume status so a cancelled task leaves
    // nothing behind. (Pause/app-kill keep them so the download can resume.)
    File(_archiveTempPath).deleteIgnoreError();
    File("$_archiveTempPath.download").deleteIgnoreError();
    LocalManager().removeTask(this);
  }

  @override
  ComicType get comicType => ComicType(source.key.hashCode);

  @override
  String? get cover => comic.cover;

  @override
  String get id => comic.id;

  @override
  bool get isError => _isError;

  @override
  bool get isPaused => !_isRunning;

  @override
  String get message => _message;

  int _currentBytes = 0;

  int _expectedBytes = 0;

  int _speed = 0;

  @override
  void pause() {
    _isRunning = false;
    _message = "Paused".tl;
    _downloader?.stop();
    notifyListeners();
    LocalManager().saveCurrentDownloadingTasks();
  }

  @override
  double get progress =>
      _expectedBytes == 0 ? 0 : _currentBytes / _expectedBytes;

  @override
  bool get needsNetworkKeepAlive =>
      super.needsNetworkKeepAlive && _downloader != null;

  @override
  Duration? get eta {
    if (isPaused || isError || _speed <= 0 || _expectedBytes <= 0) return null;
    final remaining = _expectedBytes - _currentBytes;
    if (remaining <= 0) return null;
    return Duration(seconds: (remaining / _speed).ceil());
  }

  @override
  void resume() async {
    if (_isRunning) {
      return;
    }
    _isError = false;
    _isRunning = true;
    notifyListeners();
    _message = "Downloading...".tl;
    LocalManager().saveCurrentDownloadingTasks();

    if (path == null) {
      var dir = await LocalManager().findValidDirectory(
        comic.id,
        comicType,
        comic.title,
      );
      if (!(await dir.exists())) {
        try {
          await dir.create();
        } catch (e) {
          _setError("Error: $e");
          return;
        }
      }
      path = dir.path;
    }

    var archiveFile = File(_archiveTempPath);

    Log.info("Download", "Downloading $archiveUrl");

    final downloader = FileDownloader(archiveUrl, archiveFile.path);
    _downloader = downloader;
    if (App.isOhos) DownloadKeepAlive.instance.refresh();

    bool isDownloaded = false;

    try {
      await for (var status in downloader.start()) {
        _currentBytes = status.downloadedBytes;
        _expectedBytes = status.totalBytes;
        _message =
            "${bytesToReadableString(_currentBytes)}/${bytesToReadableString(_expectedBytes)}";
        _speed = status.bytesPerSecond;
        isDownloaded = status.isFinished;
        notifyListeners();
      }
    } catch (e) {
      _setError("Error: $e");
      return;
    } finally {
      if (_downloader == downloader) {
        _downloader = null;
        if (App.isOhos) DownloadKeepAlive.instance.refresh();
      }
    }

    if (!_isRunning) {
      return;
    }

    if (!isDownloaded) {
      _setError("Error: Download failed");
      return;
    }

    try {
      await _extractArchive(archiveFile.path, path!);
    } catch (e) {
      _setError("Failed to extract archive: $e");
      return;
    }

    await archiveFile.deleteIgnoreError();

    try {
      await LocalManager().completeTask(this);
      _isRunning = false;
      notifyListeners();
    } catch (e, s) {
      Log.error('Download', 'Could not save extracted comic', s);
      _setError('Downloaded files are missing or incomplete. Please retry.'.tl);
    }
  }

  static Future<void> _extractArchive(String archive, String outDir) async {
    var out = Directory(outDir);
    if (out is AndroidDirectory) {
      // Saf directory can't be accessed by native code.
      var cacheDir = FilePath.join(App.cachePath, "archive_downloading");
      Directory(cacheDir).forceCreateSync();
      await Isolate.run(() {
        extractZip(archive, cacheDir);
      });
      await copyDirectoryIsolate(Directory(cacheDir), Directory(outDir));
      await Directory(cacheDir).deleteIgnoreError(recursive: true);
    } else {
      await Isolate.run(() {
        extractZip(archive, outDir);
      });
    }
  }

  @override
  int get speed => _speed;

  @override
  String get title => comic.title;

  @override
  Map<String, dynamic> toJson() {
    return {
      "type": "ArchiveDownloadTask",
      "archiveUrl": archiveUrl,
      "comic": comic.toJson(),
      "path": path,
      "wasRunning": _isRunning,
      "userPaused": userPaused,
    };
  }

  static ArchiveDownloadTask? fromJson(Map<String, dynamic> json) {
    if (json["type"] != "ArchiveDownloadTask") {
      return null;
    }
    return ArchiveDownloadTask(
      json["archiveUrl"],
      ComicDetails.fromJson(json["comic"]),
    )
      ..path = json["path"]
      ..wasRunning = json["wasRunning"] ?? false
      ..userPaused = json["userPaused"] ?? false;
  }

  String _findCover() {
    var files = Directory(path!).listSync();
    for (var f in files) {
      if (f.name.startsWith('cover')) {
        return f.name;
      }
    }
    // An empty archive (or one that extracted nothing) would crash on
    // `files.first`; return no cover instead (B14).
    if (files.isEmpty) {
      return '';
    }
    files.sort((a, b) {
      return a.name.compareTo(b.name);
    });
    return files.first.name;
  }

  @override
  LocalComic toLocalComic() {
    return LocalComic(
      id: comic.id,
      title: title,
      subtitle: comic.subTitle ?? '',
      tags: comic.tags.entries.expand((e) {
        return e.value.map((v) => "${e.key}:$v");
      }).toList(),
      directory: Directory(path!).name,
      chapters: null,
      cover: _findCover(),
      comicType: ComicType(source.key.hashCode),
      downloadedChapters: [],
      createdAt: DateTime.now(),
    );
  }
}
