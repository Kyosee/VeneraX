part of 'settings_page.dart';

/// Settings for local application data and WebDAV synchronization.
class DataSyncSettings extends StatefulWidget {
  const DataSyncSettings({this.storageOnly = false, this.section, super.key});

  final bool storageOnly;
  final String? section;

  @override
  State<DataSyncSettings> createState() => _DataSyncSettingsState();
}

class _DataSyncSettingsState extends State<DataSyncSettings> {
  Future<void> _openSection(String section) async {
    await context.to(
      () => DataSyncSettings(storageOnly: widget.storageOnly, section: section),
    );
    if (mounted) setState(() {});
  }

  String _importTaskMessage(ImportTask task) {
    if (task.phase == ImportPhase.extracting) {
      if (task.extractedBytes <= 0) return "Extracting".tl;
      return "${"Extracting".tl} · "
          "${"Extracted @size".tlParams({'size': bytesToReadableString(task.extractedBytes)})}";
    }
    var key = task.phase == ImportPhase.applying && task.message != null
        ? task.message!
        : importPhaseLabelKey(task.phase);
    return key.tl;
  }

  void _showImportProgress(ImportTask task) {
    final manager = ImportTaskManager.instance;
    late final LoadingDialogController controller;
    void update() {
      if (controller.closed || !task.isRunning) {
        manager.removeListener(update);
        if (controller.closed) return;
        controller.close();
        if (task.status == ImportTaskStatus.completed) {
          App.rootContext.showMessage(
            message: task.translationsOnly
                ? 'Imported translations for @n pages'.tlParams({
                    'n': task.translatedPages,
                  })
                : 'Import completed'.tl,
          );
        } else if (task.status == ImportTaskStatus.failed) {
          showInfoDialog(
            context: App.rootContext,
            title: 'Import failed'.tl,
            content: (task.error ?? 'Import failed').tl,
            tone: DialogTone.error,
            confirmText: 'Got it',
            detail: DialogDetails(entries: {'Backup file'.tl: task.fileName}),
          );
        }
        return;
      }
      controller.setProgress(task.indicatorValue);
      controller.setMessage(_importTaskMessage(task));
      controller.setAllowCancel(manager.isCancelable(task));
    }

    controller = showLoadingDialog(
      context,
      title: 'Importing backup'.tl,
      description:
          'You can keep using VeneraX while the import runs in the background.'
              .tl,
      withProgress: true,
      showPercentage: false,
      barrierDismissible: false,
      secondaryButtonText: 'Run in background',
      onSecondary: () => manager.removeListener(update),
      cancelButtonText: 'Cancel import',
      onCancel: () {
        manager.removeListener(update);
        if (manager.isCancelable(task)) manager.cancel(task.id);
      },
    );
    manager.addListener(update);
    update();
  }

  void _showExportError(Object error, String filename) {
    if (!mounted) return;
    final reason = error is BackupDatabaseException
        ? error.localizedMessage
        : diskFullMessageKey(error) != null
        ? 'Free up some storage space, then try exporting the backup again.'.tl
        : 'Could not save the backup file.'.tl;
    showInfoDialog(
      context: context,
      title: 'Backup export failed'.tl,
      content: reason,
      tone: DialogTone.error,
      confirmText: 'Got it',
      detail: DialogDetails(
        icon: Icons.description_outlined,
        entries: {'Backup file'.tl: filename},
      ),
    );
  }

  void _showSyncLogsDialog(BuildContext context) {
    final logs = DataSync().syncLogs;
    showDialog(
      context: context,
      builder: (ctx) => ContentDialog(
        title: "Sync Logs".tl,
        icon: Icons.list_alt_rounded,
        content: SizedBox(
          width: double.maxFinite,
          height: 400,
          child: logs.isEmpty
              ? Center(child: Text("No logs".tl))
              : ListView.builder(
                  itemCount: logs.length,
                  itemBuilder: (_, i) {
                    final log = logs[i];
                    final time = DateTime.fromMillisecondsSinceEpoch(
                      log['time'] as int? ?? 0,
                    );
                    final action = log['action'] as String? ?? '';
                    final success = log['success'] as bool? ?? false;
                    final error = log['error'] as String?;
                    final fileName = log['fileName'] as String?;
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        success ? Icons.check_circle : Icons.error,
                        color: success ? Colors.green : Colors.red,
                        size: 20,
                      ),
                      title: Text(
                        action == 'upload'
                            ? 'Upload'.tl
                            : action == 'download'
                            ? 'Download'.tl
                            : action,
                        style: const TextStyle(fontSize: 14),
                      ),
                      subtitle: Text(
                        '${time.toString().substring(0, 19)}${fileName != null ? '\n$fileName' : ''}${error != null ? '\n$error' : ''}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text("Close".tl),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsPageView(
      title: widget.storageOnly ? 'Downloads & storage' : 'Sync & data',
      description: widget.storageOnly
          ? 'Downloads, cache and saved files'
          : 'WebDAV, backups and data management',
      section:
          widget.section ??
          _settingsSectionForTitle(
            widget.storageOnly ? 9 : 3,
            _SettingsJumpScope.targetOf(context),
          ),
      onOpenSection: _openSection,
      sections: [
        if (widget.storageOnly) ...[
          _SettingsSection(
            title: 'Downloads',
            common: true,
            icon: Icons.download_outlined,
            children: [
              SelectSetting(
                title: "Click local comic".tl,
                settingKey: "onClickLocalComic",
                optionTranslation: {
                  "viewDetail": "View Detail".tl,
                  "read": "Read".tl,
                },
              ),
              _SliderSetting(
                title: "Download Threads".tl,
                description:
                    'Images downloaded at once within each comic. Reduce this if the source limits requests.'
                        .tl,
                settingsIndex: 'downloadThreads',
                interval: 1,
                min: 1,
                max: 16,
              ),
              _SliderSetting(
                title: "Parallel Downloads".tl,
                description:
                    'Comics downloaded at the same time. Combined with Download Threads, this controls the total number of image requests.'
                        .tl,
                settingsIndex: 'maxParallelDownloads',
                interval: 1,
                min: 1,
                max: 3,
              ),
              _SwitchSetting(
                title: "Download on WiFi Only".tl,
                settingKey: 'downloadWifiOnly',
                onChanged: () =>
                    DownloadNetworkGuard.instance.onSettingChanged(),
              ),
            ],
          ),
          _SettingsSection(
            title: 'Storage locations',
            subtitle: LocalManager().path,
            icon: Icons.storage,
            children: [
              ListTile(
                title: Text("Storage Path for local comics".tl),
                subtitle: Text(LocalManager().path, softWrap: false),
                trailing: IconButton(
                  icon: const Icon(Icons.copy),
                  tooltip: 'Copy'.tl,
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: LocalManager().path),
                    );
                    if (context.mounted) {
                      showToast(
                        context: context,
                        message: 'Path copied to clipboard'.tl,
                        icon: const Icon(Icons.check_circle_outline_rounded),
                      );
                    }
                  },
                ),
              ),
              _CallbackSetting(
                title: "Set New Storage Path".tl,
                actionTitle: "Set".tl,
                callback: () async {
                  String? result;
                  if (App.isAndroid) {
                    var picker = DirectoryPicker();
                    result = (await picker.pickDirectory())?.path;
                  } else if (App.isIOS) {
                    result = await selectDirectoryIOS();
                  } else {
                    result = await selectDirectory();
                  }
                  if (result == null) return;
                  final String targetPath = result;
                  Future<void> apply({bool allowNonEmpty = false}) async {
                    var loadingDialog = showLoadingDialog(
                      App.rootContext,
                      barrierDismissible: false,
                      allowCancel: false,
                    );
                    var res = await LocalManager().setNewPath(
                      targetPath,
                      allowNonEmpty: allowNonEmpty,
                    );
                    loadingDialog.close();
                    if (res == LocalManager.dirNotEmptySignal) {
                      showConfirmDialog(
                        context: App.rootContext,
                        title: 'Merge local comics?'.tl,
                        content:
                            'The selected directory already contains files. Your local comics will be merged into it.'
                                .tl,
                        icon: Icons.drive_file_move_outline,
                        detail: DialogDetails(
                          icon: Icons.folder_outlined,
                          entries: {'Target directory'.tl: targetPath},
                        ),
                        confirmText: 'Continue merging',
                        onConfirm: () => apply(allowNonEmpty: true),
                      );
                    } else if (res != null) {
                      context.showMessage(message: res);
                    } else {
                      context.showMessage(message: "Path set successfully".tl);
                      setState(() {});
                    }
                  }

                  await apply();
                },
              ),
              const ComicCacheDirectorySetting(),
              if (App.isWindows && App.portableStorage != null)
                PortableModeSetting(storage: App.portableStorage!),
            ],
          ),
          _SettingsSection(
            title: 'Cache',
            common: true,
            icon: Icons.cached,
            children: [
              ListTile(
                title: Text("Cache Size".tl),
                subtitle: Text(
                  bytesToReadableString(CacheManager().currentSize),
                ),
              ),
              _CallbackSetting(
                title: "Clear Cache".tl,
                actionTitle: "Clear".tl,
                callback: () async {
                  var loadingDialog = showLoadingDialog(
                    App.rootContext,
                    barrierDismissible: false,
                    allowCancel: false,
                  );
                  await CacheManager().clear();
                  loadingDialog.close();
                  context.showMessage(message: "Cache cleared".tl);
                  setState(() {});
                },
              ),
              _CallbackSetting(
                title: "Cache Limit".tl,
                subtitle: "${appdata.settings['cacheSize']} MB",
                callback: () {
                  showInputDialog(
                    context: context,
                    title: "Set Cache Limit".tl,
                    hintText: "Size in MB".tl,
                    inputValidator: RegExp(r"^\d+$"),
                    onConfirm: (value) {
                      appdata.settings['cacheSize'] = int.parse(value);
                      appdata.saveData();
                      setState(() {});
                      CacheManager().setLimitSize(
                        appdata.settings['cacheSize'],
                      );
                      return null;
                    },
                  );
                },
                actionTitle: 'Set'.tl,
              ),
            ],
          ),
        ],
        if (!widget.storageOnly) ...[
          _SettingsSection(
            title: 'WebDAV Sync',
            common: true,
            icon: Icons.cloud_sync_outlined,
            children: [
              _CallbackSetting(
                title: "Data Sync".tl,
                callback: () async {
                  await showPopUpWidget(context, const _WebdavSetting());
                  if (mounted) setState(() {});
                },
                actionTitle: 'Set'.tl,
              ),
              const _WebdavSyncOptions(showAdvanced: false),
              _SettingsLink(
                title: 'Sync preferences',
                subtitle: 'Local comics, image packs, skipped items and proxy',
                icon: Icons.sync,
                onTap: () => _openSection('Sync preferences'),
              ),
              _CallbackSetting(
                title: "Sync Logs".tl,
                callback: () async {
                  _showSyncLogsDialog(context);
                },
                actionTitle: 'View'.tl,
              ),
              _CallbackSetting(
                title: "WebDAV Comic Library".tl,
                callback: () async {
                  App.rootContext.to(() => const WebdavLibrariesPage());
                },
                actionTitle: 'Set'.tl,
              ),
            ],
          ),
          const _SettingsSection(
            title: 'Sync preferences',
            subtitle: 'Local comics, image packs, skipped items and proxy',
            icon: Icons.sync,
            listed: false,
            children: [_WebdavSyncOptions(showCommon: false)],
          ),
          _SettingsSection(
            title: 'Data import & export',
            common: true,
            icon: Icons.import_export,
            children: [
              _CallbackSetting(
                title: "Export App Data".tl,
                callback: () async {
                  final controller = showLoadingDialog(context);
                  const filename = 'data.venera';
                  Object? error;
                  try {
                    final file = await exportAppData(sync: false);
                    await saveFile(filename: filename, file: file);
                  } catch (e, s) {
                    Log.error('Export Data', e, s);
                    error = e;
                  } finally {
                    controller.close();
                  }
                  if (error != null) _showExportError(error, filename);
                },
                actionTitle: 'Export'.tl,
              ),
              _CallbackSetting(
                title: "Export Translation Results".tl,
                subtitle:
                    "Saves only translated pages. Importing it with Import App Data on another device adds them and leaves that device's other data unchanged."
                        .tl,
                callback: () async {
                  var controller = showLoadingDialog(context);
                  const filename = 'translations.venera';
                  File? file;
                  Object? error;
                  try {
                    file = await exportTranslations();
                  } catch (e, s) {
                    error = e;
                    Log.error("Export Translations", "$e", s);
                  }
                  controller.close();
                  if (error != null) {
                    _showExportError(error, filename);
                    return;
                  }
                  if (file == null) {
                    App.rootContext.showMessage(
                      message: "No translation results to export".tl,
                    );
                    return;
                  }
                  try {
                    await saveFile(filename: filename, file: file);
                  } catch (error, stack) {
                    Log.error('Export Translations', error, stack);
                    _showExportError(error, filename);
                  } finally {
                    file.deleteIgnoreError();
                  }
                },
                actionTitle: 'Export'.tl,
              ),
              ListenableBuilder(
                listenable: ImportTaskManager.instance,
                builder: (context, _) {
                  final manager = ImportTaskManager.instance;
                  final active = manager.currentTasks
                      .where((task) => task.isRunning)
                      .firstOrNull;
                  return _CallbackSetting(
                    title: 'Import App Data'.tl,
                    actionTitle: active == null
                        ? 'Import'.tl
                        : 'View import progress'.tl,
                    callback: () async {
                      if (active != null) {
                        if (active.isRunning) _showImportProgress(active);
                        return;
                      }
                      var file = await selectFile(ext: ['venera', 'picadata']);
                      if (file == null || !mounted) return;
                      var task = manager.startImport(
                        filePath: file.path,
                        fileName: file.name,
                        isPica: file.name.endsWith('picadata'),
                      );
                      if (task == null) {
                        context.showMessage(
                          message: "An import task is already running".tl,
                        );
                        return;
                      }
                      _showImportProgress(task);
                    },
                  );
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}
