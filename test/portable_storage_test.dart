import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/portable_storage.dart';
import 'package:venera/foundation/sqlite_connection.dart';

void main() {
  late Directory root, app;
  late StoragePaths system;
  late PortableStorage storage;
  const config = '{"settings":{"progress":10},"searchHistory":["漫画"]}';
  File save(String folder, String name, String value) {
    final file = File(p.join(folder, name));
    file.parent.createSync(recursive: true);
    return file..writeAsStringSync(value, flush: true);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('venera-portable-');
    app = Directory(p.join(root.path, 'Venera X 漫画'))..createSync();
    storage = PortableStorage(app);
    system = (
      data: (Directory(p.join(root.path, 'roaming'))..createSync()).path,
      cache: (Directory(p.join(root.path, 'cache'))..createSync()).path,
    );
    save(system.data, 'appdata.json', config);
  });
  tearDown(() {
    storage.close();
    root.deleteSync(recursive: true);
  });

  test(
    'Flutter resources are not a marker, fresh profiles are independent',
    () {
      Directory(p.join(app.path, 'data')).createSync();
      expect(storage.mode, PortableMode.system);
      storage.useSystem(system);
      storage.select(PortableMode.enabled);
      expect(storage.active, isFalse);
      expect(Directory(storage.paths.data).listSync(), isEmpty);
      storage.close();
      storage.usePortable();
      final book = save(storage.paths.data, 'book', 'chapter 20');
      storage.select(PortableMode.disabled);
      expect(storage.active, isTrue);
      storage.close();
      storage.useSystem(system);
      expect(storage.mode, PortableMode.disabled);
      expect(
        File(p.join(system.data, 'appdata.json')).readAsStringSync(),
        config,
      );
      storage.select(PortableMode.enabled);
      expect(book.readAsStringSync(), 'chapter 20');
      storage.close();
      final moved = app.renameSync(p.join(root.path, 'other drive'));
      final reopened = PortableStorage(moved)..usePortable();
      try {
        expect(
          File(p.join(reopened.paths.data, 'book')).readAsStringSync(),
          'chapter 20',
        );
      } finally {
        reopened.close();
      }
    },
  );

  test(
    'copy includes models, nested files, cache and independent history',
    () async {
      final items = {
        'appdata.json': config,
        'comic_source/site.js': 'site',
        'translation_models/ocr/model.bin': 'model',
        'local/漫画/1/01.png': 'page',
        'implicitData.json': '{"webdavSyncMode":"manual"}',
        'local_path': p.join(root.path, 'custom downloads'),
      };
      for (final entry in items.entries) {
        save(system.data, entry.key, entry.value);
      }
      save(system.cache, 'cache/01/image', 'image');
      save(system.data, 'session.json', 'original session');
      save(system.data, 'diagnostics/current.samples', 'local only');
      final saved = save(system.data, 'large', '')
        ..writeAsBytesSync(Uint8List(2300000));
      final progress = <CopyProgress>[];
      storage.select(PortableMode.copy);
      final port = ReceivePort();
      addTearDown(port.close);
      await storage.copyFrom(system, (event) {
        port.sendPort.send(event);
        progress.add(event);
      });
      expect(progress.any((event) => !event.verifying), isTrue);
      expect(progress.last.verifying, isTrue);
      expect(progress.last.done, progress.last.total);
      expect(progress.last.total, greaterThan(saved.lengthSync()));
      expect(
        File(p.join(storage.paths.data, 'session.json')).existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(storage.paths.data, 'diagnostics')).existsSync(),
        isFalse,
      );
      expect(
        File(p.join(system.data, 'diagnostics/current.samples')).readAsStringSync(),
        'local only',
      );
      expect(storage.mode, PortableMode.enabled);
      for (final entry in items.entries) {
        for (final folder in [system.data, storage.paths.data]) {
          expect(
            File(p.join(folder, entry.key)).readAsStringSync(),
            entry.value,
          );
        }
      }
      expect(
        File(p.join(storage.paths.cache, 'cache/01/image')).readAsStringSync(),
        'image',
      );
      save(storage.paths.data, 'appdata.json', 'chapter 20');
      await expectLater(
        storage.copyFrom(system, (_) {}),
        throwsA(PortableFailure.unsafeDirectory),
      );
      expect(
        File(p.join(system.data, 'appdata.json')).readAsStringSync(),
        config,
      );
      expect(
        File(p.join(storage.paths.data, 'appdata.json')).readAsStringSync(),
        'chapter 20',
      );
    },
  );

  test(
    'committed WAL pages survive without writing to the original database',
    () async {
      final history = p.join(system.data, 'history.db');
      final db = openSqliteDatabase(history);
      try {
        db.execute('CREATE TABLE progress (chapter INTEGER)');
        db.execute('INSERT INTO progress VALUES (42)');
        final wal = File('$history-wal');
        final original = wal.readAsBytesSync();
        expect(original, isNotEmpty);
        storage.select(PortableMode.copy);
        await storage.copyFrom(system, (_) {});
        final copied = openRawDatabase(
          p.join(storage.paths.data, 'history.db'),
        );
        try {
          expect(copied.select('SELECT chapter FROM progress').single[0], 42);
          copied.execute('UPDATE progress SET chapter = 50');
        } finally {
          copied.dispose();
        }
        expect(db.select('SELECT chapter FROM progress').single[0], 42);
        expect(wal.readAsBytesSync(), original);
      } finally {
        db.dispose();
      }
    },
  );

  test(
    'a copied profile with missing settings cannot silently start fresh',
    () async {
      storage.select(PortableMode.copy);
      await storage.copyFrom(system, (_) {});
      File(p.join(storage.paths.data, 'appdata.json')).deleteSync();
      expect(storage.usePortable, throwsA(PortableFailure.invalidSettings));
      expect(
        File(p.join(system.data, 'appdata.json')).readAsStringSync(),
        config,
      );
    },
  );

  test(
    'incomplete copy cannot activate, retry uses a clean directory',
    () async {
      storage.select(PortableMode.copy);
      final broken = save(system.data, 'history.db', 'damaged');
      final old = save(
        storage.root.path,
        '.copy-interrupted/Data/partial',
        'unfinished',
      );
      await expectLater(storage.copyFrom(system, (_) {}), throwsA(anything));
      expect(storage.mode, PortableMode.copy);
      expect(Directory(storage.paths.data).existsSync(), isFalse);
      expect(broken.readAsStringSync(), 'damaged');
      expect(old.readAsStringSync(), 'unfinished');
      broken.deleteSync();
      await PortableStorage(app).copyFrom(system, (_) {});
      expect(File(p.join(storage.paths.data, 'partial')).existsSync(), isFalse);
      expect(storage.mode, PortableMode.enabled);
    },
  );

  test(
    'only the interrupted scratch folder recorded for this copy is reclaimed',
    () async {
      storage.select(PortableMode.copy);
      final owned = save(
        storage.root.path,
        '.copy-123abc/Data/file',
        'partial',
      );
      save(storage.root.path, '.copy-123abc/.venera-staging', '.copy-123abc');
      final unrelated = save(
        storage.root.path,
        '.copy-other/Data/file',
        'keep',
      );
      save(storage.root.path, 'copy.pending', '.copy-123abc');
      await storage.copyFrom(system, (_) {});
      expect(owned.existsSync(), isFalse);
      expect(unrelated.readAsStringSync(), 'keep');
    },
  );

  test(
    'missing or unreadable settings never become a new empty profile',
    () async {
      storage.select(PortableMode.copy);
      final damaged = save(system.data, 'appdata.json', '{');
      await expectLater(
        storage.copyFrom(system, (_) {}),
        throwsA(PortableFailure.invalidSettings),
      );
      expect(damaged.readAsStringSync(), '{');
      damaged.deleteSync();
      await expectLater(
        storage.copyFrom(system, (_) {}),
        throwsA(PortableFailure.invalidSettings),
      );
      await storage.cancelCopy();
      expect(storage.mode, PortableMode.system);
    },
  );

  test(
    'cancellation leaves unrelated, unmarked folders and files alone',
    () async {
      storage.select(PortableMode.copy);
      final other = save(storage.root.path, '.copy-old/Data/file', 'keep me');
      save(storage.root.path, 'copy.pending', '.copy-old');
      await storage.cancelCopy();
      expect(other.readAsStringSync(), 'keep me');
      storage.select(PortableMode.copy);
      save(storage.root.path, 'copy.pending', '../roaming');
      await storage.cancelCopy();
      expect(
        File(p.join(system.data, 'appdata.json')).readAsStringSync(),
        config,
      );
    },
  );

  test(
    'interrupted request pointing to a junction cannot remove its target',
    () async {
      storage.select(PortableMode.copy);
      final private = save(root.path, 'external/Data/book', 'keep');
      save(root.path, 'external/.venera-staging', '.copy-123abc');
      Link(
        p.join(storage.root.path, '.copy-123abc'),
      ).createSync(private.parent.parent.path);
      save(storage.root.path, 'copy.pending', '.copy-123abc');
      await expectLater(
        storage.cancelCopy(),
        throwsA(PortableFailure.unsafeDirectory),
      );
      expect(private.readAsStringSync(), 'keep');
    },
  );

  test(
    'a saved default library follows the copy without changing the original',
    () async {
      final book = save(system.data, 'local/book/page', 'page');
      final path = save(system.data, 'local_path', book.parent.parent.path);
      storage.select(PortableMode.copy);
      await storage.copyFrom(system, (_) {});
      expect(
        File(p.join(storage.paths.data, 'local_path')).existsSync(),
        isFalse,
      );
      expect(path.readAsStringSync(), book.parent.parent.path);
      final copy = File(p.join(storage.paths.data, 'local', 'book', 'page'));
      expect(copy.readAsStringSync(), 'page');
      copy.parent.deleteSync(recursive: true);
      expect(book.readAsStringSync(), 'page');
    },
  );

  for (final item in {
    'appdata.json': '{"settings":{},"searchHistory":[1]}',
    'implicitData.json': '[]',
  }.entries) {
    test(
      'invalid ${item.key} is preserved on copy, fallback and portable startup',
      () async {
        storage.select(PortableMode.copy);
        final file = save(system.data, item.key, item.value);
        await expectLater(
          storage.copyFrom(system, (_) {}),
          throwsA(PortableFailure.invalidSettings),
        );
        expect(
          () => storage.useSystem(system, recovering: true),
          throwsA(PortableFailure.invalidSettings),
        );
        expect(file.readAsStringSync(), item.value);
        await storage.cancelCopy();
        storage.select(PortableMode.enabled);
        final existing = save(storage.paths.data, item.key, item.value);
        expect(storage.usePortable, throwsA(PortableFailure.invalidSettings));
        expect(storage.active, isFalse);
        expect(existing.readAsStringSync(), item.value);
      },
    );
  }

  test('protected data stays put until the source has been unlocked', () async {
    storage.select(PortableMode.copy);
    save(
      system.data,
      'appdata.json',
      '{"settings":{"authorizationRequired":true},"searchHistory":[]}',
    );
    await expectLater(
      storage.copyFrom(system, (_) {}),
      throwsA(PortableFailure.invalidCopy),
    );
    var requested = false;
    await storage.copyFrom(
      system,
      (_) {},
      unlock: (settings) async {
        requested = settings['authorizationRequired'];
        expect(Directory(storage.paths.data).existsSync(), isFalse);
        expect(storage.root.listSync().whereType<Directory>(), isEmpty);
      },
    );
    expect(requested, isTrue);
    expect(storage.mode, PortableMode.enabled);
  });

  test(
    'refuses a link to unrelated documents without modifying them',
    () async {
      storage.select(PortableMode.copy);
      final private = save(root.path, 'external/private', 'safe');
      Link(p.join(system.data, 'junction')).createSync(private.parent.path);
      await expectLater(
        storage.copyFrom(system, (_) {}),
        throwsA(PortableFailure.unsafeDirectory),
      );
      expect(private.readAsStringSync(), 'safe');
      expect(storage.mode, PortableMode.copy);
    },
  );

  test(
    'rejects overlapping data roots and unknown existing profiles',
    () async {
      storage.select(PortableMode.copy);
      await expectLater(
        storage.copyFrom((data: app.path, cache: system.cache), (_) {}),
        throwsA(PortableFailure.unsafeDirectory),
      );
      final original = save(
        storage.root.path,
        'Profile/Data/important',
        'preserve',
      );
      expect(() => storage.mode, throwsA(PortableFailure.unsafeDirectory));
      expect(
        () => storage.select(PortableMode.enabled),
        throwsA(PortableFailure.unsafeDirectory),
      );
      expect(original.readAsStringSync(), 'preserve');
    },
  );

  test(
    'Windows locks block second writers and copies until exit',
    () async {
      storage.useSystem(system);
      storage.select(PortableMode.copy);
      final other = PortableStorage(app);
      expect(() => other.useSystem(system), throwsA(PortableFailure.busy));
      await expectLater(
        other.copyFrom(system, (_) {}),
        throwsA(PortableFailure.busy),
      );
      storage.close();
      await other.copyFrom(system, (_) {});
      other.usePortable();
      try {
        expect(() => storage.usePortable(), throwsA(PortableFailure.busy));
        storage.useSystem(system);
      } finally {
        other.close();
      }
    },
    skip: !Platform.isWindows,
  );

  test('copied tasks use this profile even if old downloads still exist', () {
    final library = p.join(app.path, 'local');
    for (final name in ['book', p.join('book', '.redownload-123')]) {
      final old = p.join(system.data, 'local', name);
      final original = save(old, 'page', 'original');
      final copy = save(library, p.join(name, 'page'), 'copy');
      final task = <String, dynamic>{
        'path': old,
        'cover': 'file://$old/cover.jpg',
        'redownload': name != 'book',
      };
      restorePortableDownloadPath(task, library);
      expect(task['cover'], 'file://${p.join(library, name, 'cover.jpg')}');
      Directory(task['path']).deleteSync(recursive: true);
      expect(copy.existsSync(), isFalse);
      expect(original.readAsStringSync(), 'original');
    }
  });
}
