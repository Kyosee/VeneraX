import {parsePairing, seal, receipt, validateWebdav, decodeSyncCode} from './pairing.mjs';
import './vendor/jsQR.js';

const element = id => document.getElementById(id);
const messages = {
  'zh-CN': {
    stepConnect: '连接', stepConfigure: '配置', stepConfirm: '电视确认', connectionStatus: '配对状态', importOptions: '从已有配置导入', advancedImport: '图片与手动导入',
    title: '把设置送到电视', intro: '手机输入，电视确认。两台设备请连接同一局域网。', language: '语言',
    webdav: '发送 WebDAV 配置', url: 'WebDAV 地址（HTTPS）', username: '账号', password: '密码', scanCamera: '扫描配置二维码', qrFile: '读取二维码图片', qrText: '或粘贴二维码内容', qrPin: '配置二维码的 6 位 PIN', importQr: '读取已有配置', stopCamera: '关闭相机',
    reading: '发送阅读偏好', readerMode: '阅读方式', interval: '自动翻页间隔（秒）', send: '加密发送到电视', clear: '清空输入',
    safety: '配置仅在此页面内存中处理，加密后直达电视。网页不保存账号密码；发送后仍需在电视确认。请不要分享配对二维码或截图。',
    support: '推荐用最新版 Chrome 或 Edge，并允许访问局域网。不支持的浏览器不会转为明文发送。配置二维码可由手机版 WebDAV 设置导出，需输入其 PIN。',
    ready: '已读取配对码，请在两分钟内发送。', waiting: '请在电视上核对并选择接受。', saved: '电视已确认保存。可以关闭此页。', rejected: '电视拒绝了请求。检查电视后可重新发送。',
    invalidCode: '配对码无效或不支持，请重新扫描电视上的二维码。', tooLarge: '配置内容过长。', invalidReceipt: '无法验证电视回执，请检查电视结果后重新配对。', invalidWebdav: '请完整填写 WebDAV 地址与账号。', httpsRequired: 'WebDAV 地址必须使用 HTTPS，且不能把账号密码放在地址里。', wrongPin: 'PIN 不正确，或二维码已损坏。',
    secureRequired: '请从电视二维码打开官方 HTTPS 页面。此环境不能安全发送设置。', failed: '无法连接电视。请允许局域网访问，检查同一网络及配对码是否过期。发送结果请以电视为准。', choose: '请至少选择一项要发送的设置。', scanUnavailable: '浏览器不支持扫码。请用系统扫码工具读取配置码，再粘贴内容；也可直接填写。', scanFailed: '未识别到有效二维码。', cameraDenied: '无法使用相机，请选择二维码图片或粘贴内容。', imported: '配置已在本机解密，请检查后发送。', expired: '配对时间已到，请重新扫描电视二维码。', cleared: '输入已清空。', invalidInterval: '翻页间隔应为 1 到 20 秒。', ltr: '从左到右', rtl: '从右到左', scroll: '从上到下连续阅读', device: '电视地址：',
  },
  'zh-TW': {
    stepConnect: '連線', stepConfigure: '設定', stepConfirm: '電視確認', connectionStatus: '配對狀態', importOptions: '從已有設定匯入', advancedImport: '圖片與手動匯入',
    title: '把設定傳送到電視', intro: '手機輸入，電視確認。兩台裝置請連線至同一區域網路。', language: '語言',
    webdav: '傳送 WebDAV 設定', url: 'WebDAV 位址（HTTPS）', username: '帳號', password: '密碼', scanCamera: '掃描設定 QR 碼', qrFile: '讀取 QR 碼圖片', qrText: '或貼上 QR 碼內容', qrPin: '設定 QR 碼的 6 位 PIN', importQr: '讀取已有設定', stopCamera: '關閉相機',
    reading: '傳送閱讀偏好', readerMode: '閱讀方式', interval: '自動翻頁間隔（秒）', send: '加密傳送到電視', clear: '清空輸入',
    safety: '設定僅於此頁記憶體中處理，加密後直達電視。網頁不儲存帳號密碼；傳送後仍需在電視確認。請勿分享配對 QR 碼或截圖。',
    support: '建議使用最新版 Chrome 或 Edge，並允許存取區域網路。不支援的瀏覽器不會改為明文傳送。設定 QR 碼可由手機版 WebDAV 設定匯出，需輸入其 PIN。',
    ready: '已讀取配對碼，請於兩分鐘內傳送。', waiting: '請在電視上核對並選擇接受。', saved: '電視已確認儲存。可以關閉此頁。', rejected: '電視拒絕了請求。檢查電視後可重新傳送。',
    invalidCode: '配對碼無效或不支援，請重新掃描電視上的 QR 碼。', tooLarge: '設定內容過長。', invalidReceipt: '無法驗證電視回執，請檢查電視結果後重新配對。', invalidWebdav: '請完整填寫 WebDAV 位址與帳號。', httpsRequired: 'WebDAV 位址必須使用 HTTPS，且不能將帳號密碼放在位址裡。', wrongPin: 'PIN 不正確，或 QR 碼已損壞。',
    secureRequired: '請從電視 QR 碼開啟官方 HTTPS 頁面。此環境無法安全傳送設定。', failed: '無法連線電視。請允許區域網路存取，檢查相同網路及配對碼是否過期。傳送結果請以電視為準。', choose: '請至少選擇一項要傳送的設定。', scanUnavailable: '瀏覽器不支援掃碼。請使用系統掃碼工具讀取設定碼再貼上內容，或直接填寫。', scanFailed: '未辨識到有效 QR 碼。', cameraDenied: '無法使用相機，請選擇 QR 碼圖片或貼上內容。', imported: '設定已於本機解密，請檢查後傳送。', expired: '配對時間已到，請重新掃描電視 QR 碼。', cleared: '輸入已清空。', invalidInterval: '翻頁間隔應為 1 到 20 秒。', ltr: '從左到右', rtl: '從右到左', scroll: '從上到下連續閱讀', device: '電視位址：',
  },
  en: {
    stepConnect: 'Connect', stepConfigure: 'Configure', stepConfirm: 'Confirm on TV', connectionStatus: 'Pairing status', importOptions: 'Import existing settings', advancedImport: 'Image and manual import',
    title: 'Send settings to your TV', intro: 'Type on your phone, confirm on your TV. Connect both devices to the same local network.', language: 'Language',
    webdav: 'Send WebDAV configuration', url: 'WebDAV URL (HTTPS)', username: 'Username', password: 'Password', scanCamera: 'Scan a configuration QR', qrFile: 'Read a QR image', qrText: 'Or paste the QR contents', qrPin: 'Configuration QR six-digit PIN', importQr: 'Read existing configuration', stopCamera: 'Stop camera',
    reading: 'Send reading preferences', readerMode: 'Reading mode', interval: 'Automatic page interval (seconds)', send: 'Send encrypted settings', clear: 'Clear inputs',
    safety: 'Settings stay in page memory and travel encrypted directly to your TV. This page does not save credentials. Confirm each transfer on the TV. Do not share the pairing QR or screenshots.',
    support: 'Use current Chrome or Edge and allow local network access. Unsupported browsers will not fall back to plaintext. Export a configuration QR from the mobile WebDAV settings and enter its PIN to import it here.',
    ready: 'Pairing code loaded. Send within two minutes.', waiting: 'Check the request and choose Accept on your TV.', saved: 'The TV confirmed saving. You can close this page.', rejected: 'The TV rejected this request. Check the TV before retrying.',
    invalidCode: 'Invalid or unsupported pairing code. Scan a new code from the TV.', tooLarge: 'Configuration is too large.', invalidReceipt: 'Cannot verify the TV receipt. Check the TV before pairing again.', invalidWebdav: 'Enter a valid WebDAV URL and account.', httpsRequired: 'WebDAV requires HTTPS. Do not include credentials in the URL.', wrongPin: 'Incorrect PIN or damaged configuration QR.',
    secureRequired: 'Open the official HTTPS page from your TV QR. This environment cannot send settings securely.', failed: 'Cannot reach the TV. Allow local network access and check the network and code expiry. Check the TV for the actual result.', choose: 'Choose at least one setting to send.', scanUnavailable: 'This browser cannot scan QR codes. Paste the contents from a system scanner or type the configuration.', scanFailed: 'No valid QR code found.', cameraDenied: 'Camera unavailable. Choose a QR image or paste its contents.', imported: 'Configuration decrypted on this device. Review it before sending.', expired: 'Pairing time elapsed. Scan a new code from the TV.', cleared: 'Inputs cleared.', invalidInterval: 'Page interval must be between 1 and 20 seconds.', ltr: 'Left to right', rtl: 'Right to left', scroll: 'Continuous top to bottom', device: 'TV address: ',
  },
};

let language = navigator.language.startsWith('zh') ? (/(TW|HK|Hant)/i.test(navigator.language) ? 'zh-TW' : 'zh-CN') : 'en';
let statusKey = 'ready';
let pairing;
let liveCamera;
let scanning = false;
let inFlight = false;
let controller;
let importedConfig;
let retired = false;
let operation = 0;
let cameraOperation = 0;
const translate = key => messages[language][key] ?? messages.en[key] ?? key;
function status(key) { statusKey = key; element('status').textContent = translate(key); }
function render() {
  document.documentElement.lang = language;
  document.title = translate('title');
  for (const node of document.querySelectorAll('[data-i18n]')) node.textContent = translate(node.dataset.i18n);
  for (const option of element('reader-mode').options) option.textContent = translate({galleryLeftToRight: 'ltr', galleryRightToLeft: 'rtl', continuousTopToBottom: 'scroll'}[option.value]);
  element('device').textContent = pairing ? translate('device') + pairing.address : '';
  status(statusKey);
}
function stopCamera() {
  cameraOperation++;
  scanning = false;
  liveCamera?.getTracks().forEach(track => track.stop());
  liveCamera = undefined;
  element('camera').srcObject = null;
  element('camera').hidden = true;
  element('stop-camera').hidden = true;
}
function clearInputs() {
  operation++;
  element('settings-form').reset();
  element('webdav-fields').hidden = true;
  importedConfig = undefined;
  stopCamera();
}

element('language').value = language;
element('language').addEventListener('change', event => { language = event.target.value; render(); });
element('include-webdav').addEventListener('change', event => { element('webdav-fields').hidden = !event.target.checked; });
element('clear').addEventListener('click', () => { clearInputs(); status('cleared'); });
element('stop-camera').addEventListener('click', stopCamera);
element('import-qr').addEventListener('click', async () => {
  const current = ++operation;
  try {
    const config = await decodeSyncCode(element('qr-text').value, element('qr-pin').value);
    if (current !== operation || retired) return;
    importedConfig = config;
    element('url').value = config.url;
    element('username').value = config.user;
    element('password').value = config.pass;
    element('qr-text').value = '';
    element('qr-pin').value = '';
    element('qr-file').value = '';
    status('imported');
  } catch (error) { if (current === operation && !retired) status(messages.en[error.message] ? error.message : 'wrongPin'); }
});
async function detector() {
  if ('BarcodeDetector' in globalThis && (await BarcodeDetector.getSupportedFormats()).includes('qr_code')) {
    return new BarcodeDetector({formats: ['qr_code']});
  }
  return {async detect(source) {
    const width = source.videoWidth || source.width;
    const height = source.videoHeight || source.height;
    if (!width || !height) return [];
    const scale = Math.min(1, 1600 / Math.max(width, height));
    const canvas = document.createElement('canvas');
    canvas.width = Math.max(1, Math.round(width * scale));
    canvas.height = Math.max(1, Math.round(height * scale));
    const context = canvas.getContext('2d', {willReadFrequently: true});
    context.fillStyle = '#ffffff';
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(source, 0, 0, canvas.width, canvas.height);
    const pixels = context.getImageData(0, 0, canvas.width, canvas.height);
    const result = globalThis.jsQR(pixels.data, pixels.width, pixels.height);
    canvas.width = canvas.height = 0;
    return result ? [{rawValue: result.data}] : [];
  }};
}
element('qr-file').addEventListener('change', async event => {
  const current = ++operation;
  let bitmap;
  try {
    const file = event.target.files[0];
    if (!file) return;
    if (file.size > 8 * 1024 * 1024) throw new Error('tooLarge');
    const scanner = await detector();
    bitmap = await createImageBitmap(file);
    const codes = await scanner.detect(bitmap);
    if (current !== operation || retired) return;
    if (!codes.length) throw new Error('scanFailed');
    element('qr-text').value = codes[0].rawValue;
  } catch (error) { if (current === operation && !retired) status(messages.en[error.message] ? error.message : 'scanFailed'); }
  finally { bitmap?.close(); }
});
element('scan-camera').addEventListener('click', async () => {
  stopCamera();
  const current = cameraOperation;
  try {
    const scanner = await detector();
    if (retired || current !== cameraOperation) return;
    const stream = await navigator.mediaDevices.getUserMedia({video: {facingMode: 'environment'}, audio: false});
    if (retired || current !== cameraOperation) { stream.getTracks().forEach(track => track.stop()); return; }
    liveCamera = stream;
    const video = element('camera');
    video.srcObject = liveCamera;
    video.hidden = false;
    element('stop-camera').hidden = false;
    await video.play();
    if (retired || current !== cameraOperation) return;
    scanning = true;
    while (scanning) {
      const codes = await scanner.detect(video);
      if (retired || current !== cameraOperation) return;
      if (codes.length) { element('qr-text').value = codes[0].rawValue; stopCamera(); break; }
      await new Promise(resolve => setTimeout(resolve, 250));
    }
  } catch (error) { if (current === cameraOperation && !retired) { stopCamera(); status(messages.en[error.message] ? error.message : 'cameraDenied'); } }
});

element('settings-form').addEventListener('submit', async event => {
  event.preventDefault();
  if (!pairing || inFlight || retired) return;
  try {
    const settings = {};
    if (element('include-webdav').checked) settings.webdav = validateWebdav({
      url: element('url').value.trim(), user: element('username').value, pass: element('password').value,
      autoSync: importedConfig?.autoSync ?? false, disableSyncFields: importedConfig?.disableSyncFields ?? '',
    });
    if (element('include-reading').checked) {
      const interval = Number(element('interval').value);
      if (!Number.isInteger(interval) || interval < 1 || interval > 20) throw new Error('invalidInterval');
      settings.readerMode = element('reader-mode').value;
      settings.autoPageTurningInterval = interval;
    }
    if (!Object.keys(settings).length) throw new Error('choose');
    inFlight = true;
    element('controls').disabled = true;
    element('clear').disabled = true;
    stopCamera();
    const message = await seal(pairing, settings);
    if (retired) return;
    controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 120000);
    status('waiting');
    try {
      const response = await fetch(pairing.endpoint, {
        method: 'POST', headers: {'Content-Type': 'application/octet-stream'}, body: message.body,
        mode: 'cors', credentials: 'omit', redirect: 'error', cache: 'no-store', referrerPolicy: 'no-referrer',
        targetAddressSpace: 'local', signal: controller.signal,
      });
      if (!response.ok) throw new Error('failed');
      const reader = response.body.getReader();
      let chunks = new Uint8Array();
      try {
        while (true) {
          const chunk = await reader.read();
          if (chunk.done) break;
          if (chunks.length + chunk.value.length > 16384) throw new Error('invalidReceipt');
          const next = new Uint8Array(chunks.length + chunk.value.length);
          next.set(chunks); next.set(chunk.value, chunks.length); chunks = next;
        }
      } finally { await reader.cancel(); }
      if (await receipt(pairing, chunks, message.id)) {
        retired = true;
        clearInputs();
        pairing.key.fill(0);
        status('saved');
      } else status('rejected');
    } finally { clearTimeout(timeout); }
  } catch (error) { status(messages.en[error.message] ? error.message : 'failed'); }
  finally { inFlight = false; element('controls').disabled = retired || !pairing; element('clear').disabled = false; }
});

try {
  const raw = decodeURIComponent(location.hash.slice(1));
  history.replaceState(null, '', location.pathname);
  if (!isSecureContext || !crypto.subtle || window.top !== window.self) throw new Error('secureRequired');
  pairing = parsePairing(raw);
  element('controls').disabled = false;
  setTimeout(() => {
    if (retired) return;
    retired = true;
    controller?.abort();
    clearInputs();
    pairing.key.fill(0);
    element('controls').disabled = true;
    status('expired');
  }, 120000);
} catch (error) { statusKey = messages.en[error.message] ? error.message : 'invalidCode'; }
render();
window.addEventListener('pagehide', () => { controller?.abort(); stopCamera(); clearInputs(); pairing?.key.fill(0); retired = true; });
document.addEventListener('visibilitychange', () => { if (document.hidden) stopCamera(); });
