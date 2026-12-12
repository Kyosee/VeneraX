// Only repository configuration selects a parent. The model can suggest a topic.
function translationLayout(text, category, suggested) {
  const translation = /翻[译譯]|[译譯][文图圖]|[简簡]繁|繁[简簡]|繁[转轉][简簡]|[简簡][转轉]繁|\btranslat\w+|ocr|文字[识識][别別]|图片翻译|圖片翻譯/i;
  const artwork = /嵌字|消字|[擦抹清消][除掉]原[文字]|[原文]字[擦消抹]除|typesetting|lettering|text removal|inpaint/i;
  const bubble = /[气氣]泡|旁白|原[文字]|[译譯]文|对白|對白|dialogue|captions?|speech (?:bubble|balloon)|original text/i;
  const placement = /排版|重排|[竖豎縱横橫]排|直排|串[行列框]|[错錯]位|重[叠疊]|[挤擠]在|覆盖|覆蓋|遮[挡擋盖蓋]|[涂塗]抹|[残殘]留|字[号號体體距]|[换換断斷]行|漏[字行列]|[错錯][字行列]|混排|[标標][点點]|[识識][别別].{0,8}(?:不到|[错錯漏]|不全)|[溢超跑]出|放不下/;
  const english = /\b(?:layout|reflow|vertical|horizontal|overlap\w*|clipp\w*|fonts?|spacing|misalign\w*|misread\w*|cropped|truncated|overflow\w*|punctuation|line breaks?|wrap\w*|miss(?:ed|ing|es) (?:characters?|words?|lines?|text))\b/i;
  const unrelated = /[导導]出|\bexport\w*|翻[译譯][库庫]|[设設]置[页頁]|translation (?:library|settings)|[菜選][单單]|按钮|按鈕|快捷[键鍵]|帮助.{0,6}缺少翻译|模型.{0,8}下[载載]|下[载載].{0,8}模型|download.{0,12}model|model.{0,12}download/i;
  if (unrelated.test(text.split('\n')[0]) || /帮助.{0,6}缺少翻译|缺少.{0,6}界面翻译/.test(text)) return false;
  const visual = placement.test(text) || english.test(text);
  if (visual && bubble.test(text)) return true;
  if (unrelated.test(text) || /\b(?:api|tokens?|webdav|timeout|http\s*\d{3})\b|接口|超[时時]|[备備]份|同步/i.test(text)) return false;
  const context = translation.test(text) || translation.test(category);
  if (artwork.test(text) || (context && visual)) return true;
  return suggested && (context || bubble.test(text)) && /[字行列框图圖]|[译譯]文|text|balloon|bubble|panel|drawn/i.test(text);
}

export const trackers = [{
  number: 412,
  topic: 'translation-layout',
  matches: translationLayout,
  describe(title) {
    if (/消字|消除|涂抹|塗抹|残留|殘留|遮盖|遮蓋|eras|inpaint|removal/i.test(title)) return '消字与画面保护 / Text removal and artwork';
    if (/繁|简体|簡體|traditional|simplified/i.test(title)) return '简繁转换排版 / Chinese script conversion';
    if (/竖排|豎排|縱排|直排|vertical/i.test(title)) return '竖排文字 / Vertical lettering';
    if (/OCR|识别|識別|漏字|recognition/i.test(title)) return '文字识别与漏字 / OCR and missed text';
    if (/重排|reflow/i.test(title)) return '译文重排 / Translation reflow';
    return '漫画翻译排版与嵌字 / Comic translation layout and lettering';
  },
  // The maintainer identified #191 as a duplicate in a comment.
  duplicates: [191],
  summaries: {
    401: '复杂标题、旁白与相邻竖列 / Titles, captions and adjacent vertical columns',
    392: '气泡内繁简混排、字体不一 / Mixed Chinese scripts and fonts in one bubble',
    382: '复用旧译文重新排版 / Reflow saved translations',
    388: '竖排方向、列序与标点 / Vertical text, reading order and punctuation',
    365: '原字残留与画面受损 / Leftover lettering and damaged artwork',
    156: '原文涂抹范围过大 / Oversized patches over original text',
    191: '译文与原字重叠、部分文字漏识别 / Overlapping lettering and missed text',
    182: '按文本框形状消字的建议 / Request to erase text along the bubble contour',
  },
}];

export const isTracker = number => trackers.some(t => t.number === number);
