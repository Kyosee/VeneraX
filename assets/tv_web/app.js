(function () {
  'use strict';

  const MESSAGES = {
    'zh-CN': {
      pageTitle: 'VeneraX TV 局域网配置',
      subtitle: '纯本地局域网直连 · 不经过任何外网服务器',
      pinGateTitle: '输入电视屏幕上的 6 位配对码',
      pinGateDesc: '手动输入局域网地址时需校验电视上的 6 位配对码以完成连接。',
      pinUnlock: '验证连接',
      tabWebdav: 'WebDAV 同步',
      tabLibrary: 'WebDAV 书库',
      tabReading: '阅读偏好',
      tabBackup: '本地备份',
      currentSyncStatus: '当前电视同步状态',
      syncNow: '立即同步',
      webdavCardTitle: '配置 WebDAV 数据同步',
      wdUrl: 'WebDAV 地址（支持 https:// 或局域网 http://）',
      httpHint: '提示：当前为 HTTP 明文地址，仅建议在可信家庭局域网 NAS 中使用。',
      username: '账号',
      password: '密码',
      syncMode: '同步策略',
      modeDataSaver: '省流同步（推荐，启动与退出时自动同步）',
      modeManual: '仅手动同步',
      modeRealtime: '实时自动同步',
      syncAfterSave: '电视确认保存后立即拉取云端书架',
      testConnection: '测试连接',
      sendToTv: '发送到电视确认',
      qrImportTitle: '从手机版 VeneraX 配置二维码导入',
      qrImportDesc: '选择手机版 VeneraX 导出的配置二维码图片，或粘贴内容并输入 6 位 PIN，由电视本地离线解密。',
      qrChooseImage: '选择配置二维码图片',
      qrRawText: '或粘贴 venera://sync 内容',
      qrPin: '配置二维码 6 位 PIN',
      qrDecrypt: '电视端离线解密并填入',
      existingLibraries: '已配置的 WebDAV 漫画库',
      addLibraryTitle: '添加 WebDAV 漫画库',
      libName: '书库名称（可选）',
      libUrl: 'WebDAV 服务地址（支持 http:// 与 https://）',
      libRoot: '漫画根目录路径（留空则为根目录 /）',
      addToTv: '发送到电视添加',
      readingCardTitle: '电视阅读与显示偏好',
      readerMode: '阅读方向',
      rmLtr: '单页 · 从左到右',
      rmRtl: '单页 · 从右到左（日漫）',
      rmStrip: '条漫 · 从上到下连续阅读',
      rmContLtr: '连续 · 从左到右',
      rmContRtl: '连续 · 从右到左',
      tvLayout: '电视画面模式',
      layoutFitPage: '单页适应屏幕高度',
      layoutDouble: '双页拼页（适合 16:9 宽屏看日漫）',
      layoutFitWidth: '适应屏幕宽度（上下键滚动）',
      autoInterval: '自动翻页间隔（1–20 秒）',
      preloadPages: '预加载页数',
      preload0: '0 页（极低内存）',
      preload1: '1 页（推荐）',
      preload2: '2 页（流畅）',
      tvTheme: '电视外观主题',
      themeDark: '深色影院（推荐）',
      themeLight: '浅色',
      themeSystem: '跟随系统',
      backupCardTitle: '局域网上传本地备份恢复',
      backupDesc: '选择 .venera / .picadata 备份文件，通过局域网传给电视并在电视确认后恢复收藏、历史、图源和设置。',
      chooseBackupFile: '选择备份文件（最大 64 MB）',
      uploadRestore: '上传并在电视确认恢复',
      footerNote: '所有数据仅在当前家庭局域网内直传电视，网页不保存密码，且每次写入均需在电视屏幕上按确认键生效。',
      notConfigured: '尚未配置 WebDAV 同步',
      configuredPrefix: '已配置：',
      noLibraries: '尚未添加 WebDAV 漫画库',
      deleteBtn: '删除',
      waitingTv: '已发送，请在电视屏幕上核对并按确认键…',
      savedOk: '电视已确认并保存配置！',
      savedSyncing: '电视已保存配置，正在从云端下载最新数据…',
      rejected: '电视端取消了本次请求。',
      testOk: '连接成功',
      testFail: '连接失败：',
      syncStarted: '同步已完成！',
      syncFailed: '同步失败：',
      syncDownloaded: '电视已从云端下载最新数据。',
      syncUploaded: '已上传电视上的改动。',
      syncUpToDate: '电视上的数据已是最新。',
      syncServerEmpty: '服务器上还没有备份。',
      syncStillRunning: '电视仍在同步，可在电视上查看结果。',
      invalidUrl: '请输入有效的 http:// 或 https:// WebDAV 地址（不要在地址中包含账号密码）。',
      wrongPin: '配对码或 PIN 不正确，请核对电视屏幕。',
      pinRotated: '错误次数过多，电视已换了新的配对码。请等 30 秒后输入电视上的新配对码。',
      pinLocked: '尝试过于频繁，请等 {s} 秒后再输入电视上的配对码。',
      qrNeedInput: '请先填入二维码内容和 6 位 PIN。',
      qrWrongPin: 'PIN 不正确或二维码已被改动，请核对生成二维码的设备上显示的 6 位 PIN。',
      qrUnsupported: '这个二维码需要更新版本的应用，请先升级电视端。',
      qrInvalid: '不是同步配置二维码，或二维码已损坏。',
      qrScanFailed: '未在图片中识别到有效二维码，可尝试粘贴文本。',
      qrImported: '已由电视本地解密并填入！密码安全暂存在电视内存，直接点发送即可。',
      passStagedPlaceholder: '已从二维码解密（留空保持不变）',
      networkError: '无法连接电视。请确认手机和电视在同一 Wi-Fi，且电视仍停留在配对页。',
      busyError: '电视正在等待另一个确认弹窗，请先在电视上处理。',
      chooseFile: '请先选择 .venera 或 .picadata 备份文件。',
      fileTooLarge: '备份文件超过 64 MB，请改用 WebDAV 恢复。',
      uploading: '正在通过局域网上传，请在电视上确认恢复…',
      backupRestored: '电视已确认并完成备份恢复！',
      connectedTo: '局域网直连：',
    },
    'zh-TW': {
      pageTitle: 'VeneraX TV 區域網路設定',
      subtitle: '純本地區域網路直連 · 不經過任何外網伺服器',
      pinGateTitle: '輸入電視螢幕上的 6 位配對碼',
      pinGateDesc: '手動輸入區域網路位址時需驗證電視上的 6 位配對碼。',
      pinUnlock: '驗證連線',
      tabWebdav: 'WebDAV 同步',
      tabLibrary: 'WebDAV 書庫',
      tabReading: '閱讀偏好',
      tabBackup: '本地備份',
      currentSyncStatus: '目前電視同步狀態',
      syncNow: '立即同步',
      webdavCardTitle: '設定 WebDAV 資料同步',
      wdUrl: 'WebDAV 位址（支援 https:// 或區域網路 http://）',
      httpHint: '提示：目前為 HTTP 明文位址，僅建議於可信家庭區域網路 NAS 使用。',
      username: '帳號',
      password: '密碼',
      syncMode: '同步策略',
      modeDataSaver: '省流同步（推薦，啟動與退出時自動同步）',
      modeManual: '僅手動同步',
      modeRealtime: '即時自動同步',
      syncAfterSave: '電視確認儲存後立即拉取雲端書架',
      testConnection: '測試連線',
      sendToTv: '傳送到電視確認',
      qrImportTitle: '從手機版 VeneraX 設定 QR 碼匯入',
      qrImportDesc: '選擇手機版匯出的設定 QR 碼圖片，或貼上內容並輸入 6 位 PIN，由電視本地離線解密。',
      qrChooseImage: '選擇設定 QR 碼圖片',
      qrRawText: '或貼上 venera://sync 內容',
      qrPin: '設定 QR 碼 6 位 PIN',
      qrDecrypt: '電視端離線解密並填入',
      existingLibraries: '已設定的 WebDAV 漫畫庫',
      addLibraryTitle: '新增 WebDAV 漫畫庫',
      libName: '書庫名稱（可選）',
      libUrl: 'WebDAV 服務位址（支援 http:// 與 https://）',
      libRoot: '漫畫根目錄路徑（留空則為 /）',
      addToTv: '傳送到電視新增',
      readingCardTitle: '電視閱讀與顯示偏好',
      readerMode: '閱讀方向',
      rmLtr: '單頁 · 由左至右',
      rmRtl: '單頁 · 由右至左（日漫）',
      rmStrip: '條漫 · 由上至下連續閱讀',
      rmContLtr: '連續 · 由左至右',
      rmContRtl: '連續 · 由右至左',
      tvLayout: '電視畫面模式',
      layoutFitPage: '單頁適應螢幕高度',
      layoutDouble: '雙頁拼頁（適合 16:9 寬螢幕日漫）',
      layoutFitWidth: '適應螢幕寬度（上下鍵捲動）',
      autoInterval: '自動翻頁間隔（1–20 秒）',
      preloadPages: '預載頁數',
      preload0: '0 頁（極低記憶體）',
      preload1: '1 頁（推薦）',
      preload2: '2 頁（流暢）',
      tvTheme: '電視外觀主題',
      themeDark: '深色影院（推薦）',
      themeLight: '淺色',
      themeSystem: '跟隨系統',
      backupCardTitle: '區域網路上傳本地備份還原',
      backupDesc: '選擇 .venera / .picadata 備份檔，經區域網路傳給電視並於電視確認後還原。',
      chooseBackupFile: '選擇備份檔案（最大 64 MB）',
      uploadRestore: '上傳並在電視確認還原',
      footerNote: '所有資料僅於區域網路內直傳電視，網頁不儲存密碼，每次寫入均需在電視確認生效。',
      notConfigured: '尚未設定 WebDAV 同步',
      configuredPrefix: '已設定：',
      noLibraries: '尚未新增 WebDAV 漫畫庫',
      deleteBtn: '刪除',
      waitingTv: '已傳送，請在電視螢幕上核對並按確認鍵…',
      savedOk: '電視已確認並儲存設定！',
      savedSyncing: '電視已儲存設定，正在從雲端下載最新資料…',
      rejected: '電視端取消了本次請求。',
      testOk: '連線成功',
      testFail: '連線失敗：',
      syncStarted: '同步已完成！',
      syncFailed: '同步失敗：',
      syncDownloaded: '電視已從雲端下載最新資料。',
      syncUploaded: '已上傳電視上的變更。',
      syncUpToDate: '電視上的資料已是最新。',
      syncServerEmpty: '伺服器上還沒有備份。',
      syncStillRunning: '電視仍在同步，可在電視上查看結果。',
      invalidUrl: '請輸入有效的 http:// 或 https:// WebDAV 位址。',
      wrongPin: '配對碼或 PIN 不正確，請核對電視螢幕。',
      pinRotated: '錯誤次數過多，電視已換了新的配對碼。請等 30 秒後輸入電視上的新配對碼。',
      pinLocked: '嘗試過於頻繁，請等 {s} 秒後再輸入電視上的配對碼。',
      qrNeedInput: '請先填入 QR 碼內容和 6 位 PIN。',
      qrWrongPin: 'PIN 不正確或 QR 碼已被改動，請核對產生 QR 碼的裝置上顯示的 6 位 PIN。',
      qrUnsupported: '這個 QR 碼需要較新版本的應用程式，請先更新電視端。',
      qrInvalid: '不是同步設定 QR 碼，或 QR 碼已損壞。',
      qrScanFailed: '未在圖片中辨識到有效 QR 碼，可改為貼上文字。',
      qrImported: '已由電視本地解密並填入！密碼安全暫存於電視記憶體，直接點傳送即可。',
      passStagedPlaceholder: '已從 QR 碼解密（留空保持不變）',
      networkError: '無法連線電視，請確認同一 Wi-Fi 且電視仍在配對頁。',
      busyError: '電視正在等待另一個確認視窗，請先在電視上處理。',
      chooseFile: '請先選擇 .venera 或 .picadata 備份檔案。',
      fileTooLarge: '備份檔案超過 64 MB，請改用 WebDAV 還原。',
      uploading: '正在透過區域網路上傳，請在電視上確認還原…',
      backupRestored: '電視已確認並完成備份還原！',
      connectedTo: '區域網路直連：',
    },
    en: {
      pageTitle: 'VeneraX TV LAN Setup',
      subtitle: 'Direct local network connection · No external server',
      pinGateTitle: 'Enter the 6-digit PIN shown on your TV',
      pinGateDesc: 'Manual LAN address access requires the 6-digit PIN displayed on TV.',
      pinUnlock: 'Connect',
      tabWebdav: 'WebDAV Sync',
      tabLibrary: 'Libraries',
      tabReading: 'Reading',
      tabBackup: 'Backup',
      currentSyncStatus: 'TV WebDAV sync status',
      syncNow: 'Sync now',
      webdavCardTitle: 'Configure WebDAV data sync',
      wdUrl: 'WebDAV URL (supports https:// and LAN http://)',
      httpHint: 'Note: Plain HTTP should only be used for trusted local NAS servers.',
      username: 'Username',
      password: 'Password',
      syncMode: 'Sync strategy',
      modeDataSaver: 'Data saver (recommended)',
      modeManual: 'Manual only',
      modeRealtime: 'Realtime auto-sync',
      syncAfterSave: 'Pull cloud backup right after TV confirms',
      testConnection: 'Test connection',
      sendToTv: 'Send to TV',
      qrImportTitle: 'Import from mobile VeneraX config QR',
      qrImportDesc: 'Select a screenshot of your mobile WebDAV config QR or paste its text and 6-digit PIN. Decrypted offline on TV.',
      qrChooseImage: 'Choose QR image',
      qrRawText: 'Or paste venera://sync URI',
      qrPin: '6-digit config QR PIN',
      qrDecrypt: 'Decrypt on TV & fill form',
      existingLibraries: 'Configured WebDAV comic libraries',
      addLibraryTitle: 'Add WebDAV comic library',
      libName: 'Display name (optional)',
      libUrl: 'WebDAV server URL (http:// or https://)',
      libRoot: 'Comic root folder (leave empty for /)',
      addToTv: 'Send to TV',
      readingCardTitle: 'TV reading & appearance preferences',
      readerMode: 'Reading direction',
      rmLtr: 'Paged · Left to right',
      rmRtl: 'Paged · Right to left (Manga)',
      rmStrip: 'Continuous · Top to bottom',
      rmContLtr: 'Continuous · Left to right',
      rmContRtl: 'Continuous · Right to left',
      tvLayout: 'TV screen layout',
      layoutFitPage: 'Single page (fit height)',
      layoutDouble: 'Double-page spread (16:9 widescreen)',
      layoutFitWidth: 'Fit width (vertical scroll)',
      autoInterval: 'Auto page interval (1–20s)',
      preloadPages: 'Preload pages',
      preload0: '0 pages (low memory)',
      preload1: '1 page (recommended)',
      preload2: '2 pages (smooth)',
      tvTheme: 'TV theme',
      themeDark: 'Dark cinema (recommended)',
      themeLight: 'Light',
      themeSystem: 'Follow system',
      backupCardTitle: 'Upload local backup over LAN',
      backupDesc: 'Choose a .venera or .picadata backup file to transfer directly to TV and restore after TV confirmation.',
      chooseBackupFile: 'Choose backup file (max 64 MB)',
      uploadRestore: 'Upload & restore on TV',
      footerNote: 'All traffic stays inside your local network. Passwords are never saved in the browser and every change requires TV confirmation.',
      notConfigured: 'WebDAV sync is not configured yet',
      configuredPrefix: 'Configured: ',
      noLibraries: 'No WebDAV comic libraries configured',
      deleteBtn: 'Remove',
      waitingTv: 'Sent! Check your TV screen and press Confirm…',
      savedOk: 'Confirmed and saved on TV!',
      savedSyncing: 'Saved on TV. Downloading the latest data from the cloud…',
      rejected: 'Request was declined on TV.',
      testOk: 'Connection succeeded',
      testFail: 'Connection failed: ',
      syncStarted: 'Sync completed!',
      syncFailed: 'Sync failed: ',
      syncDownloaded: 'The TV downloaded the latest data from the cloud.',
      syncUploaded: 'Uploaded the changes made on the TV.',
      syncUpToDate: 'The TV is already up to date.',
      syncServerEmpty: 'The server has no backups yet.',
      syncStillRunning: 'The TV is still syncing. Check the result on the TV.',
      invalidUrl: 'Enter a valid http:// or https:// WebDAV URL without embedded credentials.',
      wrongPin: 'Incorrect PIN. Check the TV screen.',
      pinRotated: 'Too many wrong attempts. The TV now shows a new PIN; wait 30 seconds, then enter it.',
      pinLocked: 'Too many attempts. Wait {s} seconds, then enter the PIN shown on the TV.',
      qrNeedInput: 'Fill in the QR code text and the 6-digit PIN first.',
      qrWrongPin: 'Wrong PIN, or the QR code was altered. Check the 6-digit PIN on the device that made the QR code.',
      qrUnsupported: 'This QR code needs a newer app version. Update the TV app first.',
      qrInvalid: 'Not a sync config QR code, or the QR code is damaged.',
      qrScanFailed: 'No valid QR code found in image. Try pasting the text instead.',
      qrImported: 'Decrypted on TV! Password stays safely in TV memory; tap Send to apply.',
      passStagedPlaceholder: 'Decrypted on TV (leave blank to keep)',
      networkError: 'Cannot reach TV. Make sure both devices are on the same Wi-Fi and the TV pairing screen is open.',
      busyError: 'TV is waiting on another confirmation dialog. Handle it on TV first.',
      chooseFile: 'Choose a .venera or .picadata backup file first.',
      fileTooLarge: 'The backup is larger than 64 MB. Restore it through WebDAV instead.',
      uploading: 'Uploading over LAN… confirm restore on TV.',
      backupRestored: 'Backup restored on TV!',
      connectedTo: 'Local LAN: ',
    },
  };

  let lang = navigator.language && navigator.language.startsWith('zh')
    ? (/(TW|HK|Hant)/i.test(navigator.language) ? 'zh-TW' : 'zh-CN')
    : 'en';
  let token = '';
  let stagedImportId = '';
  let tvAddress = location.origin;

  const $ = (id) => document.getElementById(id);
  const t = (key) => (MESSAGES[lang] && MESSAGES[lang][key]) || MESSAGES.en[key] || key;

  function applyTranslations() {
    document.documentElement.lang = lang;
    document.title = t('pageTitle');
    document.querySelectorAll('[data-i18n]').forEach((el) => {
      el.textContent = t(el.dataset.i18n);
    });
    $('tv-address-pill').textContent = t('connectedTo') + tvAddress;
    if (stagedImportId) {
      $('wd-pass').placeholder = t('passStagedPlaceholder');
    }
  }

  function showBanner(text, kind) {
    const el = $('banner');
    el.textContent = text;
    el.className = 'banner ' + (kind || 'info');
    el.hidden = false;
  }

  function setInline(elId, text, ok) {
    const el = $(elId);
    el.textContent = text;
    el.className = 'inline-msg ' + (ok ? 'ok' : 'err');
    el.hidden = false;
  }

  async function api(path, options) {
    const opts = options || {};
    const headers = Object.assign({}, opts.headers || {});
    if (token) headers['X-TV-Token'] = token;
    if (opts.json !== undefined) {
      headers['Content-Type'] = 'application/json';
      opts.body = JSON.stringify(opts.json);
    }
    const res = await fetch(path, {
      method: opts.method || 'GET',
      headers,
      body: opts.body,
      cache: 'no-store',
      credentials: 'omit',
    });
    const data = await res.json().catch(() => ({}));
    return { status: res.status, ok: res.ok, data };
  }

  function isValidWebdavUrl(raw) {
    try {
      const u = new URL(raw.trim());
      return (u.protocol === 'http:' || u.protocol === 'https:') &&
        !!u.hostname && !u.username && !u.password && !u.hash;
    } catch (_) {
      return false;
    }
  }

  function updateHttpHint() {
    const raw = $('wd-url').value.trim().toLowerCase();
    $('wd-http-hint').hidden = !raw.startsWith('http://');
  }

  function renderState(state) {
    if (!state) return;
    const wd = state.webdav || {};
    const syncText = $('sync-status-text');
    const syncBtn = $('btn-sync-now');
    if (wd.configured) {
      syncText.textContent = t('configuredPrefix') + wd.url + (wd.user ? ' (' + wd.user + ')' : '');
      syncBtn.hidden = false;
      if (!$('wd-url').value) $('wd-url').value = wd.url || '';
      if (!$('wd-user').value) $('wd-user').value = wd.user || '';
      if (wd.syncMode) $('wd-mode').value = wd.syncMode;
      updateHttpHint();
    } else {
      syncText.textContent = t('notConfigured');
      syncBtn.hidden = true;
    }

    const listEl = $('library-list');
    listEl.innerHTML = '';
    const libs = Array.isArray(state.libraries) ? state.libraries : [];
    if (!libs.length) {
      const empty = document.createElement('p');
      empty.className = 'muted';
      empty.textContent = t('noLibraries');
      listEl.appendChild(empty);
    } else {
      libs.forEach((lib) => {
        const row = document.createElement('div');
        row.className = 'lib-item';
        const meta = document.createElement('div');
        meta.className = 'lib-meta';
        const title = document.createElement('div');
        title.className = 'lib-title';
        title.textContent = lib.name || lib.url;
        const sub = document.createElement('div');
        sub.className = 'lib-sub';
        sub.textContent = (lib.url || '') + (lib.root ? ' · ' + lib.root : '');
        meta.append(title, sub);
        row.appendChild(meta);
        if (!lib.inherited && lib.id) {
          const del = document.createElement('button');
          del.type = 'button';
          del.className = 'btn danger';
          del.textContent = t('deleteBtn');
          del.addEventListener('click', () => deleteLibrary(lib.id));
          row.appendChild(del);
        }
        listEl.appendChild(row);
      });
    }

    const rd = state.reading || {};
    if (rd.readerMode) $('rd-mode').value = rd.readerMode;
    if (rd.tvLayoutMode) $('rd-layout').value = rd.tvLayoutMode;
    if (rd.autoPageTurningInterval) $('rd-interval').value = String(rd.autoPageTurningInterval);
    if (rd.tvPreloadCount !== undefined) $('rd-preload').value = String(rd.tvPreloadCount);
    if (rd.themeMode) $('rd-theme').value = rd.themeMode;
  }

  async function refreshState() {
    try {
      const res = await api('/api/state');
      if (res.status === 401) {
        token = '';
        $('workspace').hidden = true;
        $('pin-gate').hidden = false;
        return false;
      }
      if (!res.ok) return false;
      $('pin-gate').hidden = true;
      $('workspace').hidden = false;
      renderState(res.data);
      return true;
    } catch (_) {
      showBanner(t('networkError'), 'err');
      return false;
    }
  }

  function syncOutcomeText(outcome) {
    switch (outcome) {
      case 'downloaded': return t('syncDownloaded');
      case 'uploaded': return t('syncUploaded');
      case 'upToDate': return t('syncUpToDate');
      case 'serverEmpty': return t('syncServerEmpty');
      default: return t('syncStarted');
    }
  }

  // Bumped by every new sync request so an older follow stops writing the banner.
  let syncFollow = 0;

  // Polls the TV until the sync it started after saving ends.
  async function followTvSync() {
    const gen = ++syncFollow;
    const deadline = Date.now() + 3 * 60 * 1000;
    while (Date.now() < deadline) {
      await new Promise((resolve) => setTimeout(resolve, 1500));
      if (gen !== syncFollow) return;
      let res;
      try {
        res = await api('/api/state');
      } catch (_) {
        break;
      }
      if (gen !== syncFollow) return;
      if (!res.ok) break;
      const wd = (res.data && res.data.webdav) || {};
      if (wd.syncState === 'failed') {
        renderState(res.data);
        return showBanner(t('syncFailed') + (wd.lastError || ''), 'err');
      }
      if (wd.syncState && wd.syncState !== 'running') {
        renderState(res.data);
        return showBanner(syncOutcomeText(wd.syncState), 'ok');
      }
    }
    if (gen === syncFollow) showBanner(t('syncStillRunning'), 'info');
  }

  async function deleteLibrary(id) {
    showBanner(t('waitingTv'), 'info');
    try {
      const res = await api('/api/settings/apply', {
        method: 'POST',
        json: { deleteLibraryId: id },
      });
      if (res.status === 409) return showBanner(t('busyError'), 'err');
      if (res.ok && res.data.accepted) {
        showBanner(t('savedOk'), 'ok');
        await refreshState();
      } else {
        showBanner(t('rejected'), 'err');
      }
    } catch (_) {
      showBanner(t('networkError'), 'err');
    }
  }

  // Tab switching
  document.querySelectorAll('.tab').forEach((btn) => {
    btn.addEventListener('click', () => {
      const name = btn.dataset.tab;
      document.querySelectorAll('.tab').forEach((b) => {
        const active = b.dataset.tab === name;
        b.classList.toggle('active', active);
        b.setAttribute('aria-selected', String(active));
      });
      document.querySelectorAll('.panel').forEach((p) => {
        p.hidden = p.dataset.panel !== name;
      });
    });
  });

  // Password visibility toggles
  document.querySelectorAll('.toggle-pass').forEach((btn) => {
    btn.addEventListener('click', () => {
      const input = $(btn.dataset.target);
      if (!input) return;
      input.type = input.type === 'password' ? 'text' : 'password';
    });
  });

  $('lang-select').value = lang;
  $('lang-select').addEventListener('change', (e) => {
    lang = e.target.value;
    applyTranslations();
  });

  $('wd-url').addEventListener('input', updateHttpHint);
  $('wd-pass').addEventListener('input', () => {
    if ($('wd-pass').value) stagedImportId = '';
  });

  // PIN unlock
  $('pin-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const pin = $('pin-input').value.trim();
    try {
      const res = await api('/api/auth', { method: 'POST', json: { pin } });
      if (res.ok && res.data.token) {
        token = res.data.token;
        $('pin-input').value = '';
        $('banner').hidden = true;
        await refreshState();
      } else if (res.data.error === 'pin_rotated') {
        $('pin-input').value = '';
        showBanner(t('pinRotated'), 'err');
      } else if (res.data.error === 'pin_locked') {
        const wait = Number(res.data.retryAfterSeconds) || 30;
        showBanner(t('pinLocked').replace('{s}', String(wait)), 'err');
      } else {
        showBanner(t('wrongPin'), 'err');
      }
    } catch (_) {
      showBanner(t('networkError'), 'err');
    }
  });

  // WebDAV test
  $('btn-wd-test').addEventListener('click', async () => {
    const url = $('wd-url').value.trim();
    const user = $('wd-user').value.trim();
    const pass = $('wd-pass').value;
    if (!isValidWebdavUrl(url)) {
      return setInline('wd-test-result', t('invalidUrl'), false);
    }
    const btn = $('btn-wd-test');
    btn.disabled = true;
    try {
      const res = await api('/api/webdav/test', {
        method: 'POST',
        json: { url, user, pass, webdavImportId: stagedImportId || undefined },
      });
      if (res.ok && res.data.ok) {
        const ms = res.data.latencyMs ? ' (' + res.data.latencyMs + 'ms)' : '';
        setInline('wd-test-result', t('testOk') + ms, true);
      } else {
        setInline('wd-test-result', t('testFail') + (res.data.message || res.data.error || ''), false);
      }
    } catch (_) {
      setInline('wd-test-result', t('networkError'), false);
    } finally {
      btn.disabled = false;
    }
  });

  // WebDAV save
  $('webdav-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const url = $('wd-url').value.trim();
    const user = $('wd-user').value.trim();
    const pass = $('wd-pass').value;
    if (!isValidWebdavUrl(url)) {
      return showBanner(t('invalidUrl'), 'err');
    }
    const btn = $('btn-wd-send');
    btn.disabled = true;
    showBanner(t('waitingTv'), 'info');
    try {
      const res = await api('/api/settings/apply', {
        method: 'POST',
        json: {
          webdavImportId: stagedImportId || undefined,
          webdav: {
            url,
            user,
            pass,
            syncMode: $('wd-mode').value,
            autoSyncNow: $('wd-sync-after').checked,
          },
        },
      });
      if (res.status === 409) return showBanner(t('busyError'), 'err');
      if (res.ok && res.data.accepted) {
        stagedImportId = '';
        $('wd-pass').value = '';
        $('wd-pass').placeholder = '';
        syncFollow++;
        if (res.data.syncStarted) {
          showBanner(t('savedSyncing'), 'info');
        } else {
          showBanner(t('savedOk'), 'ok');
        }
        await refreshState();
        if (res.data.syncStarted) followTvSync();
      } else {
        showBanner(t('rejected'), 'err');
      }
    } catch (_) {
      showBanner(t('networkError'), 'err');
    } finally {
      btn.disabled = false;
    }
  });

  // Sync now button
  $('btn-sync-now').addEventListener('click', async () => {
    const btn = $('btn-sync-now');
    btn.disabled = true;
    syncFollow++;
    try {
      const res = await api('/api/webdav/sync-now', { method: 'POST', json: {} });
      if (res.ok && res.data.ok) {
        showBanner(syncOutcomeText(res.data.outcome), 'ok');
        await refreshState();
      } else {
        showBanner(t('syncFailed') + (res.data.message || ''), 'err');
      }
    } catch (_) {
      showBanner(t('networkError'), 'err');
    } finally {
      btn.disabled = false;
    }
  });

  // QR image decoding (offline using jsQR)
  $('qr-file').addEventListener('change', async (e) => {
    const file = e.target.files && e.target.files[0];
    if (!file) return;
    try {
      const img = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => {
          const i = new Image();
          i.onload = () => resolve(i);
          i.onerror = reject;
          i.src = reader.result;
        };
        reader.onerror = reject;
        reader.readAsDataURL(file);
      });
      const scale = Math.min(1, 1600 / Math.max(img.width, img.height));
      const canvas = document.createElement('canvas');
      canvas.width = Math.max(1, Math.round(img.width * scale));
      canvas.height = Math.max(1, Math.round(img.height * scale));
      const ctx = canvas.getContext('2d', { willReadFrequently: true });
      ctx.fillStyle = '#ffffff';
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
      const pixels = ctx.getImageData(0, 0, canvas.width, canvas.height);
      const decoded = window.jsQR && window.jsQR(pixels.data, pixels.width, pixels.height);
      canvas.width = canvas.height = 0;
      if (!decoded || !decoded.data) {
        showBanner(t('qrScanFailed'), 'err');
        return;
      }
      $('qr-raw').value = decoded.data;
    } catch (_) {
      showBanner(t('qrScanFailed'), 'err');
    }
  });

  // Decrypt venera://sync on TV
  $('btn-qr-import').addEventListener('click', async () => {
    const raw = $('qr-raw').value.trim();
    const pin = $('qr-pin').value.trim();
    if (!raw || !/^\d{6}$/.test(pin)) {
      return showBanner(t('qrNeedInput'), 'err');
    }
    const btn = $('btn-qr-import');
    btn.disabled = true;
    try {
      const res = await api('/api/import-sync-qr', {
        method: 'POST',
        json: { raw, pin },
      });
      if (res.ok && res.data.ok) {
        stagedImportId = res.data.importId || '';
        const p = res.data.preview || {};
        $('wd-url').value = p.url || '';
        $('wd-user').value = p.user || '';
        // Same mapping as a phone scan: the QR only carries a boolean.
        $('wd-mode').value = p.autoSync ? 'realtime' : 'manual';
        $('wd-pass').value = '';
        $('wd-pass').placeholder = t('passStagedPlaceholder');
        $('qr-raw').value = '';
        $('qr-pin').value = '';
        $('qr-file').value = '';
        updateHttpHint();
        showBanner(t('qrImported'), 'ok');
      } else if (res.status === 401) {
        await refreshState();
      } else {
        const code = res.data.error;
        showBanner(t(code === 'wrong_pin' ? 'qrWrongPin'
          : code === 'unsupported_version' ? 'qrUnsupported' : 'qrInvalid'), 'err');
      }
    } catch (_) {
      showBanner(t('networkError'), 'err');
    } finally {
      btn.disabled = false;
    }
  });

  // WebDAV library test
  $('btn-lib-test').addEventListener('click', async () => {
    const url = $('lib-url').value.trim();
    const user = $('lib-user').value.trim();
    const pass = $('lib-pass').value;
    const root = $('lib-root').value.trim();
    if (!isValidWebdavUrl(url)) {
      return setInline('lib-test-result', t('invalidUrl'), false);
    }
    const btn = $('btn-lib-test');
    btn.disabled = true;
    try {
      const res = await api('/api/webdav/test', {
        method: 'POST',
        json: { url, user, pass, root: root || '/' },
      });
      if (res.ok && res.data.ok) {
        const ms = res.data.latencyMs ? ' (' + res.data.latencyMs + 'ms)' : '';
        setInline('lib-test-result', t('testOk') + ms, true);
      } else {
        setInline('lib-test-result', t('testFail') + (res.data.message || res.data.error || ''), false);
      }
    } catch (_) {
      setInline('lib-test-result', t('networkError'), false);
    } finally {
      btn.disabled = false;
    }
  });

  // Add WebDAV library
  $('library-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const url = $('lib-url').value.trim();
    if (!isValidWebdavUrl(url)) return showBanner(t('invalidUrl'), 'err');
    const btn = $('btn-lib-send');
    btn.disabled = true;
    showBanner(t('waitingTv'), 'info');
    try {
      const res = await api('/api/settings/apply', {
        method: 'POST',
        json: {
          library: {
            name: $('lib-name').value.trim(),
            url,
            user: $('lib-user').value.trim(),
            pass: $('lib-pass').value,
            root: $('lib-root').value.trim(),
          },
        },
      });
      if (res.status === 409) return showBanner(t('busyError'), 'err');
      if (res.ok && res.data.accepted) {
        $('library-form').reset();
        $('lib-test-result').hidden = true;
        showBanner(t('savedOk'), 'ok');
        await refreshState();
      } else {
        showBanner(t('rejected'), 'err');
      }
    } catch (_) {
      showBanner(t('networkError'), 'err');
    } finally {
      btn.disabled = false;
    }
  });

  // Reading preferences submit
  $('reading-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const btn = $('btn-rd-send');
    btn.disabled = true;
    showBanner(t('waitingTv'), 'info');
    try {
      const res = await api('/api/settings/apply', {
        method: 'POST',
        json: {
          reading: {
            readerMode: $('rd-mode').value,
            tvLayoutMode: $('rd-layout').value,
            autoPageTurningInterval: Number($('rd-interval').value),
            tvPreloadCount: Number($('rd-preload').value),
            themeMode: $('rd-theme').value,
          },
        },
      });
      if (res.status === 409) return showBanner(t('busyError'), 'err');
      if (res.ok && res.data.accepted) {
        showBanner(t('savedOk'), 'ok');
        await refreshState();
      } else {
        showBanner(t('rejected'), 'err');
      }
    } catch (_) {
      showBanner(t('networkError'), 'err');
    } finally {
      btn.disabled = false;
    }
  });

  // Backup upload
  $('backup-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const file = $('backup-file').files && $('backup-file').files[0];
    if (!file) return showBanner(t('chooseFile'), 'err');
    // Same limit as the TV's upload handler.
    if (file.size > 64 * 1024 * 1024) return showBanner(t('fileTooLarge'), 'err');
    const btn = $('btn-backup-upload');
    btn.disabled = true;
    showBanner(t('uploading'), 'info');
    try {
      const res = await api('/api/backup/upload', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/octet-stream',
          'X-File-Name': encodeURIComponent(file.name),
        },
        body: file,
      });
      if (res.status === 409) return showBanner(t('busyError'), 'err');
      if (res.status === 413) return showBanner(t('fileTooLarge'), 'err');
      if (res.ok && res.data.accepted) {
        $('backup-file').value = '';
        showBanner(t('backupRestored'), 'ok');
        await refreshState();
      } else {
        showBanner(res.data.message || t('rejected'), 'err');
      }
    } catch (_) {
      showBanner(t('networkError'), 'err');
    } finally {
      btn.disabled = false;
    }
  });

  // Bootstrap
  (async function init() {
    const params = new URLSearchParams(location.search);
    const urlToken = params.get('t');
    if (urlToken) {
      token = urlToken;
      try {
        history.replaceState(null, '', '/');
      } catch (_) {}
    }
    try {
      const info = await api('/api/info');
      if (info.ok && info.data.address) {
        tvAddress = info.data.address;
      }
      // Follow the language picked on the TV; 'system' keeps the browser's.
      const tvLang = info.ok ? String(info.data.language || '') : '';
      const pageLang = tvLang.startsWith('en') ? 'en' : tvLang;
      if (MESSAGES[pageLang]) {
        lang = pageLang;
        $('lang-select').value = lang;
      }
      if (info.ok && info.data.backupUploadSupported === false) {
        const backupTab = document.querySelector('[data-tab="backup"]');
        if (backupTab) backupTab.hidden = true;
      }
    } catch (_) {}
    applyTranslations();
    if (token) {
      const ok = await refreshState();
      if (!ok) {
        $('pin-gate').hidden = false;
      }
    } else {
      $('pin-gate').hidden = false;
    }
  })();
})();
