import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'sqlite_connection.dart';

enum PortableMode { system, copy, enabled, disabled }

enum PortableFailure {
  busy,
  unsafeDirectory,
  invalidCopy,
  invalidSettings,
  cancelled,
}

typedef StoragePaths = ({String data, String cache});
typedef CopyProgress = ({int done, int total, bool verifying});

/// The profile directory is published in one rename, with its marker inside.
/// App stores never open the staging directory, even after an unclean exit.
class PortableStorage {
  PortableStorage(Directory executableDirectory)
    : root = Directory(p.join(executableDirectory.path, 'UserData'));

  final Directory root;
  late final Directory _profile = Directory(p.join(root.path, 'Profile'));
  late final File _pending = File(p.join(root.path, 'copy.pending'));
  late final File _on = File(p.join(_profile.path, 'portable.txt'));
  late final File _off = File(p.join(_profile.path, 'portable.off'));
  static const _lockName = '.venera.lock';
  RandomAccessFile? _lock;
  bool active = false;

  StoragePaths get paths => (
    data: p.join(_profile.path, 'Data'),
    cache: p.join(_profile.path, 'Cache'),
  );

  static bool _exists(FileSystemEntity entry) {
    final type = FileSystemEntity.typeSync(entry.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      // A failed stat can also mean access denied or a disconnected drive.
      // An unreadable parent must never look like an absent portable profile.
      if (entry.parent
          .listSync(followLinks: false)
          .any((child) => p.equals(child.path, entry.path))) {
        throw PortableFailure.unsafeDirectory;
      }
      return false;
    }
    if (type !=
        (entry is Directory
            ? FileSystemEntityType.directory
            : FileSystemEntityType.file)) {
      throw PortableFailure.unsafeDirectory;
    }
    return true;
  }

  PortableMode get mode {
    if (!_exists(root)) return PortableMode.system;
    if (_exists(_profile)) {
      final on = _exists(_on);
      if (on == _exists(_off) || !_exists(Directory(paths.data))) {
        throw PortableFailure.unsafeDirectory;
      }
      return on ? PortableMode.enabled : PortableMode.disabled;
    }
    return _exists(_pending) ? PortableMode.copy : PortableMode.system;
  }

  static RandomAccessFile _acquire(Directory folder) {
    final file = File(p.join(folder.path, _lockName));
    _exists(file);
    final handle = file.openSync(mode: FileMode.append);
    try {
      handle.lockSync();
      return handle;
    } on FileSystemException {
      handle.closeSync();
      throw PortableFailure.busy;
    }
  }

  void close() {
    _lock?.closeSync();
    _lock = null;
    active = false;
  }

  void useSystem(StoragePaths system, {bool recovering = false}) {
    _lock = _acquire(Directory(system.data));
    if (recovering) {
      try {
        _checkConfiguration(system.data);
      } catch (_) {
        close();
        rethrow;
      }
    }
  }

  void usePortable() {
    if (mode != PortableMode.enabled) throw PortableFailure.unsafeDirectory;
    _lock = _acquire(root);
    try {
      if (mode != PortableMode.enabled) throw PortableFailure.unsafeDirectory;
      _checkConfiguration(paths.data, requireSettings: _on.lengthSync() > 0);
      final cache = Directory(paths.cache);
      if (!_exists(cache)) cache.createSync();
      for (final folder in [Directory(paths.data), cache]) {
        folder.createTempSync('.write-').deleteSync();
      }
      active = true;
    } catch (_) {
      close();
      rethrow;
    }
  }

  // Only the next launch reads the new marker. Never repoint live databases.
  void select(PortableMode next) {
    final previous = mode;
    if (previous == next) return;
    if (previous == PortableMode.system) {
      if (!_exists(root)) root.createSync();
      for (final entry in root.listSync(followLinks: false)) {
        if (p.basename(entry.path) != _lockName &&
            !p.basename(entry.path).startsWith('.copy-')) {
          throw PortableFailure.unsafeDirectory;
        }
      }
    }
    final guard = active ? null : _acquire(root);
    try {
      if (mode != previous) throw PortableFailure.busy;
      switch ((previous, next)) {
        case (PortableMode.system, PortableMode.copy):
          _pending.createSync(exclusive: true);
        case (PortableMode.system, PortableMode.enabled):
          final stage = _stage();
          try {
            _publish(stage, fresh: true);
          } catch (_) {
            _discard(stage);
            rethrow;
          }
        case (PortableMode.enabled, PortableMode.disabled):
          _on.renameSync(_off.path);
        case (PortableMode.disabled, PortableMode.enabled):
          _off.renameSync(_on.path);
        default:
          throw PortableFailure.unsafeDirectory;
      }
    } finally {
      guard?.closeSync();
    }
  }

  Directory _stage() => root.createTempSync('.copy-');

  Future<void> cancelCopy() async {
    if (mode != PortableMode.copy) throw PortableFailure.unsafeDirectory;
    final guard = _acquire(root);
    try {
      if (mode != PortableMode.copy) throw PortableFailure.busy;
      await _discardInterrupted();
      _pending.deleteSync();
    } finally {
      guard.closeSync();
    }
  }

  // Never sweep the parent or select folders by prefix alone. Only the
  // scratch directory recorded by this request can be reclaimed on retry.
  Future<void> _discardInterrupted() async {
    if (_pending.lengthSync() > 80) throw PortableFailure.unsafeDirectory;
    final name = utf8.decode(_pending.readAsBytesSync(), allowMalformed: true);
    if (!RegExp(r'^\.copy-[a-zA-Z0-9]+$').hasMatch(name)) return;
    final stage = Directory(p.join(root.path, name));
    if (!_exists(stage)) return;
    final owner = File(p.join(stage.path, '.venera-staging'));
    if (!_exists(owner) ||
        owner.lengthSync() != name.length ||
        utf8.decode(owner.readAsBytesSync(), allowMalformed: true) != name) {
      return;
    }
    for (final entry in stage.listSync(followLinks: false)) {
      if (entry.path == owner.path) continue;
      if (entry is! Directory ||
          !const {'Data', 'Cache'}.contains(p.basename(entry.path))) {
        return;
      }
    }
    await stage.delete(recursive: true);
  }

  void _publish(Directory stage, {bool fresh = false}) {
    for (final name in ['Data', 'Cache']) {
      final folder = Directory(p.join(stage.path, name));
      if (fresh) folder.createSync();
      if (!_exists(folder)) throw PortableFailure.invalidCopy;
    }
    final marker = File(p.join(stage.path, 'portable.txt'))
      ..createSync(exclusive: true);
    // A copied profile must never open as an empty first launch after a move.
    if (!fresh) marker.writeAsStringSync('copied', flush: true);
    if (_exists(_profile)) throw PortableFailure.unsafeDirectory;
    stage.renameSync(_profile.path);
  }

  void _discard(Directory stage) {
    try {
      stage.deleteSync(recursive: true);
    } on FileSystemException {
      // An interrupted copy is never reused as a profile.
    }
  }

  Future<void> copyFrom(
    StoragePaths source,
    void Function(CopyProgress) onProgress, {
    Future<void> Function(Map<String, dynamic> settings)? unlock,
  }) async {
    if (mode != PortableMode.copy) throw PortableFailure.unsafeDirectory;
    final guard = _acquire(root);
    RandomAccessFile? system;
    Directory? stage;
    final port = ReceivePort();
    try {
      if (mode != PortableMode.copy) throw PortableFailure.busy;
      final target = root.resolveSymbolicLinksSync();
      final data = Directory(source.data).resolveSymbolicLinksSync();
      final cache = Directory(source.cache).resolveSymbolicLinksSync();
      for (final path in [data, cache]) {
        if (p.equals(path, target) ||
            p.isWithin(path, target) ||
            p.isWithin(target, path)) {
          throw PortableFailure.unsafeDirectory;
        }
      }
      system = _acquire(Directory(data));
      final settings = _checkConfiguration(data, requireSettings: true);
      if (settings['authorizationRequired'] == true) {
        if (unlock == null) throw PortableFailure.invalidCopy;
        await unlock(settings);
      }
      await _discardInterrupted();
      final temp = stage = _stage();
      final name = p.basename(temp.path);
      final owner = File(p.join(temp.path, '.venera-staging'))
        ..writeAsStringSync(name, flush: true);
      // Replace the request itself, never truncate a pre-existing file in place.
      File(p.join(temp.path, 'request'))
        ..writeAsStringSync(name, flush: true)
        ..renameSync(_pending.path);
      final send = port.sendPort;
      port.listen((event) => onProgress(event as CopyProgress));
      await _runCopy(data, cache, temp.path, send);
      if (mode != PortableMode.copy) throw PortableFailure.unsafeDirectory;
      owner.deleteSync();
      _publish(temp);
      stage = null;
      try {
        _pending.deleteSync();
      } on FileSystemException {
        // A published profile always takes precedence over a stale request.
      }
    } finally {
      port.close();
      try {
        if (stage != null && _exists(stage)) {
          await stage.delete(recursive: true);
        }
      } finally {
        system?.closeSync();
        guard.closeSync();
      }
    }
  }
}

Map<String, dynamic> _checkConfiguration(
  String folder, {
  bool requireSettings = false,
}) {
  try {
    final implicit = File(p.join(folder, 'implicitData.json'));
    if (PortableStorage._exists(implicit) &&
        jsonDecode(implicit.readAsStringSync()) is! Map) {
      throw PortableFailure.invalidSettings;
    }
    final file = File(p.join(folder, 'appdata.json'));
    if (!PortableStorage._exists(file)) {
      if (requireSettings) throw PortableFailure.invalidSettings;
      return {};
    }
    final config = jsonDecode(file.readAsStringSync());
    if (config is! Map ||
        config['settings'] is! Map<String, dynamic> ||
        config['searchHistory'] is! List ||
        (config['searchHistory'] as List).any((item) => item is! String)) {
      throw PortableFailure.invalidSettings;
    }
    return config['settings'];
  } on FormatException {
    throw PortableFailure.invalidSettings;
  }
}

// Keep callbacks and widget state out of the worker's closure.
Future<void> _runCopy(
  String data,
  String cache,
  String target,
  SendPort send,
) => Isolate.run(() => _copyProfile(data, cache, target, send));

// Runs before startup in a worker isolate. Recheck contents and membership
// before opening any copied database, including its committed WAL pages.
void _copyProfile(String data, String cache, String target, SendPort send) {
  final roots = {'Data': data, 'Cache': cache};
  final files = <String, ({int size, DateTime modified})>{};
  final directories = <String>{};
  var total = 0;
  void scan({required bool verify, bool destination = false}) {
    var seen = 0;
    var folders = 0;
    for (final root in roots.entries) {
      final dir = Directory(
        destination ? p.join(target, root.key) : root.value,
      );
      if (!PortableStorage._exists(dir)) throw PortableFailure.invalidCopy;
      for (final entry in dir.listSync(recursive: true, followLinks: false)) {
        final name = p.relative(entry.path, from: dir.path);
        if (!destination &&
            root.key == 'Data' &&
            (name == PortableStorage._lockName ||
                name == 'session.json' ||
                name == 'session.json.tmp' ||
                p.split(name).first == 'diagnostics')) {
          continue;
        }
        final key = p.join(root.key, name);
        if (entry is Directory) {
          if (!verify) {
            directories.add(key);
            Directory(p.join(target, key)).createSync(recursive: true);
          } else if (!directories.contains(key)) {
            throw PortableFailure.invalidCopy;
          }
          folders++;
          continue;
        }
        if (entry is! File) throw PortableFailure.unsafeDirectory;
        final stat = entry.statSync();
        if (stat.type != FileSystemEntityType.file) {
          throw PortableFailure.invalidCopy;
        }
        final info = (size: stat.size, modified: stat.modified);
        if (destination) {
          if (files[key]?.size != stat.size) throw PortableFailure.invalidCopy;
        } else if (verify) {
          if (files[key] != info) throw PortableFailure.invalidCopy;
        } else {
          files[key] = info;
          total += stat.size;
        }
        seen++;
      }
    }
    if (seen != files.length || folders != directories.length) {
      throw PortableFailure.invalidCopy;
    }
  }

  for (final name in roots.keys) {
    Directory(p.join(target, name)).createSync();
  }
  scan(verify: false);
  final buffer = Uint8List(1024 * 1024);
  final comparison = Uint8List(buffer.length);
  final timer = Stopwatch()..start();
  for (final verifying in [false, true]) {
    var done = 0;
    void progress() {
      send.send((done: done, total: total, verifying: verifying));
      timer.reset();
    }

    progress();
    for (final entry in files.entries) {
      final key = entry.key;
      final parts = p.split(key);
      final source = File(
        p.join(roots[parts.first]!, p.joinAll(parts.skip(1))),
      );
      final dest = File(p.join(target, key));
      if (!verifying) dest.createSync(exclusive: true);
      final input = source.openSync();
      try {
        final output = dest.openSync(
          mode: verifying ? FileMode.read : FileMode.write,
        );
        try {
          var size = 0;
          while (true) {
            final count = input.readIntoSync(buffer);
            if (count == 0) break;
            if (verifying) {
              if (output.readIntoSync(comparison, 0, count) != count) {
                throw PortableFailure.invalidCopy;
              }
              for (var i = 0; i < count; i++) {
                if (buffer[i] != comparison[i]) {
                  throw PortableFailure.invalidCopy;
                }
              }
            } else {
              output.writeFromSync(buffer, 0, count);
            }
            size += count;
            done += count;
            if (timer.elapsedMilliseconds >= 100) progress();
          }
          if (!verifying) output.flushSync();
          if (size != entry.value.size || output.lengthSync() != size) {
            throw PortableFailure.invalidCopy;
          }
        } finally {
          output.closeSync();
        }
      } finally {
        input.closeSync();
      }
      if (!verifying) dest.setLastModifiedSync(entry.value.modified);
    }
    progress();
  }
  scan(verify: true);
  scan(verify: true, destination: true);
  final copied = p.join(target, 'Data');
  _checkConfiguration(copied, requireSettings: true);
  // A user who switched back to the default can still have an absolute
  // override. Let the copied library follow this profile on future moves.
  final override = File(p.join(copied, 'local_path'));
  if (override.existsSync()) {
    final path = override.readAsStringSync();
    final original = p.join(data, 'local');
    if (p.equals(path, original) ||
        (Directory(path).existsSync() &&
            Directory(original).existsSync() &&
            FileSystemEntity.identicalSync(path, original))) {
      override.deleteSync();
    }
  }
  for (final path in [
    'history.db',
    'local_favorite.db',
    'local.db',
    'read_later.db',
    'image_translation.db',
    'cookie.db',
    'cache.db',
    p.join('data', 'venera.db'),
  ]) {
    final file = File(p.join(copied, path));
    if (file.existsSync()) validateDatabaseSnapshot(file.path);
  }
}
