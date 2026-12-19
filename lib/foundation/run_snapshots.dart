import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:venera/utils/memory_info.dart';

typedef ReaderSnapshot = ({Enum mode, int page, int? width, int? height});
typedef TaskSnapshot = ({int downloads, int translating, int queued});

/// Only counts, sizes and a reader mode. No source, title, path or error text.
class RunSample {
  RunSample(this.at, this.values);

  final int at;
  final Map<String, Object> values;

  Map<String, Object> toJson() => {'at': at, ...values};

  static const _counts = {
    'rssMiB',
    'freeMiB',
    'cacheMiB',
    'limitMiB',
    'cached',
    'live',
    'pending',
    'page',
    'width',
    'height',
    'downloads',
    'translating',
    'queued',
    'sync',
    'detailed',
  };

  static List<RunSample> decode(Object? rows) {
    if (rows is! List) return [];
    final samples = <RunSample>[];
    for (final row in rows.skip(
      (rows.length - RunSnapshots.limit).clamp(0, rows.length),
    )) {
      if (row is! Map || row['at'] is! int) continue;
      final values = <String, Object>{
        for (final key in _counts)
          if (row[key] is int) key: row[key] as int,
      };
      final mode = row['mode'];
      if (mode is String &&
          RegExp(
            r'^(gallery|continuous)(LeftToRight|RightToLeft|TopToBottom)$',
          ).hasMatch(mode)) {
        values['mode'] = mode;
      }
      if (values.isNotEmpty) samples.add(RunSample(row['at'] as int, values));
    }
    return samples;
  }
}

/// A separate file keeps asynchronous sampling off the lifecycle write path.
class RunSnapshots {
  RunSnapshots(
    this.directory,
    this.id,
    this.syncing, {
    this.freeMemory = MemoryInfo.getFreePhysicalMemorySize,
    this.now = DateTime.now,
  });

  final Directory directory;
  final int id;
  final bool Function() syncing;
  final Future<int?> Function() freeMemory;
  final DateTime Function() now;
  final samples = <RunSample>[];
  final readers = <ReaderSnapshot? Function()>[];
  TaskSnapshot Function()? tasks;

  static const window = Duration(seconds: 60);
  static const limit = 64;
  static const detailedDuration = Duration(minutes: 10);
  final detailed = ValueNotifier(false);
  Timer? _timer;
  Timer? _expiry;
  bool _foreground = false;
  bool _disposed = false;
  bool _writing = false;
  bool _requested = false;
  bool _saved = false;

  void setForeground(bool value) {
    if (_foreground == value || _disposed) return;
    _foreground = value;
    _schedule();
  }

  void setDetailed(bool value) {
    if (detailed.value == value || _disposed) return;
    _expiry?.cancel();
    if (value) _expiry = Timer(detailedDuration, () => setDetailed(false));
    detailed.value = value;
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_foreground) return;
    unawaited(capture());
    _timer = Timer.periodic(
      Duration(seconds: detailed.value ? 1 : 5),
      (_) => unawaited(capture()),
    );
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _expiry?.cancel();
    detailed.dispose();
    readers.clear();
  }

  Future<Map<String, Object>> _measure() async {
    final values = <String, Object>{if (detailed.value) 'detailed': 1};
    try {
      values['rssMiB'] = ProcessInfo.currentRss >> 20;
    } catch (_) {
      // Some platforms do not expose process memory.
    }
    try {
      final cache = PaintingBinding.instance.imageCache;
      values.addAll({
        'cacheMiB': cache.currentSizeBytes >> 20,
        'limitMiB': cache.maximumSizeBytes >> 20,
        'cached': cache.currentSize,
        'live': cache.liveImageCount,
        'pending': cache.pendingImageCount,
      });
    } catch (_) {
      // The binding may still be starting.
    }
    try {
      final work = tasks?.call();
      if (work != null) {
        values.addAll({
          'downloads': work.downloads,
          'translating': work.translating,
          'queued': work.queued,
          'sync': syncing() ? 1 : 0,
        });
      }
      for (final read in readers.reversed) {
        final reader = read();
        if (reader == null) continue;
        values.addAll({
          'mode': reader.mode.name,
          'page': reader.page,
          if (reader.width != null) 'width': reader.width!,
          if (reader.height != null) 'height': reader.height!,
        });
        break;
      }
    } catch (_) {
      // A view can be between chapters or leaving the screen.
    }
    try {
      final free = await freeMemory().timeout(
        const Duration(milliseconds: 750),
      );
      if (free != null && free > 0) values['freeMiB'] = free >> 20;
    } catch (_) {
      // An unavailable memory service must not suppress the other readings.
    }
    return values;
  }

  /// Coalesce overlapping requests. A process killed during an update leaves
  /// the last complete file intact.
  Future<void> capture() async {
    if (_disposed) return;
    if (_writing) {
      _requested = true;
      return;
    }
    _writing = true;
    try {
      final at = now().millisecondsSinceEpoch;
      final values = await _measure();
      if (_disposed || values.isEmpty) return;
      final before = samples.length;
      samples.removeWhere(
        (s) => s.at < at - window.inMilliseconds || s.at > at,
      );
      if (_saved &&
          samples.isNotEmpty &&
          samples.length == before &&
          mapEquals(samples.last.values, values)) {
        return;
      }
      _saved = false;
      if (samples.length >= limit) samples.removeAt(0);
      samples.add(RunSample(at, values));
      final data = jsonEncode({'id': id, 'samples': samples});
      final file = _file(directory);
      if (!await directory.exists()) await directory.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(data);
      if (!_disposed) {
        await tmp.rename(file.path);
        _saved = true;
      }
    } catch (_) {
      // No retries on a hot path or logging from an error handler.
    } finally {
      _writing = false;
      if (_requested && !_disposed) {
        _requested = false;
        unawaited(capture());
      }
    }
  }

  static File _file(Directory dir) => File('${dir.path}/current.samples');

  /// Only consume readings from the exact run being archived.
  static List<RunSample> take(Directory dir, int? id) {
    final file = _file(dir);
    try {
      if (id != null && file.existsSync() && file.lengthSync() <= 64 * 1024) {
        final json = jsonDecode(file.readAsStringSync());
        if (json is Map && json['id'] == id) {
          return RunSample.decode(json['samples']);
        }
      }
    } catch (_) {
      // Missing or incomplete samples do not invalidate the session.
    } finally {
      for (final old in [file, File('${file.path}.tmp')]) {
        try {
          if (old.existsSync()) old.deleteSync();
        } catch (_) {}
      }
    }
    return [];
  }
}
