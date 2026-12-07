import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);

  testWidgets('service failures are readable and retry still works', (
    tester,
  ) async {
    appdata.settings['language'] = 'zh-CN';
    var retries = 0;
    for (final message in [
      'Invalid Status Code: 500',
      'Invalid Status Code 502',
      'DioException: response has a status code of 503',
      'Error: Invalid Status Code: 504',
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: NetworkError(message: message, retry: () => retries++),
        ),
      );
      expect(find.text('请求的服务暂时无法处理，请稍后重试'), findsOneWidget);
      expect(find.text(message), findsNothing);
      await tester.tap(find.text('重试'));
    }
    expect(retries, 4);
  });

  testWidgets('specific source messages and verification remain available', (
    tester,
  ) async {
    appdata.settings['language'] = 'en-US';
    for (final message in [
      'Login expired',
      'Invalid Status Code: 401',
      'Invalid Status Code: 404',
      'This chapter is unavailable',
    ]) {
      await tester.pumpWidget(
        MaterialApp(home: NetworkError(message: message)),
      );
      expect(find.text(message), findsOneWidget);
    }
    await tester.pumpWidget(
      MaterialApp(
        home: NetworkError(
          message: 'CloudflareException: https://example.invalid/check',
          retry: () {},
        ),
      ),
    );
    expect(find.text('Cloudflare verification required'), findsOneWidget);
    expect(find.text('Verify'), findsOneWidget);
    expect(find.textContaining('https://'), findsNothing);
  });

  testWidgets('internal errors keep diagnostics out of the page', (
    tester,
  ) async {
    appdata.settings['language'] = 'zh-CN';
    await tester.pumpWidget(
      const MaterialApp(home: NetworkError(message: 'Invalid argument(s): 1')),
    );
    expect(find.text('页面显示出现问题，请返回后重试'), findsOneWidget);
    expect(find.textContaining('Invalid argument'), findsNothing);
    final details = FlutterErrorDetails(
      exception: ArgumentError(1),
      stack: StackTrace.fromString('diagnostic-stack'),
    );
    await tester.pumpWidget(MaterialApp(home: buildAppErrorWidget(details)));
    expect(find.text('页面显示出现问题，请返回后重试'), findsOneWidget);
    expect(Log.logs.last.content, contains('Invalid argument(s): 1'));
    expect(Log.logs.last.content, contains('diagnostic-stack'));
  });

  test('error categories have translations for every supported language', () {
    for (final language in ['zh_CN', 'zh_TW']) {
      for (final key in [
        'No images were returned for this chapter',
        'The service is temporarily unable to process the request. Please try again later.',
        'The page could not be displayed. Please go back and try again.',
      ]) {
        expect(AppTranslation.translations[language]![key], isNotEmpty);
      }
    }
    expect(
      AppTranslation
          .translations['zh_CN']!['No images were returned for this chapter'],
      '本章暂未获取到图片',
    );
  });
}
