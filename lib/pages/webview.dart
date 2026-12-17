import 'dart:async';
import 'dart:convert';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/network/proxy.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/translations.dart';
import 'dart:io' as io;

export 'package:flutter_inappwebview/flutter_inappwebview.dart'
    show WebUri, URLRequest;

extension WebviewExtension on InAppWebViewController {
  Future<List<io.Cookie>?> getCookies(String url) async {
    if (url.contains("https://")) {
      url.replaceAll("https://", "");
    }
    if (url[url.length - 1] == '/') {
      url = url.substring(0, url.length - 1);
    }
    final params = platform.webviewParams;
    final environment = params is PlatformInAppWebViewWidgetCreationParams
        ? params.webViewEnvironment
        : null;
    final cookieManager = CookieManager.instance(
      webViewEnvironment: environment == null
          ? null
          : WebViewEnvironment.fromPlatform(platform: environment),
    );
    final cookies = await cookieManager.getCookies(
      url: WebUri(url),
      webViewController: this,
    );
    var res = <io.Cookie>[];
    for (var cookie in cookies) {
      var c = io.Cookie(cookie.name, cookie.value);
      c.domain = cookie.domain;
      res.add(c);
    }
    return res;
  }

  Future<String?> getUA() async {
    var res = await evaluateJavascript(source: "navigator.userAgent");
    if (res is String) {
      if (res[0] == "'" || res[0] == "\"") {
        res = res.substring(1, res.length - 1);
      }
    }
    return res is String ? res : null;
  }
}

class AppWebview extends StatefulWidget {
  const AppWebview({
    required this.initialUrl,
    this.initialHeaders,
    this.onTitleChange,
    this.onNavigation,
    this.singlePage = false,
    this.onStarted,
    this.onLoadStop,
    super.key,
  });

  final String initialUrl;

  final Map<String, String>? initialHeaders;

  final void Function(String title, InAppWebViewController controller)?
  onTitleChange;

  final bool Function(String url, InAppWebViewController controller)?
  onNavigation;

  final void Function(InAppWebViewController controller)? onStarted;

  final void Function(InAppWebViewController controller)? onLoadStop;

  final bool singlePage;

  @override
  State<AppWebview> createState() => _AppWebviewState();
}

ProxyRule _webviewProxyRule(String proxy) {
  final url = proxy.contains('://') ? proxy : 'http://$proxy';
  if (App.isAndroid || App.isOhos) return ProxyRule(url: url);

  // WebView2 receives the endpoint on its command line. Keep credentials separate.
  try {
    final uri = Uri.parse(url);
    final schemes = App.isWindows
        ? const {'http', 'https', 'socks4', 'socks5'}
        : const {'http', 'https', 'socks5'};
    if (!schemes.contains(uri.scheme) ||
        !RegExp(r'^[a-zA-Z0-9_.:-]+$').hasMatch(uri.host) ||
        RegExp(r':0*/?$').hasMatch(url) ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535)) ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException();
    }
    final endpoint = uri.replace(userInfo: '', path: '').toString();
    if (App.isWindows) return ProxyRule(url: endpoint);

    // The Apple plugin assumes port 80 whenever the URL omits a port.
    final port = uri.scheme == 'socks5' ? 1080 : uri.port;
    final address = uri.hasPort ? endpoint : '$endpoint:$port';
    if (uri.userInfo.isEmpty) return ProxyRule(url: address);
    final parts = uri.userInfo.split(':');
    return ProxyRule(
      url: address,
      username: Uri.decodeComponent(parts.first),
      password: Uri.decodeComponent(parts.skip(1).join(':')),
    );
  } on FormatException {
    throw 'Invalid proxy address'.tl;
  }
}

class _AppWebviewState extends State<AppWebview> {
  InAppWebViewController? controller;

  String title = "Webview";

  double _progress = 0;

  // WebView2 shares a browser process and its startup options per data folder.
  static final _windowsBrowsers = <_AppWebviewState>{};
  static const _exitTimeout = Duration(seconds: 5);
  late final _browserExited = Completer<void>();
  late final String? _browserArguments;
  WebViewEnvironment? _environment;
  late final future = _createWebviewEnvironment();

  Future<void> _createWebviewEnvironment() async {
    final proxy = appdata.settings['proxy'].toString().trim();
    final rule = proxy == 'system' || proxy == 'direct'
        ? null
        : _webviewProxyRule(proxy);
    if (App.isWindows) {
      return _openWindowsWebview(switch (proxy) {
        'system' => null,
        'direct' => '--no-proxy-server',
        _ => '--proxy-server=${rule!.url}',
      });
    }

    final apple = App.isIOS || App.isMacOS;
    if (App.isAndroid || App.isOhos) {
      final available = await WebViewFeature.isFeatureSupported(
        WebViewFeature.PROXY_OVERRIDE,
      );
      if (!available) {
        if (rule != null) {
          throw 'This system does not support manual WebView proxies'.tl;
        }
        return;
      }
    } else if (!apple) {
      return;
    }

    final controller = ProxyController.instance();
    try {
      await controller.clearProxyOverride();
      if (rule != null) {
        await controller.setProxyOverride(
          settings: ProxySettings(proxyRules: [rule]),
        );
      } else if (proxy == 'direct' && !apple) {
        await controller.setProxyOverride(
          settings: ProxySettings(directs: ['*']),
        );
      }
    } on MissingPluginException {
      // The proxy channel is only registered on iOS 17+ and macOS 14+.
      if (!apple) rethrow;
      if (rule != null) {
        throw 'This system does not support manual WebView proxies'.tl;
      }
    }
  }

  Future<void> _openWindowsWebview(String? arguments) async {
    _browserArguments = arguments;
    while (_windowsBrowsers.isNotEmpty) {
      final previous = _windowsBrowsers.first;
      // Wait for the last window to flush its cookies even if the proxy is unchanged.
      if (previous._browserArguments == arguments &&
          _windowsBrowsers.any((page) => page.mounted)) {
        break;
      }
      await previous._browserExited.future.timeout(
        _exitTimeout,
        onTimeout: () => throw 'Close other web pages and try again'.tl,
      );
      if (!mounted) return;
    }
    _windowsBrowsers.add(this);
    try {
      final env = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(
          userDataFolder: "${App.dataPath}\\webview",
          additionalBrowserArguments: arguments,
        ),
      );
      if (!mounted) {
        await env.dispose();
        return;
      }
      _environment = env;
      env.onBrowserProcessExited = (_) => _releaseWindowsBrowser();
    } finally {
      if (_environment == null) _releaseWindowsBrowser();
    }
  }

  void _releaseWindowsBrowser() {
    if (_windowsBrowsers.remove(this)) _browserExited.complete();
  }

  @override
  void dispose() {
    final env = _environment;
    if (env != null) {
      _browserExited.future
          .timeout(_exitTimeout, onTimeout: _releaseWindowsBrowser)
          .then((_) => env.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final actions = [
      Tooltip(
        message: "More",
        child: IconButton(
          icon: const Icon(Icons.more_horiz),
          onPressed: controller == null
              ? null
              : () {
                  showMenuX(
                    context,
                    Offset(context.width, context.padding.top),
                    [
                      MenuEntry(
                        icon: Icons.open_in_browser,
                        text: "Open in browser".tl,
                        onClick: () async => launchUrlString(
                          (await controller?.getUrl())!.toString(),
                        ),
                      ),
                      MenuEntry(
                        icon: Icons.copy,
                        text: "Copy link".tl,
                        onClick: () async => Clipboard.setData(
                          ClipboardData(
                            text: (await controller?.getUrl())!.toString(),
                          ),
                        ),
                      ),
                      MenuEntry(
                        icon: Icons.refresh,
                        text: "Reload".tl,
                        onClick: () => controller?.reload(),
                      ),
                    ],
                  );
                },
        ),
      ),
    ];

    final body = FutureBuilder<void>(
      future: future,
      builder: (context, e) {
        if (e.error != null) {
          return Center(child: Text("${'Error'.tl}: ${e.error}"));
        }
        return Stack(
          children: [
            if (e.connectionState == ConnectionState.done)
              Positioned.fill(
                child: createWebviewWithEnvironment(_environment),
              ),
            if (_progress < 1.0)
              const Positioned.fill(
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        );
      },
    );

    return Scaffold(
      appBar: Appbar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: actions,
      ),
      body: body,
    );
  }

  Widget createWebviewWithEnvironment(WebViewEnvironment? e) {
    return InAppWebView(
      webViewEnvironment: e,
      initialSettings: InAppWebViewSettings(isInspectable: kDebugMode),
      initialUrlRequest: URLRequest(
        url: WebUri(widget.initialUrl),
        headers: widget.initialHeaders,
      ),
      onTitleChanged: (c, t) {
        if (mounted) {
          setState(() {
            title = t ?? "Webview";
          });
        }
        widget.onTitleChange?.call(title, controller!);
      },
      shouldOverrideUrlLoading: (c, r) async {
        var res =
            widget.onNavigation?.call(r.request.url?.toString() ?? "", c) ??
            false;
        if (res) {
          return NavigationActionPolicy.CANCEL;
        } else {
          return NavigationActionPolicy.ALLOW;
        }
      },
      onWebViewCreated: (c) {
        if (!mounted) return;
        setState(() => controller = c);
        widget.onStarted?.call(c);
      },
      onLoadStop: (c, r) {
        widget.onLoadStop?.call(c);
      },
      onProgressChanged: (c, p) {
        if (mounted) {
          setState(() {
            _progress = p / 100;
          });
        }
      },
    );
  }
}

class DesktopWebview {
  static Future<bool> isAvailable() => WebviewWindow.isWebviewAvailable();

  final String initialUrl;

  final void Function(String title, DesktopWebview controller)? onTitleChange;

  final void Function(String url, DesktopWebview webview)? onNavigation;

  final void Function(DesktopWebview controller)? onStarted;

  final void Function()? onClose;

  final String? userDataFolderWindows;

  DesktopWebview({
    required this.initialUrl,
    this.onTitleChange,
    this.onNavigation,
    this.onStarted,
    this.onClose,
    this.userDataFolderWindows,
  });

  Webview? _webview;

  String? _ua;

  String? title;

  void onMessage(String message) {
    var json = jsonDecode(message);
    if (json is Map) {
      if (json["id"] == "document_created") {
        title = json["data"]["title"];
        _ua = json["data"]["ua"];
        onTitleChange?.call(title!, this);
      }
    }
  }

  String? get userAgent => _ua;

  Timer? timer;

  void _runTimer() {
    timer ??= Timer.periodic(const Duration(seconds: 2), (t) async {
      const js = '''
        function collect() {
          if(document.readyState === 'loading') {
            return '';
          }
          let data = {
            id: "document_created",
            data: {
              title: document.title,
              url: location.href,
              ua: navigator.userAgent
            }
          };
          return data;
        }
        collect();
      ''';
      if (_webview != null) {
        onMessage(await evaluateJavascript(js) ?? '');
      }
    });
  }

  void open() async {
    _webview = await WebviewWindow.create(
      configuration: CreateConfiguration(
        useWindowPositionAndSize: true,
        userDataFolderWindows:
            userDataFolderWindows ?? "${App.dataPath}\\webview",
        title: "webview",
        proxy: await getProxy(),
      ),
    );
    _webview!.addOnWebMessageReceivedCallback(onMessage);
    _webview!.setOnNavigation((s) {
      s = s.substring(1, s.length - 1);
      return onNavigation?.call(s, this);
    });
    _webview!.launch(initialUrl, triggerOnUrlRequestEvent: false);
    _runTimer();
    _webview!.onClose.then((value) {
      _webview = null;
      timer?.cancel();
      timer = null;
      onClose?.call();
    });
    Future.delayed(const Duration(milliseconds: 200), () {
      onStarted?.call(this);
    });
  }

  Future<String?> evaluateJavascript(String source) {
    return _webview!.evaluateJavaScript(source);
  }

  Future<Map<String, String>> getCookies(String url) async {
    var allCookies = await _webview!.getAllCookies();
    var res = <String, String>{};
    for (var c in allCookies) {
      if (_cookieMatch(url, c.domain)) {
        res[_removeCode0(c.name)] = _removeCode0(c.value);
      }
    }
    return res;
  }

  String _removeCode0(String s) {
    var codeUints = List<int>.from(s.codeUnits);
    codeUints.removeWhere((e) => e == 0);
    return String.fromCharCodes(codeUints);
  }

  bool _cookieMatch(String url, String domain) {
    domain = _removeCode0(domain);
    var host = Uri.parse(url).host;
    var acceptedHost = _getAcceptedDomains(host);
    return acceptedHost.contains(domain.removeAllBlank);
  }

  List<String> _getAcceptedDomains(String host) {
    var acceptedDomains = <String>[host];
    var hostParts = host.split(".");
    for (var i = 0; i < hostParts.length - 1; i++) {
      acceptedDomains.add(".${hostParts.sublist(i).join(".")}");
    }
    return acceptedDomains;
  }

  void close() {
    _webview?.close();
    _webview = null;
  }
}
