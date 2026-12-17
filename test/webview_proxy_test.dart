import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/webview.dart';
import 'package:venera/utils/translations.dart';

// Like Windows, this platform has environments but no WebViewFeature API.
class _Platform extends InAppWebViewPlatform {
  @override
  PlatformWebViewEnvironment createPlatformWebViewEnvironmentStatic() =>
      _Environment();

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _View(params);

  @override
  PlatformProxyController createPlatformProxyController(
    PlatformProxyControllerCreationParams params,
  ) => _Proxy.controller;
}

class _AndroidPlatform extends _Platform {
  @override
  PlatformWebViewFeature createPlatformWebViewFeatureStatic() => _Features();
}

class _Features extends PlatformWebViewFeature {
  _Features()
    : super.implementation(const PlatformWebViewFeatureCreationParams());

  @override
  Future<bool> isFeatureSupported(WebViewFeature feature) async =>
      feature == WebViewFeature.PROXY_OVERRIDE;
}

class _Proxy extends PlatformProxyController {
  _Proxy()
    : super.implementation(const PlatformProxyControllerCreationParams());

  static final controller = _Proxy();
  ProxySettings? settings;
  bool available = true;

  @override
  Future<void> clearProxyOverride() async {
    if (!available) throw MissingPluginException();
    settings = null;
  }

  @override
  Future<void> setProxyOverride({required ProxySettings settings}) async {
    this.settings = settings;
  }
}

class _Environment extends PlatformWebViewEnvironment {
  _Environment([WebViewEnvironmentSettings? settings])
    : super.implementation(
        PlatformWebViewEnvironmentCreationParams(settings: settings),
      );

  @override
  Future<PlatformWebViewEnvironment> create({
    WebViewEnvironmentSettings? settings,
  }) async => _Environment(settings);

  bool disposed = false;

  void exitBrowser() => onBrowserProcessExited!(
    BrowserProcessExitedDetail(kind: BrowserProcessExitKind.NORMAL),
  );

  @override
  Future<void> dispose() async => disposed = true;
}

class _View extends PlatformInAppWebViewWidget {
  _View(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox();

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      throw UnimplementedError();

  @override
  void dispose() {}
}

void main() {
  setUpAll(() {
    AppTranslation.translations = {'en_US': {}};
  });

  setUp(() {
    InAppWebViewPlatform.instance = _Platform();
    _Proxy.controller.available = true;
    _Proxy.controller.settings = null;
    final previousProxy = appdata.settings['proxy'];
    addTearDown(() => appdata.settings['proxy'] = previousProxy);
  });

  Future<void> open(WidgetTester tester, String proxy) async {
    appdata.settings['proxy'] = proxy;
    await tester.pumpWidget(
      const MaterialApp(
        home: AppWebview(initialUrl: 'https://example.org/login'),
      ),
    );
    await tester.pump();
  }

  _Environment environment(WidgetTester tester) {
    final view = tester.widget<InAppWebView>(find.byType(InAppWebView));
    return view.platform.params.webViewEnvironment! as _Environment;
  }

  testWidgets(
    'Windows passes the selected proxy to the login WebView2',
    (tester) async {
      for (final (proxy, expected) in [
        ('127.0.0.1:7890', '--proxy-server=http://127.0.0.1:7890'),
        ('system', null),
        ('direct', '--no-proxy-server'),
        (
          'user:password@127.0.0.1:7890',
          '--proxy-server=http://127.0.0.1:7890',
        ),
        (
          'http://user:password@proxy.example:8080',
          '--proxy-server=http://proxy.example:8080',
        ),
        ('socks5://[::1]:1080', '--proxy-server=socks5://[::1]:1080'),
      ]) {
        await open(tester, proxy);
        expect(find.textContaining('Error:'), findsNothing);
        final env = environment(tester);
        expect(env.settings!.additionalBrowserArguments, expected);
        expect(env.settings!.userDataFolder, '${App.dataPath}\\webview');
        await tester.pumpWidget(const SizedBox());
        env.exitBrowser();
        await tester.pump();
        expect(env.disposed, isTrue);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows waits for the last browser to release login data',
    (tester) async {
      await open(tester, '127.0.0.1:7890');
      var previous = environment(tester);
      for (final next in ['127.0.0.1:7890', 'system']) {
        await tester.pumpWidget(const SizedBox());
        await open(tester, next);
        expect(find.byType(InAppWebView), findsNothing);
        previous.exitBrowser();
        await tester.pump();
        expect(previous.disposed, isTrue);
        previous = environment(tester);
      }
      expect(previous.settings!.additionalBrowserArguments, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
      expect(previous.disposed, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows keeps open pages on their shared proxy',
    (tester) async {
      Future<void> showPages(int count) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Stack(
              children: [
                for (var i = 0; i < count; i++)
                  AppWebview(
                    key: ValueKey(i),
                    initialUrl: 'https://example.org/$i',
                  ),
              ],
            ),
          ),
        );
        await tester.pump();
      }

      appdata.settings['proxy'] = '127.0.0.1:7890';
      await showPages(2);
      final views = find.byType(InAppWebView);
      expect(views, findsNWidgets(2));
      final environments = tester
          .widgetList<InAppWebView>(views)
          .map((v) => v.platform.params.webViewEnvironment! as _Environment)
          .toList();
      appdata.settings['proxy'] = 'system';
      await showPages(3);
      await tester.pump(const Duration(seconds: 6));
      expect(find.textContaining('Close other web pages'), findsOneWidget);
      expect(views, findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
      for (final env in environments) {
        expect(env.disposed, isFalse);
        env.exitBrowser();
      }
      await tester.pump();
      expect(environments.every((env) => env.disposed), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'invalid proxy cannot add browser switches or expose credentials',
    (tester) async {
      for (final proxy in [
        'user:private@host:7890 --other-flag',
        'host:7890;direct://',
        'user:private@:7890',
        'proxy:65536',
        'proxy:-1',
        'proxy:00000',
        'proxy:9999999999999999999999999',
        'proxy:0',
        'socks5://proxy:0',
        'proxy:7890/path',
        'proxy.example --other-flag',
      ]) {
        await open(tester, proxy);
        expect(find.byType(InAppWebView), findsNothing);
        expect(find.textContaining('Invalid proxy address'), findsOneWidget);
        expect(find.textContaining('private'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'proxy overrides are cleared when switching back to system',
    (tester) async {
      if (App.isAndroid || App.isOhos) {
        InAppWebViewPlatform.instance = _AndroidPlatform();
      }
      await open(tester, '127.0.0.1:7890');
      expect(find.byType(InAppWebView), findsOneWidget);
      expect(
        _Proxy.controller.settings!.proxyRules.single.url,
        'http://127.0.0.1:7890',
      );
      await tester.pumpWidget(const SizedBox());
      await open(tester, 'system');
      expect(find.byType(InAppWebView), findsOneWidget);
      expect(_Proxy.controller.settings, isNull);
      await tester.pumpWidget(const SizedBox());
      await open(tester, 'direct');
      expect(find.byType(InAppWebView), findsOneWidget);
      if (App.isAndroid || App.isOhos) {
        expect(_Proxy.controller.settings?.directs, ['*']);
      } else {
        expect(_Proxy.controller.settings, isNull);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      ...TargetPlatform.values.where((p) => p.name == 'ohos'),
    }),
  );

  testWidgets(
    'Apple proxies retain ports and decode credentials separately',
    (tester) async {
      await open(tester, 'https://u%40ser:p%20w:a@proxy.example:443');
      final rule = _Proxy.controller.settings!.proxyRules.single;
      expect(rule.url, 'https://proxy.example:443');
      expect(rule.username, 'u@ser');
      expect(rule.password, 'p w:a');
      await tester.pumpWidget(const SizedBox());
      await open(tester, 'socks5://[::1]');
      expect(
        _Proxy.controller.settings!.proxyRules.single.url,
        'socks5://[::1]:1080',
      );
      await tester.pumpWidget(const SizedBox());
      await open(tester, 'https://user:private%FF@proxy.example');
      expect(find.byType(InAppWebView), findsNothing);
      expect(find.textContaining('Invalid proxy address'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.macOS}),
  );

  testWidgets(
    'older Apple systems do not silently bypass a manual proxy',
    (tester) async {
      _Proxy.controller.available = false;
      await open(tester, 'system');
      expect(find.byType(InAppWebView), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await open(tester, '127.0.0.1:7890');
      expect(find.byType(InAppWebView), findsNothing);
      expect(find.textContaining('does not support manual'), findsOneWidget);
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.macOS}),
  );
}
