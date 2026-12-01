import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:venera/tv/lan_server/tv_lan_network.dart';
import 'package:venera/tv/lan_server/tv_lan_protocol.dart';
import 'package:venera/utils/sync_config_transfer.dart';

typedef TvLanAssetLoader = Future<Uint8List?> Function(String relativePath);

Future<Uint8List?> _defaultAssetLoader(String relativePath) async {
  try {
    final data = await rootBundle.load('assets/tv_web/$relativePath');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } catch (_) {
    return null;
  }
}

String _randomToken(int byteLength) {
  final rnd = Random.secure();
  final bytes = Uint8List.fromList(
    List<int>.generate(byteLength, (_) => rnd.nextInt(256)),
  );
  return base64Url.encode(bytes).replaceAll('=', '');
}

String _randomPin() {
  final rnd = Random.secure();
  final buf = StringBuffer();
  for (var i = 0; i < 6; i++) {
    buf.write(rnd.nextInt(10));
  }
  return buf.toString();
}

bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

class _StagedSyncImport {
  _StagedSyncImport(this.payload, this.createdAt);
  final SyncConfigPayload payload;
  final DateTime createdAt;
}

/// Server events shown on the TV page; the page owns the wording.
enum TvLanActivity {
  /// Detail: the client address.
  clientConnected,

  /// Detail: the client address.
  pinVerified,
  testingWebdav,
  syncQrDecrypted,
  awaitingConfirmation,
  settingsSaved,
  requestDeclined,
  syncing,

  /// Detail: the file name.
  backupReceived,
}

/// LAN-only HTTP server hosted on the TV. Serves the setup page bundled in the
/// APK and handles WebDAV tests, settings the TV user confirms, sync QR
/// decryption and backup uploads; nothing goes through an outside server.
class TvLanServer {
  TvLanServer._({
    required HttpServer server,
    required this.address,
    required this.token,
    required String pin,
    required this.expiresAt,
    required this.getState,
    required this.testWebdav,
    required this.onApplyRequest,
    required this.onTriggerSync,
    required this.assetLoader,
    this.onUploadBackup,
    this.onActivity,
    this.onPinRotated,
    this.onExpired,
  }) : _server = server,
       _pin = pin;

  static const int _maxJsonBodyBytes = 32 * 1024;
  static const int _maxBackupBodyBytes = 64 * 1024 * 1024;
  static const int _maxPinFailures = 5;

  /// Pause after [_maxPinFailures] wrong PINs. A new PIN alone would still
  /// allow unlimited guessing; this caps it at a few per minute.
  static const Duration pinLockout = Duration(seconds: 30);
  static const _cspHeader =
      "default-src 'self'; script-src 'self'; style-src 'self'; "
      "img-src 'self' blob: data:; connect-src 'self'; "
      "base-uri 'none'; form-action 'self'";

  final HttpServer _server;
  final InternetAddress address;
  final String token;
  String _pin;
  DateTime expiresAt;
  final TvLanStateSnapshot Function() getState;
  final Future<TvLanTestResult> Function(
    String url,
    String user,
    String pass, {
    String? root,
  })
  testWebdav;
  final Future<TvLanApplyResult> Function(TvLanApplyRequest request)
  onApplyRequest;
  final Future<TvLanSyncResult> Function() onTriggerSync;
  final Future<TvLanBackupResult> Function(String fileName, Uint8List bytes)?
  onUploadBackup;
  final TvLanAssetLoader assetLoader;
  final void Function(TvLanActivity activity, String? detail)? onActivity;
  final void Function(String newPin)? onPinRotated;
  final void Function()? onExpired;

  Timer? _expiryTimer;
  bool _active = true;
  bool _confirming = false;
  int _pinFailures = 0;
  DateTime? _pinLockedUntil;
  final Map<String, _StagedSyncImport> _stagedImports = {};

  int get port => _server.port;
  bool get active => _active;
  String get pin => _pin;

  TvLanEndpoint get endpoint =>
      TvLanEndpoint(address: address, port: port, token: token);

  /// The full URL encoded in the TV QR code (short, sparse, LAN-only).
  Uri get qrUri => endpoint.qrUri;

  /// Human-readable short LAN URL for manual typing on a phone or PC browser.
  String get displayUrl => endpoint.displayAddress;

  static Future<TvLanServer> start({
    required TvLanStateSnapshot Function() getState,
    required Future<TvLanTestResult> Function(
      String url,
      String user,
      String pass, {
      String? root,
    })
    testWebdav,
    required Future<TvLanApplyResult> Function(TvLanApplyRequest request)
    onApplyRequest,
    required Future<TvLanSyncResult> Function() onTriggerSync,
    Future<TvLanBackupResult> Function(String fileName, Uint8List bytes)?
    onUploadBackup,
    void Function(TvLanActivity activity, String? detail)? onActivity,
    void Function(String newPin)? onPinRotated,
    void Function()? onExpired,
    InternetAddress? bindAddress,
    List<int> preferredPorts = kTvLanPreferredPorts,
    Duration lifetime = const Duration(minutes: 10),
    TvLanAssetLoader? assetLoader,
  }) async {
    InternetAddress target;
    if (bindAddress != null) {
      target = bindAddress;
    } else {
      final ifaces = await discoverLanInterfaces();
      if (ifaces.isEmpty) {
        throw const SocketException('No local network interface available');
      }
      target = ifaces.first.address;
    }

    final httpServer = await bindTvLanHttpServer(
      target,
      preferredPorts: preferredPorts,
    );
    httpServer.idleTimeout = const Duration(seconds: 15);

    final instance = TvLanServer._(
      server: httpServer,
      address: target,
      token: _randomToken(16),
      pin: _randomPin(),
      expiresAt: DateTime.now().add(lifetime),
      getState: getState,
      testWebdav: testWebdav,
      onApplyRequest: onApplyRequest,
      onTriggerSync: onTriggerSync,
      onUploadBackup: onUploadBackup,
      assetLoader: assetLoader ?? _defaultAssetLoader,
      onActivity: onActivity,
      onPinRotated: onPinRotated,
      onExpired: onExpired,
    );
    instance._armExpiry(lifetime);
    httpServer.listen(instance._handleRequest);
    return instance;
  }

  void _armExpiry(Duration lifetime) {
    _expiryTimer?.cancel();
    expiresAt = DateTime.now().add(lifetime);
    _expiryTimer = Timer(lifetime, () {
      if (!_active) return;
      close();
      onExpired?.call();
    });
  }

  /// Extends the active session lifetime without rotating the QR code.
  void extend({Duration lifetime = const Duration(minutes: 10)}) {
    if (!_active) return;
    _armExpiry(lifetime);
  }

  Future<void> close() async {
    if (!_active) return;
    _active = false;
    _expiryTimer?.cancel();
    _stagedImports.clear();
    try {
      await _server.close(force: true);
    } catch (_) {}
  }

  bool _isAllowedHost(HttpRequest request) {
    final hostHeader = request.headers.value(HttpHeaders.hostHeader);
    if (hostHeader == null || hostHeader.isEmpty) return false;
    final expected = '${address.address}:$port';
    if (hostHeader == expected) return true;
    if (address.isLoopback &&
        (hostHeader == 'localhost:$port' || hostHeader == '127.0.0.1:$port')) {
      return true;
    }
    return false;
  }

  bool _isAllowedOrigin(HttpRequest request) {
    final origin = request.headers.value('origin');
    if (origin == null || origin.isEmpty) return true;
    final expected = 'http://${address.address}:$port';
    if (origin == expected) return true;
    if (address.isLoopback &&
        (origin == 'http://localhost:$port' ||
            origin == 'http://127.0.0.1:$port')) {
      return true;
    }
    return false;
  }

  bool _isAuthorized(HttpRequest request) {
    final headerToken = request.headers.value('x-tv-token') ?? '';
    return headerToken.isNotEmpty && _constantTimeEquals(headerToken, token);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.set('X-Content-Type-Options', 'nosniff');
    response.headers.set('Referrer-Policy', 'no-referrer');
    response.headers.set('X-Frame-Options', 'DENY');

    try {
      if (!_active) {
        _sendJson(response, HttpStatus.gone, {'error': 'session_expired'});
        return;
      }
      if (!_isAllowedHost(request) || !_isAllowedOrigin(request)) {
        _sendJson(response, HttpStatus.forbidden, {
          'error': 'forbidden_origin',
        });
        return;
      }

      final path = request.uri.path;
      if (request.method == 'GET' && !path.startsWith('/api/')) {
        await _serveStatic(request, response, path);
        return;
      }

      if (path == '/api/info' && request.method == 'GET') {
        final state = getState();
        _sendJson(response, HttpStatus.ok, {
          'app': 'VeneraX TV',
          'protocol': 2,
          'appVersion': state.appVersion,
          'language': state.language,
          'address': displayUrl,
          'backupUploadSupported': onUploadBackup != null,
          'expiresInSeconds': expiresAt
              .difference(DateTime.now())
              .inSeconds
              .clamp(0, 3600),
        });
        return;
      }

      if (path == '/api/auth' && request.method == 'POST') {
        await _handleAuth(request, response);
        return;
      }

      if (!_isAuthorized(request)) {
        _sendJson(response, HttpStatus.unauthorized, {'error': 'unauthorized'});
        return;
      }

      switch ((request.method, path)) {
        case ('GET', '/api/state'):
          _sendJson(response, HttpStatus.ok, getState().toJson());
          return;
        case ('POST', '/api/webdav/test'):
          await _handleTestWebdav(request, response);
          return;
        case ('POST', '/api/import-sync-qr'):
          await _handleImportSyncQr(request, response);
          return;
        case ('POST', '/api/settings/apply'):
          await _handleApply(request, response);
          return;
        case ('POST', '/api/webdav/sync-now'):
          await _handleSyncNow(response);
          return;
        case ('POST', '/api/backup/upload'):
          await _handleBackupUpload(request, response);
          return;
        default:
          _sendJson(response, HttpStatus.notFound, {'error': 'not_found'});
          return;
      }
    } catch (_) {
      try {
        _sendJson(response, HttpStatus.badRequest, {'error': 'bad_request'});
      } catch (_) {}
    } finally {
      try {
        await response.close();
      } on IOException {
        // Peer disconnected.
      }
    }
  }

  Future<void> _serveStatic(
    HttpRequest request,
    HttpResponse response,
    String path,
  ) async {
    final relative = switch (path) {
      '/' || '/index.html' => 'index.html',
      '/app.js' => 'app.js',
      '/style.css' => 'style.css',
      '/vendor/jsQR.js' => 'vendor/jsQR.js',
      _ => null,
    };
    if (relative == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    final bytes = await assetLoader(relative);
    if (bytes == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    if (relative == 'index.html') {
      response.headers.set('Content-Security-Policy', _cspHeader);
      final peer = request.connectionInfo?.remoteAddress.address;
      if (peer != null) {
        onActivity?.call(TvLanActivity.clientConnected, peer);
      }
    }
    response.headers.contentType = switch (relative) {
      'index.html' => ContentType.html,
      'style.css' => ContentType('text', 'css', charset: 'utf-8'),
      _ => ContentType('application', 'javascript', charset: 'utf-8'),
    };
    response.contentLength = bytes.length;
    response.add(bytes);
  }

  Future<void> _handleAuth(HttpRequest request, HttpResponse response) async {
    final json = await _readJson(request);
    final now = DateTime.now();
    final lockedUntil = _pinLockedUntil;
    if (lockedUntil != null && now.isBefore(lockedUntil)) {
      _sendJson(response, HttpStatus.tooManyRequests, {
        'error': 'pin_locked',
        'retryAfterSeconds': lockedUntil.difference(now).inSeconds + 1,
      });
      return;
    }
    final candidate = json?['pin']?.toString().trim() ?? '';
    if (candidate.length != 6 || !_constantTimeEquals(candidate, _pin)) {
      _pinFailures++;
      if (_pinFailures >= _maxPinFailures) {
        _pinFailures = 0;
        _pin = _randomPin();
        _pinLockedUntil = now.add(pinLockout);
        onPinRotated?.call(_pin);
        _sendJson(response, HttpStatus.tooManyRequests, {
          'error': 'pin_rotated',
          'retryAfterSeconds': pinLockout.inSeconds,
        });
        return;
      }
      _sendJson(response, HttpStatus.forbidden, {'error': 'wrong_pin'});
      return;
    }
    _pinFailures = 0;
    final peer = request.connectionInfo?.remoteAddress.address;
    onActivity?.call(TvLanActivity.pinVerified, peer);
    _sendJson(response, HttpStatus.ok, {'ok': true, 'token': token});
  }

  Future<void> _handleTestWebdav(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final json = await _readJson(request);
    if (json == null) {
      _sendJson(response, HttpStatus.badRequest, {'error': 'invalid_json'});
      return;
    }
    final url = json['url']?.toString().trim() ?? '';
    final user = json['user']?.toString().trim() ?? '';
    var pass = json['pass']?.toString() ?? '';
    final root = json['root']?.toString().trim();
    final importId = json['webdavImportId']?.toString();
    if (pass.isEmpty && importId != null) {
      pass = _stagedImports[importId]?.payload.pass ?? '';
    }
    if (parseValidWebdavUrl(url) == null) {
      _sendJson(response, HttpStatus.badRequest, {'error': 'invalid_url'});
      return;
    }
    onActivity?.call(TvLanActivity.testingWebdav, null);
    final watch = Stopwatch()..start();
    final res = await testWebdav(
      url,
      user,
      pass,
      root: (root != null && root.isNotEmpty) ? root : null,
    );
    watch.stop();
    _sendJson(
      response,
      HttpStatus.ok,
      TvLanTestResult(
        ok: res.ok,
        message: res.message,
        latencyMs: res.latencyMs ?? watch.elapsedMilliseconds,
      ).toJson(),
    );
  }

  Future<void> _handleImportSyncQr(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final json = await _readJson(request);
    final raw = json?['raw']?.toString().trim() ?? '';
    final pin = json?['pin']?.toString().trim() ?? '';
    if (raw.isEmpty || !RegExp(r'^\d{6}$').hasMatch(pin)) {
      _sendJson(response, HttpStatus.badRequest, {'error': 'invalid_code'});
      return;
    }
    try {
      final decoded = decodeSyncConfigFromUri(raw, pin);
      final uri = parseValidWebdavUrl(decoded.url);
      if (uri == null) {
        _sendJson(response, HttpStatus.badRequest, {'error': 'invalid_url'});
        return;
      }
      _pruneStagedImports();
      final importId = _randomToken(12);
      _stagedImports[importId] = _StagedSyncImport(decoded, DateTime.now());
      onActivity?.call(TvLanActivity.syncQrDecrypted, null);
      _sendJson(response, HttpStatus.ok, {
        'ok': true,
        'importId': importId,
        'preview': {
          'url': uri.toString(),
          'host': uri.host,
          'user': decoded.user,
          'autoSync': decoded.autoSync,
          'disableSyncFields': decoded.disableSyncFields,
          'hasPassword': decoded.pass.isNotEmpty,
        },
      });
    } on SyncConfigTransferException catch (e) {
      final code = switch (e.kind) {
        SyncConfigTransferError.wrongPinOrTampered => 'wrong_pin',
        SyncConfigTransferError.unsupportedVersion => 'unsupported_version',
        _ => 'invalid_code',
      };
      _sendJson(response, HttpStatus.badRequest, {'error': code});
    }
  }

  Future<void> _handleApply(HttpRequest request, HttpResponse response) async {
    if (_confirming) {
      _sendJson(response, HttpStatus.conflict, {'error': 'busy'});
      return;
    }
    final json = await _readJson(request);
    if (json == null) {
      _sendJson(response, HttpStatus.badRequest, {'error': 'invalid_json'});
      return;
    }

    TvLanWebdavConfig? webdav;
    if (json['webdav'] != null) {
      final importId = json['webdavImportId']?.toString();
      final staged = importId != null
          ? _stagedImports[importId]?.payload
          : null;
      webdav = TvLanWebdavConfig.tryParse(
        json['webdav'],
        fallbackPassword: staged?.pass,
        fallbackDisableSyncFields: staged?.disableSyncFields,
      );
      if (webdav == null) {
        _sendJson(response, HttpStatus.badRequest, {'error': 'invalid_webdav'});
        return;
      }
    }

    TvLanLibraryConfig? library;
    if (json['library'] != null) {
      library = TvLanLibraryConfig.tryParse(json['library']);
      if (library == null) {
        _sendJson(response, HttpStatus.badRequest, {
          'error': 'invalid_library',
        });
        return;
      }
    }

    final deleteLibraryId = json['deleteLibraryId']?.toString().trim();

    TvLanReadingConfig? reading;
    final readingRaw = json['reading'] ?? json;
    if (json['reading'] != null ||
        json.containsKey('readerMode') ||
        json.containsKey('tvLayoutMode') ||
        json.containsKey('autoPageTurningInterval') ||
        json.containsKey('themeMode')) {
      reading = TvLanReadingConfig.tryParse(readingRaw);
      if (json['reading'] != null && reading == null) {
        _sendJson(response, HttpStatus.badRequest, {
          'error': 'invalid_reading',
        });
        return;
      }
    }

    final applyRequest = TvLanApplyRequest(
      webdav: webdav,
      library: library,
      deleteLibraryId: (deleteLibraryId != null && deleteLibraryId.isNotEmpty)
          ? deleteLibraryId
          : null,
      reading: reading,
      remoteAddress: request.connectionInfo?.remoteAddress.address,
    );
    if (applyRequest.isEmpty) {
      _sendJson(response, HttpStatus.badRequest, {'error': 'empty_request'});
      return;
    }

    _confirming = true;
    onActivity?.call(TvLanActivity.awaitingConfirmation, null);
    try {
      final result = await onApplyRequest(applyRequest);
      if (result.accepted) {
        _stagedImports.clear();
        onActivity?.call(TvLanActivity.settingsSaved, null);
      } else {
        onActivity?.call(TvLanActivity.requestDeclined, null);
      }
      _sendJson(response, HttpStatus.ok, result.toJson());
    } finally {
      _confirming = false;
    }
  }

  Future<void> _handleSyncNow(HttpResponse response) async {
    onActivity?.call(TvLanActivity.syncing, null);
    final res = await onTriggerSync();
    _sendJson(response, HttpStatus.ok, res.toJson());
  }

  Future<void> _handleBackupUpload(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final handler = onUploadBackup;
    if (handler == null) {
      _sendJson(response, HttpStatus.notImplemented, {'error': 'unsupported'});
      return;
    }
    if (_confirming) {
      _sendJson(response, HttpStatus.conflict, {'error': 'busy'});
      return;
    }
    final rawName = Uri.decodeComponent(
      request.headers.value('x-file-name') ?? 'backup.venera',
    ).trim();
    final safeName = rawName.split(RegExp(r'[/\\]')).last;
    final lower = safeName.toLowerCase();
    if (safeName.isEmpty ||
        safeName.length > 200 ||
        (!lower.endsWith('.venera') && !lower.endsWith('.picadata'))) {
      _sendJson(response, HttpStatus.badRequest, {
        'error': 'invalid_file_type',
      });
      return;
    }
    final bytes = await _readBytes(
      request,
      maxBytes: _maxBackupBodyBytes,
      timeout: const Duration(minutes: 2),
    );
    if (bytes == null || bytes.isEmpty) {
      _sendJson(response, HttpStatus.requestEntityTooLarge, {
        'error': 'file_too_large',
      });
      return;
    }
    _confirming = true;
    onActivity?.call(TvLanActivity.backupReceived, safeName);
    try {
      final res = await handler(safeName, bytes);
      _sendJson(response, HttpStatus.ok, res.toJson());
    } finally {
      _confirming = false;
    }
  }

  void _pruneStagedImports() {
    final cutoff = DateTime.now().subtract(const Duration(minutes: 5));
    _stagedImports.removeWhere((_, entry) => entry.createdAt.isBefore(cutoff));
    while (_stagedImports.length >= 8) {
      _stagedImports.remove(_stagedImports.keys.first);
    }
  }

  Future<Map<String, dynamic>?> _readJson(HttpRequest request) async {
    final bytes = await _readBytes(
      request,
      maxBytes: _maxJsonBodyBytes,
      timeout: const Duration(seconds: 10),
    );
    if (bytes == null) return null;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _readBytes(
    HttpRequest request, {
    required int maxBytes,
    required Duration timeout,
  }) async {
    final builder = BytesBuilder(copy: false);
    final iterator = StreamIterator(request);
    final elapsed = Stopwatch()..start();
    try {
      while (true) {
        final remaining = timeout - elapsed.elapsed;
        if (remaining <= Duration.zero) return null;
        if (!await iterator.moveNext().timeout(remaining)) break;
        final chunk = iterator.current;
        if (builder.length + chunk.length > maxBytes) return null;
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    } finally {
      await iterator.cancel();
    }
  }

  void _sendJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> body,
  ) {
    final bytes = utf8.encode(jsonEncode(body));
    response
      ..statusCode = statusCode
      ..headers.contentType = ContentType.json
      ..contentLength = bytes.length
      ..add(bytes);
  }
}
