part of 'settings_page.dart';

class AppSettings extends StatefulWidget {
  const AppSettings({
    super.key,
    this.deviceOnly = false,
    this.section,
    this.now = DateTime.now,
  });

  final bool deviceOnly;
  final String? section;
  final DateTime Function() now;

  @override
  State<AppSettings> createState() => _AppSettingsState();
}

class _AppSettingsState extends State<AppSettings> {
  Timer? _holidayMidnight;

  @override
  void initState() {
    super.initState();
    if (!widget.deviceOnly) _watchHolidayDismissal();
  }

  void _watchHolidayDismissal() {
    if (!_currentHolidayDismissed) return;
    final now = widget.now();
    final midnight = DateTime(now.year, now.month, now.day + 1);
    _holidayMidnight = Timer(midnight.difference(now), () {
      setState(_watchHolidayDismissal);
    });
  }

  @override
  void dispose() {
    _holidayMidnight?.cancel();
    super.dispose();
  }

  String _appLockTypeName(AppLockType type) {
    return switch (type) {
      AppLockType.biometric => "Biometric".tl,
      AppLockType.pin => "PIN".tl,
      AppLockType.password => "Password".tl,
      AppLockType.pattern => "Pattern".tl,
    };
  }

  Future<void> _openSection(String section) async {
    await context.to(
      () => AppSettings(
        deviceOnly: widget.deviceOnly,
        section: section,
        now: widget.now,
      ),
    );
    if (mounted) setState(() {});
  }

  bool get _currentHolidayDismissed {
    final current = holidayAt(widget.now());
    return current != null &&
        current.dismissalKey == appdata.settings['dismissedHoliday'];
  }

  Widget _holidayEffectsSetting() => ListenableBuilder(
    listenable: appdata.settings,
    builder: (context, _) => _SwitchSetting(
      title: 'Holiday effects'.tl,
      settingKey: 'holidayEffects',
      subtitle:
          appdata.settings['holidayEffects'] == true && _currentHolidayDismissed
          ? 'Hidden on this device for this holiday. Turn the switch off and back on to restore effects.'
                .tl
          : null,
      onToggleBeforeSave: (enabled) {
        if (enabled && _currentHolidayDismissed) {
          appdata.settings['dismissedHoliday'] = '';
        }
      },
    ),
  );

  Widget _themeSample(bool dark) {
    final ink = dark ? const Color(0xFFAAA5B7) : const Color(0xFFDAD6E4);
    return Container(
      height: 56,
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF24232A) : Colors.white,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: ink.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Container(width: 8, color: ink.withValues(alpha: 0.2)),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(height: 5, color: ink),
                  const SizedBox(height: 6),
                  Container(height: 9, color: ink.withValues(alpha: 0.3)),
                  const SizedBox(height: 4),
                  Container(height: 9, color: ink.withValues(alpha: 0.3)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _themeModes() {
    final colors = context.colorScheme;
    const modes = {'system': 'System', 'light': 'Light', 'dark': 'Dark'};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Theme Mode'.tl,
          style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 9),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final mode in modes.entries) ...[
                if (mode.key != modes.keys.first) const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    selected: appdata.settings['theme_mode'] == mode.key,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.all(10),
                        foregroundColor: colors.onSurface,
                        backgroundColor:
                            appdata.settings['theme_mode'] == mode.key
                            ? colors.primaryContainer.withValues(alpha: 0.4)
                            : colors.surfaceContainerLow,
                        side: BorderSide(
                          color: appdata.settings['theme_mode'] == mode.key
                              ? colors.primary
                              : colors.outlineVariant,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () {
                        setState(
                          () => appdata.settings['theme_mode'] = mode.key,
                        );
                        appdata.saveData();
                        App.forceRebuild();
                      },
                      child: Column(
                        children: [
                          ExcludeSemantics(
                            child: mode.key == 'system'
                                ? Row(
                                    children: [
                                      Expanded(child: _themeSample(false)),
                                      const SizedBox(width: 2),
                                      Expanded(child: _themeSample(true)),
                                    ],
                                  )
                                : _themeSample(mode.key == 'dark'),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            mode.value.tl,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final section =
        widget.section ??
        _settingsSectionForTitle(
          widget.deviceOnly ? 10 : 0,
          _SettingsJumpScope.targetOf(context),
        );
    return _SettingsPageView(
      title: widget.deviceOnly ? 'Privacy & device' : 'Appearance & layout',
      description: widget.deviceOnly
          ? 'App lock, background activity and device controls'
          : 'Make the app look and feel right for you',
      section: section,
      onOpenSection: _openSection,
      intro: widget.deviceOnly ? null : _themeModes(),
      sections: widget.deviceOnly
          ? _deviceSections()
          : [
              _SettingsSection(
                title: 'Appearance',
                common: true,
                icon: Icons.color_lens,
                children: [
                  SelectSetting(
                    title: "Theme Color".tl,
                    settingKey: "color",
                    optionTranslation: {
                      "system": "System".tl,
                      "red": "Red".tl,
                      "pink": "Pink".tl,
                      "purple": "Purple".tl,
                      "green": "Green".tl,
                      "orange": "Orange".tl,
                      "blue": "Blue".tl,
                    },
                    onChanged: () async {
                      await App.init();
                      App.forceRebuild();
                    },
                  ),
                  SelectSetting(
                    title: "Language".tl,
                    settingKey: "language",
                    optionTranslation: const {
                      "system": "System",
                      "zh-CN": "简体中文",
                      "zh-TW": "繁體中文",
                      "en-US": "English",
                    },
                    onChanged: () {
                      App.forceRebuild();
                    },
                  ),
                  _holidayEffectsSetting(),
                ],
              ),
              _SettingsSection(
                title: 'Layout and navigation',
                common: true,
                subtitle:
                    'Home sections, image tabs, app icon and page transitions',
                icon: Icons.dashboard_customize_outlined,
                children: [
                  if (App.isAndroid)
                    _SwitchSetting(
                      title: "Predictive Back Animation".tl,
                      subtitle: "Page follows the back gesture as you drag".tl,
                      settingKey: "enablePredictiveBack",
                      onChanged: () {
                        App.forceRebuild();
                      },
                    ),
                  ListTile(
                    title: Text("Home Page Layout".tl),
                    subtitle: Text("Reorder or hide home sections".tl),
                    leading: const Icon(Icons.dashboard_customize_outlined),
                    trailing: const Icon(Icons.arrow_right),
                    onTap: () {
                      context.to(() => const HomeLayoutSettings());
                    },
                  ),
                  ListTile(
                    title: Text("Image Favorites Tabs".tl),
                    subtitle: Text(
                      "Reorder or hide the Tags / Authors / Comics tabs".tl,
                    ),
                    leading: const Icon(Icons.tab_outlined),
                    trailing: const Icon(Icons.arrow_right),
                    onTap: () {
                      context.to(() => const ImageFavoritesTabsSettings());
                    },
                  ),
                  if (LauncherIconService.isSupported)
                    ListTile(
                      title: Text("App Icon".tl),
                      subtitle: Text(
                        LauncherIconService.isWindowIconOnly
                            ? "Choose the window and taskbar icon".tl
                            : "Choose the home screen icon".tl,
                      ),
                      leading: const Icon(Icons.apps_outlined),
                      trailing: const Icon(Icons.arrow_right),
                      onTap: () {
                        context.to(() => const LauncherIconSettings());
                      },
                    ),
                ],
              ),
            ],
    );
  }

  List<_SettingsSection> _deviceSections() {
    return [
      if (!App.isLinux)
        _SettingsSection(
          title: 'App lock',
          icon: Icons.lock_outline,
          common: true,
          children: [
            _SwitchSetting(
              title: "Authorization Required".tl,
              settingKey: "authorizationRequired",
              onChanged: () async {
                var enabled = appdata.settings['authorizationRequired'];
                if (enabled) {
                  // Just switched on: pick an unlock method and record its
                  // credential. Revert if the user backs out or setup fails.
                  var ok = await showAppLockSetup(context);
                  if (!ok) {
                    setState(() {
                      appdata.settings['authorizationRequired'] = false;
                    });
                    appdata.saveData();
                    return;
                  }
                }
                setState(() {});
              },
            ),
            if (appdata.settings['authorizationRequired'] == true)
              _CallbackSetting(
                title: "Unlock method".tl,
                subtitle: _appLockTypeName(AppLock.type),
                actionTitle: "Change".tl,
                callback: () async {
                  var ok = await showAppLockSetup(context);
                  if (ok) setState(() {});
                },
              ),
          ],
        ),
      if (App.isAndroid || App.isDesktop)
        _SettingsSection(
          title: 'Device behavior',
          icon: Icons.devices_outlined,
          common: true,
          children: [
            if (App.isAndroid) const _BatteryOptimizationSetting(),
            if (App.isWindows)
              _SwitchSetting(
                title: "Minimize to tray".tl,
                settingKey: "minimizeToTray",
                onChanged: () {
                  TrayController.instance.setEnabled(
                    appdata.settings["minimizeToTray"] == true,
                  );
                },
              ),
            if (App.isDesktop)
              ListTile(
                title: Text("Keyboard shortcuts".tl),
                subtitle: Text(
                  "Fullscreen, page turning and showing the window".tl,
                ),
                leading: const Icon(Icons.keyboard_outlined),
                trailing: const Icon(Icons.arrow_right),
                onTap: () {
                  context.to(() => const KeyboardShortcutsSettings());
                },
              ),
          ],
        ),
    ];
  }
}

/// 电池优化豁免设置项（仅 Android）。展示当前豁免状态，未豁免时提供一键请求；
/// 系统请求对话框被 ROM 屏蔽时退回到设置列表。回到前台时刷新状态，方便用户在
/// 系统设置里改完开关返回即时看到结果。
class _BatteryOptimizationSetting extends StatefulWidget {
  const _BatteryOptimizationSetting();

  @override
  State<_BatteryOptimizationSetting> createState() =>
      _BatteryOptimizationSettingState();
}

class _BatteryOptimizationSettingState
    extends State<_BatteryOptimizationSetting>
    with WidgetsBindingObserver {
  bool? _ignoring;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final ignoring = await BatteryOptimization.instance.isIgnoring();
    if (mounted) {
      setState(() => _ignoring = ignoring);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ignoring = _ignoring;
    final subtitle = ignoring == null
        ? "Checking".tl
        : (ignoring
              ? "Battery optimization disabled".tl
              : "Battery optimization enabled, background tasks may be frozen"
                    .tl);
    return ListTile(
      title: Text("Ignore Battery Optimization".tl),
      subtitle: Text(subtitle),
      isThreeLine: ignoring == false,
      trailing: ignoring == true
          ? Icon(Icons.check_circle, color: context.colorScheme.primary)
          : Button.normal(
              onPressed: () async {
                await BatteryOptimization.instance.request();
                await _refresh();
              },
              child: Text("Allow".tl),
            ).fixHeight(28),
      onTap: ignoring == true
          ? null
          : () async {
              await BatteryOptimization.instance.request();
              await _refresh();
            },
    );
  }
}

enum _WebdavTransfer { listing, upload, download }

Color _webdavOkColor(BuildContext context) =>
    Color(context.isDarkMode ? 0xff87d5b8 : 0xff1e765e);

class _WebdavSetting extends StatefulWidget {
  const _WebdavSetting();

  @override
  State<_WebdavSetting> createState() => _WebdavSettingState();
}

class _WebdavSettingState extends State<_WebdavSetting> {
  final _dataSync = DataSync();
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _focus = List.generate(3, (_) => FocusNode());

  /// The url, user and password last persisted.
  List<String> _saved = const ['', '', ''];
  String disableSync = "";
  WebdavSyncMode syncMode = WebdavSyncMode.realtime;

  bool isSaving = false;
  bool _initialSync = false;
  bool _obscure = true;
  _WebdavTransfer? _transfer;

  bool _testing = false;
  bool? _testOk;
  String _testMessage = "";
  int _testRun = 0;
  int _syncRun = 0;

  @override
  void initState() {
    super.initState();
    if (appdata.settings['webdav'] is! List) {
      appdata.settings['webdav'] = [];
    }
    if (appdata.settings['disableSyncFields'].trim().isNotEmpty) {
      disableSync = appdata.settings['disableSyncFields'];
    }
    final configs = (appdata.settings['webdav'] as List).whereType<String>();
    if (configs.length == 3) _saved = configs.toList();
    _url.text = _saved[0];
    _user.text = _saved[1];
    _pass.text = _saved[2];
    for (final node in _focus) {
      node.addListener(_onFocus);
    }
    // QR share/scan and Save carry the mode; its selector lives on the page.
    syncMode = _dataSync.syncMode;
    _dataSync.addListener(_onSyncChanged);
  }

  @override
  void dispose() {
    _dataSync.removeListener(_onSyncChanged);
    for (final node in _focus) {
      node.dispose();
    }
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  void _onSyncChanged() {
    if (mounted) setState(() {});
  }

  bool get _dirty =>
      _url.text.trim() != _saved[0].trim() ||
      _user.text.trim() != _saved[1].trim() ||
      _pass.text != _saved[2];

  bool get _filled =>
      _url.text.trim().isNotEmpty &&
      _user.text.trim().isNotEmpty &&
      _pass.text.trim().isNotEmpty;

  bool get _configured => _saved.every((value) => value.trim().isNotEmpty);

  bool get _syncing =>
      _initialSync || _dataSync.isUploading || _dataSync.isDownloading;

  /// Any edit invalidates a finished or running connection test.
  void _onEdited() {
    setState(() {
      _testRun++;
      _testing = false;
      _testOk = null;
    });
  }

  void _toast(String message) {
    (mounted ? context : App.rootContext).showMessage(message: message);
  }

  /// Shows the form's config as a PIN-encrypted QR code for another device.
  void _showConfigQr() {
    showSyncConfigQrDialog(
      context,
      SyncConfigPayload(
        url: _url.text.trim(),
        user: _user.text.trim(),
        pass: _pass.text,
        // Legacy boolean shape so older installs can still scan it.
        autoSync: syncMode != WebdavSyncMode.manual,
        disableSyncFields: disableSync,
      ),
    );
  }

  /// Probes the values in the form, saved or not, without syncing anything.
  Future<void> _testConnection() async {
    final run = ++_testRun;
    setState(() {
      _testing = true;
      _testOk = null;
    });
    final result = await _dataSync.testConnection(
      url: _url.text,
      user: _user.text,
      pass: _pass.text,
    );
    if (!mounted || run != _testRun) return;
    setState(() {
      _testing = false;
      _testOk = !result.error;
      _testMessage = result.error
          ? "Connection failed: @error".tlParams({
              "error": result.errorMessage ?? "",
            })
          : "Connection successful".tl;
    });
  }

  /// Fills the form from another device's QR code and saves it right away.
  Future<void> _scanConfigQr() async {
    final payload = await scanAndDecodeSyncConfig(context);
    if (payload == null || !mounted) return;
    setState(() {
      _url.text = payload.url;
      _user.text = payload.user;
      _pass.text = payload.pass;
      // Legacy boolean → tier: false was "nothing automatic".
      syncMode = payload.autoSync
          ? WebdavSyncMode.realtime
          : WebdavSyncMode.manual;
      disableSync = payload.disableSyncFields;
      _testRun++;
      _testing = false;
      _testOk = null;
    });
    await _saveConfig();
  }

  /// Persists the config, then starts one initial sync outside the form.
  Future<void> _saveConfig() async {
    if (isSaving) return;
    final url = _url.text.trim(), user = _user.text.trim(), pass = _pass.text;
    final cleared = url.isEmpty && user.isEmpty && pass.trim().isEmpty;
    if (!cleared && !_filled) {
      _toast("Fill in the address, username and password first".tl);
      return;
    }
    setState(() => isSaving = true);
    final previousConfig = appdata.settings['webdav'];
    final previousDisabledFields = appdata.settings['disableSyncFields'];
    final mode = syncMode;
    final config = cleared ? <String>[] : [url, user, pass];
    appdata.settings['webdav'] = config;
    appdata.settings['disableSyncFields'] = disableSync;
    try {
      // The explicit sync below owns this save; no second debounced upload.
      await appdata.saveData(false);
    } catch (e, s) {
      appdata.settings['webdav'] = previousConfig;
      appdata.settings['disableSyncFields'] = previousDisabledFields;
      Log.error('Save WebDAV config', e, s);
      if (mounted) {
        setState(() => isSaving = false);
        context.showMessage(message: '${"Error".tl}: $e');
      }
      return;
    }
    _dataSync.setSyncMode(mode, settle: false);
    // Runs even if the form was dismissed while saving.
    if (config.isNotEmpty && mode != WebdavSyncMode.manual) _runInitialSync();
    if (!mounted) return;
    setState(() {
      isSaving = false;
      _saved = cleared ? const ['', '', ''] : [url, user, pass];
    });
    context.showMessage(message: "Saved".tl);
  }

  void _runInitialSync() {
    final run = ++_syncRun;
    if (mounted) setState(() => _initialSync = true);
    unawaited(
      _dataSync
          .syncData()
          .then<void>(
            (_) {},
            onError: (Object e, StackTrace s) => Log.error('Data Sync', e, s),
          )
          .whenComplete(() {
            if (mounted && run == _syncRun) {
              setState(() => _initialSync = false);
            }
          }),
    );
  }

  void _confirmUpload() {
    showConfirmDialog(
      context: context,
      title: "Upload to the cloud?".tl,
      content:
          "This device's data will be uploaded as the latest backup. Other devices get it the next time they sync."
              .tl,
      confirmText: "Upload",
      icon: Icons.cloud_upload_outlined,
      onConfirm: () async {
        if (mounted) setState(() => _transfer = _WebdavTransfer.upload);
        // Explicit publish: this device wins even if it trails the server
        // (#86 guard is for automatic uploads only).
        final result = await _dataSync.uploadData(force: true);
        if (mounted) setState(() => _transfer = null);
        _toast(result.error ? result.errorMessage! : "Upload successful".tl);
      },
    );
  }

  Future<void> _pickBackupToDownload() async {
    setState(() => _transfer = _WebdavTransfer.listing);
    final result = await _dataSync.listRemoteBackups();
    if (!mounted) return;
    setState(() => _transfer = null);
    if (result.error || result.data.isEmpty) {
      _toast(result.error ? result.errorMessage! : "No backups found".tl);
      return;
    }
    final backup = await showDialog<RemoteBackupInfo>(
      context: context,
      builder: (_) => _RemoteBackupListDialog(backups: result.data),
    );
    if (backup == null || !mounted) return;
    showConfirmDialog(
      context: context,
      title: "Confirm Download".tl,
      content: "This will overwrite all local data. Continue?".tl,
      confirmText: "Download",
      destructive: true,
      icon: Icons.cloud_download_outlined,
      onConfirm: () async {
        if (mounted) setState(() => _transfer = _WebdavTransfer.download);
        final result = await _dataSync.downloadSpecificBackup(backup.fileName);
        if (mounted) setState(() => _transfer = null);
        _toast(result.error ? result.errorMessage! : "Download successful".tl);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final mobile = App.isAndroid || App.isIOS || App.isOhos;
    final labelStyle = Theme.of(
      context,
    ).textTheme.bodyMedium!.copyWith(fontSize: 14);
    final labelWidth = _labelWidth(context, labelStyle);
    Widget field(int index, String label, TextEditingController controller) =>
        _buildField(context, index, label, controller, labelStyle, labelWidth);
    return PopUpWidgetScaffold(
      title: "WebDAV Sync".tl,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildStatus(context, mobile),
            _groupTitle(context, "Server"),
            _WebdavGroup(
              children: [
                field(0, "URL", _url),
                field(1, "Username", _user),
                field(2, "Password", _pass),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                "Backups are stored in this folder. Enter the same address on each device to sync them with each other."
                    .tl,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.55,
                  color: context.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            _groupTitle(context, "Manual sync"),
            _buildTransfers(context),
            _groupTitle(context, "Other devices"),
            _buildDevices(context, mobile),
          ],
        ),
      ),
      bottomBar: _buildFooter(context),
    );
  }

  /// Wide enough for the longest label at the current text scale.
  double _labelWidth(BuildContext context, TextStyle style) {
    final effective = DefaultTextStyle.of(context).style.merge(style);
    var width = 64.0;
    for (final label in ["URL", "Username", "Password"]) {
      final painter = TextPainter(
        text: TextSpan(text: label.tl, style: effective),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      if (painter.width > width) width = painter.width;
      painter.dispose();
    }
    final limit = MediaQuery.sizeOf(context).width * 0.35;
    return (width > limit ? limit : width).ceilToDouble();
  }

  Widget _groupTitle(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Text(
      title.tl,
      style: TextStyle(
        fontSize: 13,
        color: context.colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _buildField(
    BuildContext context,
    int index,
    String label,
    TextEditingController controller,
    TextStyle labelStyle,
    double labelWidth,
  ) {
    final colors = context.colorScheme;
    final focused = _focus[index].hasFocus;
    final isPassword = index == 2;
    // Always colored: toggling a null color would rebuild the field and drop
    // its focus and input connection.
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      constraints: const BoxConstraints(minHeight: 52),
      color: colors.primary.withValues(alpha: focused ? 0.07 : 0),
      padding: const EdgeInsets.only(left: 16, right: 6),
      child: Row(
        children: [
          SizedBox(
            width: labelWidth,
            child: Text(
              label.tl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: labelStyle.copyWith(
                color: focused ? colors.primary : colors.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: _focus[index],
              obscureText: isPassword && _obscure,
              keyboardType: index == 0 ? TextInputType.url : null,
              textInputAction: isPassword
                  ? TextInputAction.done
                  : TextInputAction.next,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => _onEdited(),
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                hintText: index == 0
                    ? "https://dav.example.com/venera/"
                    : "Required".tl,
                hintStyle: TextStyle(
                  color: colors.onSurfaceVariant.withValues(alpha: 0.55),
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
          if (isPassword)
            IconButton(
              tooltip: (_obscure ? "Show password" : "Hide password").tl,
              iconSize: 20,
              color: colors.onSurfaceVariant,
              icon: Icon(
                _obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              onPressed: () => setState(() => _obscure = !_obscure),
            )
          else
            const SizedBox(width: 10),
        ],
      ),
    );
  }

  String _logTime(Map<String, dynamic> log) {
    final time = DateTime.fromMillisecondsSinceEpoch(log['time'] as int? ?? 0);
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final clock = '${two(time.hour)}:${two(time.minute)}';
    if (DateUtils.isSameDay(time, now)) return '${"Today".tl} $clock';
    if (DateUtils.isSameDay(time, now.subtract(const Duration(days: 1)))) {
      return '${"Yesterday".tl} $clock';
    }
    return '${time.year}-${two(time.month)}-${two(time.day)} $clock';
  }

  Widget _buildStatus(BuildContext context, bool mobile) {
    final colors = context.colorScheme;
    var icon = Icons.cloud_outlined;
    var tone = colors.onSurfaceVariant;
    var title = "Not synced yet".tl;
    var detail = "Use Upload or Download below to sync manually.".tl;
    var showScan = false;
    if (_syncing) {
      icon = Icons.sync;
      tone = colors.primary;
      title = "Syncing…".tl;
      detail = _dataSync.isDownloading
          ? "Downloading".tl
          : _dataSync.isUploading
          ? "Uploading".tl
          : "A first sync runs after saving".tl;
    } else if (!_configured) {
      icon = Icons.cloud_off_outlined;
      title = "WebDAV is not connected".tl;
      detail =
          "Fill in the server details and save. Favorites, history and settings then sync across your devices."
              .tl;
      showScan = mobile;
    } else {
      // Image passes have their own log entries; only data transfers count.
      final log = _dataSync.syncLogs
          .where((e) => e['action'] == 'upload' || e['action'] == 'download')
          .firstOrNull;
      final upload = log?['action'] == 'upload';
      final failedLog = log != null && log['success'] == false;
      final error = _dataSync.lastError ?? (failedLog ? log['error'] : null);
      if (error != null || failedLog) {
        icon = Icons.sync_problem;
        tone = colors.error;
        title = "Last sync failed".tl;
        detail = [
          if (failedLog)
            '${_logTime(log)} · ${(upload ? "Upload failed" : "Download failed").tl}',
          if (error is String && error.isNotEmpty) error,
        ].join('\n');
      } else if (log != null) {
        icon = Icons.cloud_done_outlined;
        tone = _webdavOkColor(context);
        title = "Sync is working".tl;
        detail =
            '${_logTime(log)} · ${(upload ? "Upload successful" : "Download successful").tl}';
      }
    }
    final surface = colors.surface;
    final badge = Icon(icon, color: tone);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
        decoration: BoxDecoration(
          color: Color.alphaBlend(tone.withValues(alpha: 0.09), surface),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: tone.withValues(alpha: 0.22)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color.alphaBlend(tone.withValues(alpha: 0.18), surface),
              ),
              child: _syncing ? _WebdavSpinner(child: badge) : badge,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 1),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (showScan)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: FilledButton.icon(
                        onPressed: isSaving ? null : _scanConfigQr,
                        icon: const Icon(Icons.qr_code_scanner, size: 18),
                        label: Text("Scan a QR code from another device".tl),
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.primaryContainer,
                          foregroundColor: colors.onPrimaryContainer,
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          textStyle: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransfers(BuildContext context) {
    final locked =
        _dirty || !_configured || isSaving || _syncing || _transfer != null;
    final colors = context.colorScheme;
    final uploading = _transfer == _WebdavTransfer.upload;
    final downloading =
        _transfer == _WebdavTransfer.download ||
        _transfer == _WebdavTransfer.listing;
    final hint = _dirty
        ? "Save your changes before uploading or downloading"
        : !_configured
        ? "Save the server details before uploading or downloading"
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _WebdavTransferTile(
                icon: Icons.cloud_upload_outlined,
                title: "Upload".tl,
                subtitle: uploading ? "Uploading".tl : "This device → Cloud".tl,
                busy: uploading,
                onTap: locked ? null : _confirmUpload,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _WebdavTransferTile(
                icon: Icons.cloud_download_outlined,
                title: "Download".tl,
                subtitle: downloading
                    ? (_transfer == _WebdavTransfer.listing
                          ? "Loading".tl
                          : "Downloading".tl)
                    : "Cloud → This device".tl,
                busy: downloading,
                onTap: locked ? null : _pickBackupToDownload,
              ),
            ),
          ],
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 9, 4, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.info_outline,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    hint.tl,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildDevices(BuildContext context, bool mobile) {
    final colors = context.colorScheme;
    Widget row(
      IconData icon,
      String title,
      String subtitle,
      VoidCallback? tap,
    ) {
      return Opacity(
        opacity: tap == null ? 0.42 : 1,
        child: ListTile(
          enabled: tap != null,
          onTap: tap,
          minTileHeight: 60,
          contentPadding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
          leading: Icon(icon, color: colors.onSurfaceVariant),
          title: Text(
            title.tl,
            style: TextStyle(fontSize: 14, color: colors.onSurface),
          ),
          subtitle: Text(
            subtitle.tl,
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
          trailing: Icon(
            Icons.chevron_right,
            size: 20,
            color: colors.onSurfaceVariant,
          ),
        ),
      );
    }

    return _WebdavGroup(
      children: [
        row(
          Icons.qr_code_2,
          "Share config as a QR code",
          _filled
              ? "Scan it on another device and enter the PIN to import"
              : "Fill in the address, username and password first",
          _filled ? _showConfigQr : null,
        ),
        if (mobile)
          row(
            Icons.qr_code_scanner,
            "Scan to Import",
            "Scan the config QR code shown on another device",
            isSaving ? null : _scanConfigQr,
          ),
      ],
    );
  }

  Widget _buildFooter(BuildContext context) {
    final colors = context.colorScheme;
    final resultColor = _testing
        ? colors.onSurfaceVariant
        : _testOk == true
        ? _webdavOkColor(context)
        : colors.error;
    final canTest = _filled && !_testing;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    const padding = EdgeInsets.symmetric(horizontal: 16);
    // Based on labelLarge: a bare style would drop the theme font family.
    final textStyle = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 14, fontWeight: FontWeight.w600);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          top: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.65),
            width: 0.7,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_testing || _testOk != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
                child: Row(
                  children: [
                    if (_testing)
                      _webdavProgress(16, resultColor)
                    else
                      Icon(
                        _testOk! ? Icons.check_circle : Icons.error,
                        size: 18,
                        color: resultColor,
                      ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _testing ? "Connecting…".tl : _testMessage,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: resultColor),
                      ),
                    ),
                  ],
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: canTest ? _testConnection : null,
                    icon: _testing
                        ? _webdavProgress(16, colors.primary)
                        : const Icon(Icons.wifi_tethering, size: 18),
                    label: Text(
                      "Test Connection".tl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(40),
                      padding: padding,
                      shape: shape,
                      textStyle: textStyle,
                      side: BorderSide(
                        color: canTest || _testing
                            ? colors.outlineVariant
                            : colors.onSurface.withValues(alpha: 0.12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: _dirty && !isSaving ? _saveConfig : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(40),
                      padding: padding,
                      shape: shape,
                      textStyle: textStyle,
                      disabledBackgroundColor: isSaving ? colors.primary : null,
                    ),
                    child: isSaving
                        ? _webdavProgress(16, colors.onPrimary)
                        : Text("Save".tl),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Widget _webdavProgress(double size, Color color) => SizedBox.square(
  dimension: size,
  child: CircularProgressIndicator(strokeWidth: 2, color: color),
);

class _WebdavGroup extends StatelessWidget {
  const _WebdavGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: colors.outlineVariant.withValues(alpha: 0.65),
          width: 0.7,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 0.6,
                indent: 16,
                endIndent: 16,
                color: colors.outlineVariant,
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Rotates [child] while shown; holds still when animations are disabled.
class _WebdavSpinner extends StatefulWidget {
  const _WebdavSpinner({required this.child});

  final Widget child;

  @override
  State<_WebdavSpinner> createState() => _WebdavSpinnerState();
}

class _WebdavSpinnerState extends State<_WebdavSpinner>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RotationTransition(turns: _controller, child: widget.child);
}

class _WebdavTransferTile extends StatelessWidget {
  const _WebdavTransferTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.busy,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return Opacity(
      opacity: onTap == null && !busy ? 0.42 : 1,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.65),
            width: 0.7,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.primaryContainer,
                  ),
                  child: busy
                      ? _webdavProgress(18, colors.onPrimaryContainer)
                      : Icon(icon, size: 20, color: colors.onPrimaryContainer),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: colors.onSurface,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The sync-mode / backup-retention / proxy options, surfaced directly under
/// the "WebDAV Sync" group header instead of inside the connection dialog.
/// Moved out because on shorter screens the dialog's growing content pushed
/// the Save button off-screen behind a scroll region (#114 follow-up).
class _WebdavSyncOptions extends StatefulWidget {
  const _WebdavSyncOptions({this.showCommon = true, this.showAdvanced = true});

  final bool showCommon;
  final bool showAdvanced;

  @override
  State<_WebdavSyncOptions> createState() => _WebdavSyncOptionsState();
}

class _WebdavSyncOptionsState extends State<_WebdavSyncOptions> {
  WebdavSyncMode syncMode = WebdavSyncMode.realtime;

  int backupRetention = backupRetentionPerPlatform;

  /// The retention choices offered in the UI. Foreign synced values outside
  /// this list still work (sanitized on use); the selector then shows the
  /// sanitized number as-is.
  static const _retentionChoices = [3, 5, 10, 20];

  bool useProxy = true;

  bool syncLocalComics = true;

  bool syncLocalComicImages = false;

  @override
  void initState() {
    super.initState();
    _load();
    // The connection pop-up's QR scan / Save rewrite these under this list.
    appdata.settings.addListener(_onChanged);
    DataSync().addListener(_onChanged);
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_onChanged);
    DataSync().removeListener(_onChanged);
    super.dispose();
  }

  void _load() {
    // Reads through the legacy-webdavAutoSync migration in DataSync.syncMode.
    syncMode = DataSync().syncMode;
    backupRetention = sanitizedBackupRetention(
      appdata.settings['webdavBackupRetention'],
    );
    useProxy = appdata.settings['webdavUseProxy'] != false;
    syncLocalComics = appdata.settings['syncLocalComics'] != false;
    syncLocalComicImages = appdata.settings['syncLocalComicImages'] == true;
  }

  void _onChanged() {
    if (mounted) setState(_load);
  }

  String _skipSyncSummary() {
    final selection = SyncSkipSelection.parse(
      appdata.settings['disableSyncFields'] ?? '',
    );
    final names = [
      for (final category in syncSkipCategories)
        if (selection.isSelected(category))
          category.label.tl
        else if (selection.isPartial(category))
          "@name (partial)".tlParams({"name": category.label.tl}),
      if (selection.otherFields.isNotEmpty) "Other fields".tl,
    ];
    if (names.isEmpty) return "None".tl;
    return names.join(App.locale.languageCode == 'zh' ? '、' : ', ');
  }

  String _syncModeLabel(WebdavSyncMode mode) => switch (mode) {
    WebdavSyncMode.realtime => "Realtime".tl,
    WebdavSyncMode.dataSaver => "Data Saver".tl,
    WebdavSyncMode.manual => "Manual Only".tl,
  };

  String _syncModeDescription(WebdavSyncMode mode) => switch (mode) {
    WebdavSyncMode.realtime => "Upload after 15 seconds idle, or within 30 seconds while reading".tl,
    WebdavSyncMode.dataSaver =>
      App.isOhos
          ? "Batch changes; upload on app resume or every 30 minutes while the app is active".tl
          : "Batch changes; upload on app switch / resume, at most every 30 minutes".tl,
    WebdavSyncMode.manual => "Upload only when triggered manually".tl,
  };

  void onSyncModeChanged(WebdavSyncMode mode) {
    setState(() {
      syncMode = mode;
      DataSync().setSyncMode(mode);
    });
  }

  void onBackupRetentionChanged(int value) {
    setState(() {
      backupRetention = value;
      appdata.settings['webdavBackupRetention'] = value;
      appdata.saveData();
    });
  }

  void onUseProxyChanged(bool value) {
    setState(() {
      useProxy = value;
      appdata.settings['webdavUseProxy'] = value;
      appdata.saveData();
    });
  }

  void onSyncLocalComicsChanged(bool value) {
    setState(() {
      syncLocalComics = value;
      appdata.settings['syncLocalComics'] = value;
      appdata.saveData();
    });
  }

  void onSyncLocalComicImagesChanged(bool value) {
    if (!value) {
      _setSyncLocalComicImages(false);
      return;
    }
    showConfirmDialog(
      context: context,
      title: "Turn on this experimental feature?".tl,
      content:
          "Image packs are uploaded and downloaded with every sync. The first sync can take a long time and uses more data and cloud storage."
              .tl,
      confirmText: "Turn on",
      icon: Icons.science_outlined,
      onConfirm: () => _setSyncLocalComicImages(true),
    );
  }

  void _setSyncLocalComicImages(bool value) {
    appdata.settings['syncLocalComicImages'] = value;
    appdata.saveData();
    if (mounted) setState(() => syncLocalComicImages = value);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showCommon)
          ListTile(
            title: Text("Sync Mode".tl),
            subtitle: Text(
              _syncModeDescription(syncMode),
              style: const TextStyle(fontSize: 12),
            ),
            trailing: Select(
              current: _syncModeLabel(syncMode),
              values: WebdavSyncMode.values.map(_syncModeLabel).toList(),
              minWidth: 84,
              onTap: (index) => onSyncModeChanged(WebdavSyncMode.values[index]),
            ),
          ),
        if (widget.showCommon)
          ListTile(
            title: Text("Backups to keep per platform".tl),
            subtitle: Text(
              "Older backups on the server are removed after each upload".tl,
              style: const TextStyle(fontSize: 12),
            ),
            trailing: Select(
              current: backupRetention.toString(),
              values: [
                // A synced value outside the offered list stays selectable
                // instead of rendering an empty selector.
                if (!_retentionChoices.contains(backupRetention))
                  backupRetention.toString(),
                ..._retentionChoices.map((e) => e.toString()),
              ],
              minWidth: 64,
              onTap: (index) {
                var values = [
                  if (!_retentionChoices.contains(backupRetention))
                    backupRetention,
                  ..._retentionChoices,
                ];
                onBackupRetentionChanged(values[index]);
              },
            ),
          ),
        if (widget.showAdvanced)
          ListTile(
            title: Text("Sync Local Comics".tl),
            subtitle: Text(
              "Include this device's local comic library in sync. Turn off to read or download comics online instead of receiving the whole library from other devices."
                  .tl,
              style: const TextStyle(fontSize: 12),
            ),
            trailing: Switch(
              value: syncLocalComics,
              onChanged: onSyncLocalComicsChanged,
            ),
          ),
        if (widget.showAdvanced)
          ListTile(
            // DataSync skips image packs unless the local-comic manifest syncs.
            enabled: syncLocalComics,
            title: Row(
              children: [
                Flexible(child: Text("Sync Local Comic Images".tl)),
                const SizedBox(width: 8),
                Opacity(
                  opacity: syncLocalComics ? 1 : 0.38,
                  child: const _ExperimentalBadge(),
                ),
              ],
            ),
            subtitle: Text(
              [
                "Image files are uploaded too, which means more data and slower sync. When off, only records sync and image packs must be downloaded or imported on each device."
                    .tl,
                if (!syncLocalComics) "Turn on Sync Local Comics first.".tl,
              ].join('\n'),
              style: const TextStyle(fontSize: 12),
            ),
            trailing: Switch(
              value: syncLocalComicImages,
              onChanged: syncLocalComics ? onSyncLocalComicImagesChanged : null,
            ),
          ),
        if (widget.showAdvanced)
          ListTile(
            title: Text("Skip Sync Items".tl),
            subtitle: Text(
              _skipSyncSummary(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
            trailing: const Icon(Icons.arrow_right),
            onTap: () =>
                showPopUpWidget(App.rootContext, const _SkipSyncPage()),
          ),
        if (widget.showAdvanced)
          ListTile(
            title: Text("Use Proxy for Sync".tl),
            subtitle: Text(
              "Route WebDAV sync through the app proxy. Turn off if an unstable proxy makes sync fail."
                  .tl,
              style: const TextStyle(fontSize: 12),
            ),
            trailing: Switch(value: useProxy, onChanged: onUseProxyChanged),
          ),
      ],
    );
  }
}

class _ExperimentalBadge extends StatelessWidget {
  const _ExperimentalBadge();

  @override
  Widget build(BuildContext context) {
    final color = context.isDarkMode
        ? const Color(0xfff0be6c)
        : const Color(0xff8a5a00);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        child: Text(
          "Experimental".tl,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            height: 1.5,
            color: color,
          ),
        ),
      ),
    );
  }
}

/// Picks the setting groups this device keeps out of WebDAV sync. Every toggle
/// persists at once; the list is device-local, so nothing is uploaded for it.
class _SkipSyncPage extends StatefulWidget {
  const _SkipSyncPage();

  @override
  State<_SkipSyncPage> createState() => _SkipSyncPageState();
}

class _SkipSyncPageState extends State<_SkipSyncPage> {
  var selection = SyncSkipSelection.parse(
    appdata.settings['disableSyncFields'] ?? '',
  );

  void _update(SyncSkipSelection next) {
    setState(() => selection = next);
    appdata.settings['disableSyncFields'] = next.serialize();
    appdata.saveData(false);
  }

  @override
  Widget build(BuildContext context) {
    final allSelected = syncSkipCategories.every(selection.isSelected);
    final otherFields = selection.otherFields;
    return PopUpWidgetScaffold(
      title: "Skip Sync Items".tl,
      tailing: [
        TextButton(
          onPressed: () => _update(selection.withAll(!allSelected)),
          child: Text(allSelected ? "Deselect All".tl : "Select All".tl),
        ),
      ],
      body: ListView(
        children: [
          Text(
            "Checked items stay on this device only: they aren't uploaded, and other devices won't overwrite them. Reading history, favorites and other comic data always sync."
                .tl,
            style: TextStyle(fontSize: 13, color: context.colorScheme.outline),
          ).paddingHorizontal(16).paddingBottom(8),
          for (final category in syncSkipCategories)
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              tristate: true,
              value: selection.isSelected(category)
                  ? true
                  : selection.isPartial(category)
                  ? null
                  : false,
              title: Text(category.label.tl),
              subtitle: Text(
                category.description.tl,
                style: const TextStyle(fontSize: 12),
              ),
              // A partial group completes on tap instead of clearing.
              onChanged: (_) => _update(
                selection.withCategory(
                  category,
                  !selection.isSelected(category),
                ),
              ),
            ),
          if (otherFields.isNotEmpty)
            ListTile(
              title: Text("Other fields".tl),
              subtitle: Text(
                otherFields.join(', '),
                style: const TextStyle(fontSize: 12),
              ),
              trailing: TextButton(
                onPressed: () => _update(selection.withoutOtherFields()),
                child: Text("Clear".tl),
              ),
            ),
        ],
      ),
    );
  }
}

class _RemoteBackupListDialog extends StatelessWidget {
  const _RemoteBackupListDialog({required this.backups});

  final List<RemoteBackupInfo> backups;

  String _platformLabel(String platform) {
    return switch (platform) {
      'win' => 'Windows',
      'ios' => 'iOS',
      'android' => 'Android',
      'ohos' => 'HarmonyOS',
      'macos' => 'macOS',
      'linux' => 'Linux',
      'web' => 'Web',
      _ => platform,
    };
  }

  @override
  Widget build(BuildContext context) {
    return ContentDialog(
      title: "Select Backup".tl,
      content: SizedBox(
        width: 400,
        height: 350,
        child: ListView.builder(
          itemCount: backups.length,
          itemBuilder: (context, index) {
            var b = backups[index];
            var d = b.effectiveDate;
            String two(int n) => n.toString().padLeft(2, '0');
            var dateStr =
                "${d.year}-${two(d.month)}-${two(d.day)}"
                " ${two(d.hour)}:${two(d.minute)}:${two(d.second)}";
            return ListTile(
              title: Text("v${b.version}  ${_platformLabel(b.platform)}"),
              subtitle: Text(dateStr),
              trailing: const Icon(Icons.download),
              onTap: () {
                // Return the chosen backup to the caller, which drives the
                // confirm/download flow on a stable context. Pop the same
                // (root) navigator this dialog was shown on.
                Navigator.of(context, rootNavigator: true).pop(b);
              },
            );
          },
        ),
      ),
    );
  }
}
