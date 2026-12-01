import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/tv/lan_server/tv_lan_protocol.dart';
import 'package:venera/tv/lan_server/tv_lan_server.dart';
import 'package:venera/utils/sync_config_transfer.dart';

const _token = 'abcdefghijklmnopqrstuv';

TvLanStateSnapshot _snapshot({String? syncState}) => TvLanStateSnapshot(
  appVersion: '1.0.0',
  language: 'en-US',
  webdavConfigured: true,
  webdavUrl: 'https://dav.example/sync',
  webdavUser: 'reader',
  webdavSyncMode: 'dataSaver',
  syncing: false,
  lastSyncError: null,
  syncState: syncState,
  libraries: const [],
  readerMode: 'galleryLeftToRight',
  tvLayoutMode: 'fitPage',
  autoPageTurningInterval: 5,
  tvPreloadCount: 1,
  themeMode: 'dark',
);

class _Response {
  const _Response(this.status, this.body, this.headers);

  final int status;
  final String body;
  final HttpHeaders headers;

  Map<String, dynamic> get json => jsonDecode(body) as Map<String, dynamic>;
}

Future<_Response> _call(
  TvLanServer server,
  String method,
  String path, {
  Object? json,
  List<int>? bytes,
  String? token,
  Map<String, String> headers = const {},
}) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.openUrl(
      method,
      Uri.parse('http://${server.address.address}:${server.port}$path'),
    );
    if (token != null) request.headers.set('X-TV-Token', token);
    headers.forEach(request.headers.set);
    if (json != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(json)));
    } else if (bytes != null) {
      request.add(bytes);
    }
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    return _Response(response.statusCode, body, response.headers);
  } finally {
    client.close(force: true);
  }
}

Future<TvLanServer> _start({
  TvLanStateSnapshot Function()? getState,
  Future<TvLanApplyResult> Function(TvLanApplyRequest request)? onApply,
  Future<TvLanSyncResult> Function()? onSync,
  Future<TvLanBackupResult> Function(String name, Uint8List bytes)? onBackup,
  void Function(TvLanActivity activity, String? detail)? onActivity,
  void Function(String pin)? onPinRotated,
  void Function()? onExpired,
  Duration lifetime = const Duration(minutes: 10),
}) async {
  final server = await TvLanServer.start(
    getState: getState ?? _snapshot,
    testWebdav: (url, user, pass, {root}) async =>
        const TvLanTestResult(ok: true, latencyMs: 3),
    onApplyRequest:
        onApply ?? (_) async => const TvLanApplyResult(accepted: true),
    onTriggerSync: onSync ?? () async => const TvLanSyncResult(ok: true),
    onUploadBackup: onBackup,
    onActivity: onActivity,
    onPinRotated: onPinRotated,
    onExpired: onExpired,
    bindAddress: InternetAddress.loopbackIPv4,
    preferredPorts: const [],
    lifetime: lifetime,
    assetLoader: (path) async => path == 'index.html'
        ? Uint8List.fromList(utf8.encode('<!doctype html><p>setup</p>'))
        : null,
  );
  addTearDown(server.close);
  return server;
}

void main() {
  group('TvLanEndpoint', () {
    test('QR address round-trips and only accepts private LAN hosts', () {
      final endpoint = TvLanEndpoint(
        address: InternetAddress('192.168.1.20'),
        port: 9988,
        token: _token,
      );
      final qr = endpoint.qrUri.toString();
      expect(qr, 'http://192.168.1.20:9988/?app=venera&t=$_token');
      final parsed = TvLanEndpoint.parse(qr)!;
      expect(parsed.address.address, '192.168.1.20');
      expect(parsed.port, 9988);
      expect(parsed.token, _token);
      expect(isSyncConfigUri(qr), isFalse);

      for (final rejected in [
        'http://8.8.8.8:9988/?app=venera&t=$_token',
        'https://192.168.1.20:9988/?app=venera&t=$_token',
        'http://192.168.1.20:9988/?t=$_token',
        'http://192.168.1.20:9988/?app=venera&t=short',
        'http://192.168.1.20/?app=venera&t=$_token',
        'http://192.168.1.20:80/?app=venera&t=$_token',
        'venera://sync?v=1&d=sample',
        '',
      ]) {
        expect(TvLanEndpoint.parse(rejected), isNull, reason: rejected);
      }
    });
  });

  group('TvLanWebdavConfig.tryParse', () {
    test('rejects URLs with credentials, fragments or other schemes', () {
      for (final url in [
        'https://user:secret@dav.example/',
        'https://dav.example/#frag',
        'ftp://dav.example/',
        'dav.example',
      ]) {
        expect(
          TvLanWebdavConfig.tryParse({'url': url, 'user': 'u', 'pass': 'p'}),
          isNull,
          reason: url,
        );
      }
      expect(
        TvLanWebdavConfig.tryParse({
          'url': 'http://192.168.1.5:5005/dav',
        })?.isCleartextHttp,
        isTrue,
      );
    });

    test('maps the legacy boolean like a phone scan does', () {
      TvLanWebdavConfig? parse(Map<String, dynamic> extra) =>
          TvLanWebdavConfig.tryParse({'url': 'https://dav.example/', ...extra});
      expect(parse({'syncMode': 'manual'})!.syncMode, 'manual');
      expect(
        parse({'syncMode': 'bogus', 'autoSync': true})!.syncMode,
        'realtime',
      );
      expect(parse({'autoSync': false})!.syncMode, 'manual');
      expect(parse({})!.syncMode, 'dataSaver');
    });

    test('fills the password and skip list from a decrypted QR', () {
      final config = TvLanWebdavConfig.tryParse(
        {'url': 'https://dav.example/', 'user': 'reader', 'pass': ''},
        fallbackPassword: 'from-qr',
        fallbackDisableSyncFields: 'proxy',
      )!;
      expect(config.pass, 'from-qr');
      expect(config.disableSyncFields, 'proxy');

      final typed = TvLanWebdavConfig.tryParse(
        {
          'url': 'https://dav.example/',
          'pass': 'typed',
          'disableSyncFields': 'theme_mode',
        },
        fallbackPassword: 'from-qr',
        fallbackDisableSyncFields: 'proxy',
      )!;
      expect(typed.pass, 'typed');
      expect(typed.disableSyncFields, 'theme_mode');
    });
  });

  group('TvLanServer', () {
    test(
      'serves the bundled page and refuses foreign hosts and origins',
      () async {
        final activity = <TvLanActivity>[];
        final server = await _start(onActivity: (a, _) => activity.add(a));

        final page = await _call(server, 'GET', '/');
        expect(page.status, HttpStatus.ok);
        expect(page.body, contains('setup'));
        expect(
          page.headers.value('content-security-policy'),
          contains("connect-src 'self'"),
        );
        expect(activity, contains(TvLanActivity.clientConnected));

        expect(
          (await _call(server, 'GET', '/missing.js')).status,
          HttpStatus.notFound,
        );
        expect(
          (await _call(
            server,
            'GET',
            '/',
            headers: {'host': 'evil.example'},
          )).status,
          HttpStatus.forbidden,
        );
        expect(
          (await _call(
            server,
            'GET',
            '/api/info',
            headers: {'origin': 'http://evil.example'},
          )).status,
          HttpStatus.forbidden,
        );

        final info = await _call(server, 'GET', '/api/info');
        expect(info.status, HttpStatus.ok);
        expect(info.body, isNot(contains(server.token)));
        expect(info.body, isNot(contains(server.pin)));
      },
    );

    test(
      'API calls need the session token and never return passwords',
      () async {
        final server = await _start();
        expect(
          (await _call(server, 'GET', '/api/state')).status,
          HttpStatus.unauthorized,
        );
        expect(
          (await _call(server, 'GET', '/api/state', token: 'x' * 22)).status,
          HttpStatus.unauthorized,
        );
        final state = await _call(
          server,
          'GET',
          '/api/state',
          token: server.token,
        );
        expect(state.status, HttpStatus.ok);
        expect(state.json['webdav']['url'], 'https://dav.example/sync');
        expect(state.body, isNot(contains('pass')));
      },
    );

    test(
      'the PIN unlocks the token; repeated misses rotate and lock it',
      () async {
        final rotated = <String>[];
        final server = await _start(onPinRotated: rotated.add);

        final ok = await _call(
          server,
          'POST',
          '/api/auth',
          json: {'pin': server.pin},
        );
        expect(ok.status, HttpStatus.ok);
        expect(ok.json['token'], server.token);

        final oldPin = server.pin;
        final wrong = oldPin == '000000' ? '111111' : '000000';
        for (var i = 0; i < 4; i++) {
          final miss = await _call(
            server,
            'POST',
            '/api/auth',
            json: {'pin': wrong},
          );
          expect(miss.status, HttpStatus.forbidden);
          expect(miss.json['error'], 'wrong_pin');
        }
        final fifth = await _call(
          server,
          'POST',
          '/api/auth',
          json: {'pin': wrong},
        );
        expect(fifth.status, HttpStatus.tooManyRequests);
        expect(fifth.json['error'], 'pin_rotated');
        expect(rotated, [server.pin]);

        // Even the new PIN waits out the lockout.
        final locked = await _call(
          server,
          'POST',
          '/api/auth',
          json: {'pin': server.pin},
        );
        expect(locked.status, HttpStatus.tooManyRequests);
        expect(locked.json['error'], 'pin_locked');
        expect(
          locked.json['retryAfterSeconds'],
          inInclusiveRange(1, TvLanServer.pinLockout.inSeconds + 1),
        );
      },
    );

    test(
      'settings wait for the TV decision and one dialog at a time',
      () async {
        final decision = Completer<TvLanApplyResult>();
        final received = <TvLanApplyRequest>[];
        final server = await _start(
          onApply: (request) {
            received.add(request);
            return decision.future;
          },
        );

        final pending = _call(
          server,
          'POST',
          '/api/settings/apply',
          token: server.token,
          json: {
            'webdav': {
              'url': 'http://192.168.1.5:5005/dav',
              'user': 'reader',
              'pass': 'secret',
              'syncMode': 'manual',
              'autoSyncNow': true,
            },
          },
        );
        while (received.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        final busy = await _call(
          server,
          'POST',
          '/api/settings/apply',
          token: server.token,
          json: {'deleteLibraryId': 'lib'},
        );
        expect(busy.status, HttpStatus.conflict);

        decision.complete(const TvLanApplyResult(accepted: false));
        final declined = await pending;
        expect(declined.status, HttpStatus.ok);
        expect(declined.json['accepted'], isFalse);

        final webdav = received.single.webdav!;
        expect(webdav.url, 'http://192.168.1.5:5005/dav');
        expect(webdav.pass, 'secret');
        expect(webdav.syncMode, 'manual');
        expect(webdav.autoSyncNow, isTrue);
        expect(received.single.hasCleartextHttp, isTrue);

        final invalid = await _call(
          server,
          'POST',
          '/api/settings/apply',
          token: server.token,
          json: {
            'webdav': {'url': 'https://u:p@dav.example/'},
          },
        );
        expect(invalid.status, HttpStatus.badRequest);
        expect(
          (await _call(
            server,
            'POST',
            '/api/settings/apply',
            token: server.token,
            json: <String, dynamic>{},
          )).status,
          HttpStatus.badRequest,
        );
      },
    );

    test('a decrypted sync QR keeps its password on the TV', () async {
      final received = <TvLanApplyRequest>[];
      final server = await _start(
        onApply: (request) async {
          received.add(request);
          return const TvLanApplyResult(accepted: true);
        },
      );
      const payload = SyncConfigPayload(
        url: 'https://dav.example/sync',
        user: 'reader',
        pass: 'qr-secret',
        autoSync: false,
        disableSyncFields: 'proxy',
      );
      final pin = generateSyncPin();
      final raw = encodeSyncConfigToUri(payload, pin);

      final wrongPin = pin == '000000' ? '111111' : '000000';
      final bad = await _call(
        server,
        'POST',
        '/api/import-sync-qr',
        token: server.token,
        json: {'raw': raw, 'pin': wrongPin},
      );
      expect(bad.status, HttpStatus.badRequest);
      expect(bad.json['error'], 'wrong_pin');

      final staged = await _call(
        server,
        'POST',
        '/api/import-sync-qr',
        token: server.token,
        json: {'raw': raw, 'pin': pin},
      );
      expect(staged.status, HttpStatus.ok);
      expect(staged.body, isNot(contains('qr-secret')));
      final preview = staged.json['preview'] as Map<String, dynamic>;
      expect(preview['url'], 'https://dav.example/sync');
      expect(preview['autoSync'], isFalse);
      expect(preview['hasPassword'], isTrue);

      final applied = await _call(
        server,
        'POST',
        '/api/settings/apply',
        token: server.token,
        json: {
          'webdavImportId': staged.json['importId'],
          'webdav': {
            'url': preview['url'],
            'user': preview['user'],
            'pass': '',
            'syncMode': 'manual',
          },
        },
      );
      expect(applied.json['accepted'], isTrue);
      final webdav = received.single.webdav!;
      expect(webdav.pass, 'qr-secret');
      expect(webdav.disableSyncFields, 'proxy');
    });

    test('backups need the token and a backup file name', () async {
      final uploads = <(String, int)>[];
      final server = await _start(
        onBackup: (name, bytes) async {
          uploads.add((name, bytes.length));
          return const TvLanBackupResult(accepted: true);
        },
      );
      final body = List<int>.filled(1024, 7);
      expect(
        (await _call(
          server,
          'POST',
          '/api/backup/upload',
          bytes: body,
          headers: {'x-file-name': 'backup.venera'},
        )).status,
        HttpStatus.unauthorized,
      );
      expect(
        (await _call(
          server,
          'POST',
          '/api/backup/upload',
          token: server.token,
          bytes: body,
          headers: {'x-file-name': 'notes.txt'},
        )).status,
        HttpStatus.badRequest,
      );
      final ok = await _call(
        server,
        'POST',
        '/api/backup/upload',
        token: server.token,
        bytes: body,
        headers: {
          'x-file-name': Uri.encodeComponent('../dir/My backup.venera'),
        },
      );
      expect(ok.status, HttpStatus.ok);
      expect(ok.json['accepted'], isTrue);
      expect(uploads, [('My backup.venera', 1024)]);
    });

    test('the phone page learns how the TV sync went', () async {
      final server = await _start(
        getState: () => _snapshot(syncState: 'downloaded'),
        onSync: () async =>
            const TvLanSyncResult(ok: true, outcome: 'upToDate'),
      );
      final state = await _call(
        server,
        'GET',
        '/api/state',
        token: server.token,
      );
      expect(state.json['webdav']['syncState'], 'downloaded');
      final sync = await _call(
        server,
        'POST',
        '/api/webdav/sync-now',
        token: server.token,
      );
      expect(sync.json, {'ok': true, 'outcome': 'upToDate'});
    });

    test('the session closes when it expires', () async {
      final expired = Completer<void>();
      final server = await _start(
        lifetime: const Duration(milliseconds: 60),
        onExpired: expired.complete,
      );
      // HttpServer.port throws once the socket is closed.
      final port = server.port;
      await expired.future.timeout(const Duration(seconds: 5));
      expect(server.active, isFalse);
      // The expiry timer does not await the socket close.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, port),
        throwsA(isA<SocketException>()),
      );
    });
  });
}
