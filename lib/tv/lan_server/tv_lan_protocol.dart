import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:venera/foundation/auto_page_turning.dart';
import 'package:venera/pages/reader/reader.dart' show ReaderMode;
import 'package:venera/tv/lan_server/tv_lan_network.dart';

/// Allowed TV screen layout modes for the reader.
enum TvReaderLayoutMode {
  fitPage('fitPage'),
  fitWidth('fitWidth'),
  doublePage('doublePage');

  const TvReaderLayoutMode(this.key);
  final String key;

  static TvReaderLayoutMode? tryFromKey(Object? value) {
    if (value is! String) return null;
    for (final item in values) {
      if (item.key == value) return item;
    }
    return null;
  }
}

/// Allowed WebDAV sync modes exposed over LAN configuration.
const kTvLanSyncModes = {'manual', 'dataSaver', 'realtime'};

/// Allowed theme modes exposed over LAN configuration.
const kTvLanThemeModes = {'dark', 'light', 'system'};

/// Validates a WebDAV URL supporting both `https://` and local/LAN `http://`.
/// Rejects embedded credentials, fragments, malformed URIs, or excessive length.
Uri? parseValidWebdavUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.length > 2048) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') return null;
  if (uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.hasFragment) {
    return null;
  }
  return uri;
}

/// Validated WebDAV data-sync settings received from the LAN web page or app.
class TvLanWebdavConfig {
  const TvLanWebdavConfig({
    required this.url,
    required this.user,
    required this.pass,
    this.syncMode = 'dataSaver',
    this.disableSyncFields = '',
    this.autoSyncNow = false,
  });

  final String url;
  final String user;
  final String pass;
  final String syncMode;
  final String disableSyncFields;
  final bool autoSyncNow;

  bool get isCleartextHttp => Uri.tryParse(url)?.scheme.toLowerCase() == 'http';

  String get host => Uri.tryParse(url)?.host ?? url;

  Map<String, dynamic> toJson() => {
    'url': url,
    'user': user,
    'pass': pass,
    'syncMode': syncMode,
    'disableSyncFields': disableSyncFields,
    'autoSyncNow': autoSyncNow,
  };

  /// The fallbacks come from a decrypted sync QR the page filled the form
  /// from; the page never receives the password itself.
  static TvLanWebdavConfig? tryParse(
    Object? raw, {
    String? fallbackPassword,
    String? fallbackDisableSyncFields,
  }) {
    if (raw is! Map) return null;
    final urlRaw = raw['url']?.toString().trim() ?? '';
    final user = raw['user']?.toString().trim() ?? '';
    var pass = raw['pass']?.toString() ?? '';
    if (pass.isEmpty &&
        fallbackPassword != null &&
        fallbackPassword.isNotEmpty) {
      pass = fallbackPassword;
    }
    final uri = parseValidWebdavUrl(urlRaw);
    if (uri == null || user.length > 1024 || pass.length > 4096) {
      return null;
    }
    final modeRaw = raw['syncMode']?.toString();
    // Without a tier, the legacy boolean decides like a phone scan does:
    // false meant nothing automatic.
    final syncMode = modeRaw != null && kTvLanSyncModes.contains(modeRaw)
        ? modeRaw
        : switch (raw['autoSync']) {
            true => 'realtime',
            false => 'manual',
            _ => 'dataSaver',
          };
    var disableFields = raw['disableSyncFields']?.toString() ?? '';
    if (disableFields.isEmpty && fallbackDisableSyncFields != null) {
      disableFields = fallbackDisableSyncFields;
    }
    if (disableFields.length > 1024) return null;
    return TvLanWebdavConfig(
      url: uri.toString(),
      user: user,
      pass: pass,
      syncMode: syncMode,
      disableSyncFields: disableFields,
      autoSyncNow: raw['autoSyncNow'] == true,
    );
  }
}

/// Validated WebDAV comic library entry submitted from the LAN web page.
class TvLanLibraryConfig {
  const TvLanLibraryConfig({
    this.id,
    required this.name,
    required this.url,
    required this.user,
    required this.pass,
    required this.root,
    this.enabled = true,
    this.detectLinkedFolders = false,
  });

  final String? id;
  final String name;
  final String url;
  final String user;
  final String pass;
  final String root;
  final bool enabled;
  final bool detectLinkedFolders;

  bool get isCleartextHttp => Uri.tryParse(url)?.scheme.toLowerCase() == 'http';

  String get displayName {
    if (name.trim().isNotEmpty) return name.trim();
    final host = Uri.tryParse(url)?.host ?? url;
    final cleanRoot = root.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    return cleanRoot.isEmpty ? host : '$host/$cleanRoot';
  }

  static TvLanLibraryConfig? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final urlRaw = raw['url']?.toString().trim() ?? '';
    final uri = parseValidWebdavUrl(urlRaw);
    if (uri == null) return null;
    final id = raw['id']?.toString().trim();
    final name = raw['name']?.toString().trim() ?? '';
    final user = raw['user']?.toString().trim() ?? '';
    final pass = raw['pass']?.toString() ?? '';
    final root = raw['root']?.toString().trim() ?? '';
    if (name.length > 128 ||
        user.length > 1024 ||
        pass.length > 4096 ||
        root.length > 1024) {
      return null;
    }
    return TvLanLibraryConfig(
      id: (id != null && id.isNotEmpty) ? id : null,
      name: name,
      url: uri.toString(),
      user: user,
      pass: pass,
      root: root,
      enabled: raw['enabled'] != false,
      detectLinkedFolders: raw['detectLinkedFolders'] == true,
    );
  }
}

/// Validated TV reading & appearance preferences submitted from the LAN page.
class TvLanReadingConfig {
  const TvLanReadingConfig({
    this.readerMode,
    this.layoutMode,
    this.autoPageTurningInterval,
    this.autoScrollSpeed,
    this.autoPageTurningMode,
    this.preloadCount,
    this.themeMode,
  });

  final ReaderMode? readerMode;
  final TvReaderLayoutMode? layoutMode;
  final int? autoPageTurningInterval;
  final int? autoScrollSpeed;
  final String? autoPageTurningMode;
  final int? preloadCount;
  final String? themeMode;

  bool get isEmpty =>
      readerMode == null &&
      layoutMode == null &&
      autoPageTurningInterval == null &&
      autoScrollSpeed == null &&
      autoPageTurningMode == null &&
      preloadCount == null &&
      themeMode == null;

  static TvLanReadingConfig? tryParse(Object? raw) {
    if (raw is! Map) return null;
    ReaderMode? mode;
    if (raw['readerMode'] case final String key when key.isNotEmpty) {
      mode = ReaderMode.values.where((m) => m.key == key).firstOrNull;
      if (mode == null) return null;
    }
    TvReaderLayoutMode? layout;
    if (raw['tvLayoutMode'] != null) {
      layout = TvReaderLayoutMode.tryFromKey(raw['tvLayoutMode']);
      if (layout == null) return null;
    }
    int? interval;
    if (raw['autoPageTurningInterval'] != null) {
      final v = raw['autoPageTurningInterval'];
      if (v is! int || v < autoTurnIntervalMin || v > autoTurnIntervalMax) {
        return null;
      }
      interval = v;
    }
    int? speed;
    if (raw['autoScrollSpeed'] != null) {
      final v = raw['autoScrollSpeed'];
      if (v is! int || v < autoScrollSpeedMin || v > autoScrollSpeedMax) {
        return null;
      }
      speed = v;
    }
    String? autoMode;
    if (raw['autoPageTurningMode'] case final String m when m.isNotEmpty) {
      if (m != autoTurnModePage && m != autoTurnModeScroll) return null;
      autoMode = m;
    }
    int? preload;
    if (raw['tvPreloadCount'] != null) {
      final v = raw['tvPreloadCount'];
      if (v is! int || v < 0 || v > 2) return null;
      preload = v;
    }
    String? theme;
    if (raw['themeMode'] case final String t when t.isNotEmpty) {
      if (!kTvLanThemeModes.contains(t)) return null;
      theme = t;
    }
    final result = TvLanReadingConfig(
      readerMode: mode,
      layoutMode: layout,
      autoPageTurningInterval: interval,
      autoScrollSpeed: speed,
      autoPageTurningMode: autoMode,
      preloadCount: preload,
      themeMode: theme,
    );
    return result.isEmpty ? null : result;
  }
}

/// Complete settings application request awaiting TV confirmation.
class TvLanApplyRequest {
  const TvLanApplyRequest({
    this.webdav,
    this.library,
    this.deleteLibraryId,
    this.reading,
    this.remoteAddress,
  });

  final TvLanWebdavConfig? webdav;
  final TvLanLibraryConfig? library;
  final String? deleteLibraryId;
  final TvLanReadingConfig? reading;
  final String? remoteAddress;

  bool get isEmpty =>
      webdav == null &&
      library == null &&
      (deleteLibraryId == null || deleteLibraryId!.isEmpty) &&
      (reading == null || reading!.isEmpty);

  bool get hasCleartextHttp =>
      (webdav?.isCleartextHttp ?? false) || (library?.isCleartextHttp ?? false);
}

/// Sanitized summary of TV state returned to authenticated LAN clients.
/// Never includes stored WebDAV passwords.
class TvLanStateSnapshot {
  const TvLanStateSnapshot({
    required this.appVersion,
    required this.language,
    required this.webdavConfigured,
    required this.webdavUrl,
    required this.webdavUser,
    required this.webdavSyncMode,
    required this.syncing,
    required this.lastSyncError,
    this.syncState,
    required this.libraries,
    required this.readerMode,
    required this.tvLayoutMode,
    required this.autoPageTurningInterval,
    required this.tvPreloadCount,
    required this.themeMode,
  });

  final String appVersion;
  final String language;
  final bool webdavConfigured;
  final String webdavUrl;
  final String webdavUser;
  final String webdavSyncMode;
  final bool syncing;
  final String? lastSyncError;

  /// Last sync started from the setup page: running, failed, or what it did.
  final String? syncState;
  final List<Map<String, dynamic>> libraries;
  final String readerMode;
  final String tvLayoutMode;
  final int autoPageTurningInterval;
  final int tvPreloadCount;
  final String themeMode;

  Map<String, dynamic> toJson() => {
    'appVersion': appVersion,
    'language': language,
    'webdav': {
      'configured': webdavConfigured,
      'url': webdavUrl,
      'user': webdavUser,
      'syncMode': webdavSyncMode,
      'syncing': syncing,
      'lastError': lastSyncError,
      'syncState': syncState,
    },
    'libraries': libraries,
    'reading': {
      'readerMode': readerMode,
      'tvLayoutMode': tvLayoutMode,
      'autoPageTurningInterval': autoPageTurningInterval,
      'tvPreloadCount': tvPreloadCount,
      'themeMode': themeMode,
    },
  };
}

class TvLanTestResult {
  const TvLanTestResult({required this.ok, this.message, this.latencyMs});

  final bool ok;
  final String? message;
  final int? latencyMs;

  Map<String, dynamic> toJson() => {
    'ok': ok,
    if (message != null) 'message': message,
    if (latencyMs != null) 'latencyMs': latencyMs,
  };
}

class TvLanApplyResult {
  const TvLanApplyResult({
    required this.accepted,
    this.message,
    this.syncStarted = false,
  });

  final bool accepted;
  final String? message;
  final bool syncStarted;

  Map<String, dynamic> toJson() => {
    'accepted': accepted,
    if (message != null) 'message': message,
    'syncStarted': syncStarted,
  };
}

class TvLanSyncResult {
  const TvLanSyncResult({required this.ok, this.message, this.outcome});

  final bool ok;
  final String? message;

  /// What a successful sync did, as named by the setup page's sync state.
  final String? outcome;

  Map<String, dynamic> toJson() => {
    'ok': ok,
    if (message != null) 'message': message,
    if (outcome != null) 'outcome': outcome,
  };
}

class TvLanBackupResult {
  const TvLanBackupResult({required this.accepted, this.message});

  final bool accepted;
  final String? message;

  Map<String, dynamic> toJson() => {
    'accepted': accepted,
    if (message != null) 'message': message,
  };
}

/// Parsed TV LAN QR endpoint so the VeneraX mobile scanner can push settings
/// directly to the exact same LAN QR code that phone browsers scan.
class TvLanEndpoint {
  const TvLanEndpoint({
    required this.address,
    required this.port,
    required this.token,
  });

  final InternetAddress address;
  final int port;
  final String token;

  Uri get baseUri => Uri(scheme: 'http', host: address.address, port: port);

  Uri get qrUri => Uri(
    scheme: 'http',
    host: address.address,
    port: port,
    path: '/',
    queryParameters: {'app': 'venera', 't': token},
  );

  String get displayAddress => 'http://${address.address}:$port';

  /// Recognizes our local LAN QR URL (`http://<lan-ip>:<port>/?app=venera&t=...`).
  static TvLanEndpoint? parse(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty || trimmed.length > 512) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme.toLowerCase() != 'http') return null;
    if (uri.queryParameters['app'] != 'venera') return null;
    final token = uri.queryParameters['t'] ?? '';
    if (token.length < 16 || token.length > 128) return null;
    final ip = InternetAddress.tryParse(uri.host);
    if (ip == null || (!isPrivateLanIPv4(ip) && !ip.isLoopback)) return null;
    final port = uri.hasPort ? uri.port : 80;
    if (port < 1024 || port > 65535) return null;
    return TvLanEndpoint(address: ip, port: port, token: token);
  }

  /// Sends settings directly from the VeneraX mobile app to the TV's local
  /// HTTP server over LAN.
  Future<bool> send(Map<String, dynamic> payload) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.postUrl(
        baseUri.replace(path: '/api/settings/apply'),
      );
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set('X-TV-Token', token);
      request.add(utf8.encode(jsonEncode(payload)));
      final response = await request.close().timeout(
        const Duration(minutes: 2),
      );
      final body = await utf8.decodeStream(response);
      if (response.statusCode != HttpStatus.ok) {
        return false;
      }
      final json = jsonDecode(body);
      return json is Map && json['accepted'] == true;
    } finally {
      client.close(force: true);
    }
  }
}
