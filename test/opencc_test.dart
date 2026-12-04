import 'package:flutter_test/flutter_test.dart';
import 'package:venera/utils/opencc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await OpenCC.init();
  });

  // hasChineseSimplified once contained a debug-leftover guard that returned
  // false for every input except the literal probe string, silently disabling
  // simplified→traditional matching in the favorites search.
  test('detects simplified Chinese for arbitrary simplified text', () {
    expect(OpenCC.hasChineseSimplified('监狱'), isTrue);
    expect(OpenCC.hasChineseSimplified('监禁'), isTrue);
    expect(OpenCC.hasChineseSimplified('hello'), isFalse);
  });

  test('detects traditional Chinese', () {
    expect(OpenCC.hasChineseTraditional('監獄'), isTrue);
    expect(OpenCC.hasChineseTraditional('hello'), isFalse);
  });

  test('converts between simplified and traditional', () {
    expect(OpenCC.simplifiedToTraditional('监狱'), '監獄');
    expect(OpenCC.traditionalToSimplified('監獄'), '监狱');
  });

  test('uses dedicated Traditional mappings and longest phrases', () {
    expect(OpenCC.traditionalToSimplified('開門，為什麼頭髮在裡面？'), '开门，为什么头发在里面？');
    expect(OpenCC.traditionalToSimplified('乾隆年間，乾乾淨淨。'), '乾隆年间，干干净净。');
    expect(OpenCC.traditionalToSimplified('一目瞭然，反覆回覆，情有獨鍾'), '一目了然，反复回复，情有独钟');
    expect(
      OpenCC.traditionalToSimplified('14個小時\n月薪9萬日元🙂'),
      '14个小时\n月薪9万日元🙂',
    );
    expect(OpenCC.traditionalToSimplified('𠌥'), '𠆿');
  });
}
