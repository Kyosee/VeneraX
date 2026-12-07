part of 'favorites_page.dart';

enum _NewFolderPosition { first, last, afterCurrent }

/// Open a dialog to create a new favorite folder under [parent] (null for the
/// top level). Returns the created folder's name.
Future<String?> newFolder({String? parent, String? currentFolder}) async {
  String? created;
  await showDialog(
    context: App.rootContext,
    builder: (context) {
      var controller = TextEditingController();
      String? error;
      var manager = LocalFavoritesManager();
      var location = parent;
      var position = _NewFolderPosition.first;
      var canNest =
          manager.supportsFolderNesting &&
          manager.folderTree.ordered.isNotEmpty;

      bool hasCurrentSibling() {
        var tree = manager.folderTree;
        return currentFolder != null &&
            tree.contains(currentFolder) &&
            tree.parentOf(currentFolder) == location;
      }

      void placeCreatedFolder() {
        if (position == _NewFolderPosition.last) return;
        var tree = manager.folderTree;
        var actualParent = tree.parentOf(created!);
        var siblings = [...tree.childrenOf(actualParent)]..remove(created);
        var index = 0;
        if (position == _NewFolderPosition.afterCurrent &&
            actualParent == location &&
            hasCurrentSibling()) {
          index = siblings.indexOf(currentFolder!) + 1;
        }
        siblings.insert(index, created!);
        manager.reorderFolders(actualParent, siblings);
      }

      return StatefulBuilder(
        builder: (context, setState) {
          if (position == _NewFolderPosition.afterCurrent &&
              !hasCurrentSibling()) {
            position = _NewFolderPosition.first;
          }
          return ContentDialog(
            title: "New Folder".tl,
            content: Column(
              children: [
                TextField(
                  controller: controller,
                  decoration: InputDecoration(
                    hintText: "Folder Name".tl,
                    errorText: error,
                  ),
                  onChanged: (s) {
                    if (error != null) {
                      setState(() {
                        error = null;
                      });
                    }
                  },
                ),
                if (canNest)
                  _FolderLocationPicker(
                    value: location,
                    onChanged: (v) => setState(() => location = v),
                  ),
                _FolderPositionPicker(
                  value: position,
                  currentFolder: hasCurrentSibling() ? currentFolder : null,
                  onChanged: (v) => setState(() => position = v),
                ),
              ],
            ).paddingHorizontal(16),
            actions: [
              OutlinedButton(
                child: Text("Import from file".tl),
                onPressed: () async {
                  try {
                    var file = await selectFile(ext: ['json']);
                    if (file == null || !context.mounted) return;
                    var data = await file.readAsBytes();
                    if (!context.mounted) return;
                    created = manager.fromJson(
                      utf8.decode(data),
                      parent: location,
                    );
                    placeCreatedFolder();
                  } catch (e) {
                    Log.error("Import Folder", e.toString());
                    if (!context.mounted) return;
                    context.showMessage(
                      message: created == null
                          ? "Failed to import".tl
                          : "Folder created, but its placement could not be applied."
                                .tl,
                    );
                    if (created == null) return;
                  }
                  context.pop();
                },
              ),
              FilledButton(
                onPressed: () {
                  var e = validateFolderName(controller.text);
                  if (e != null) {
                    setState(() => error = e);
                    return;
                  }
                  try {
                    created = manager.createFolder(controller.text);
                    if (location != null &&
                        manager.supportsFolderNesting &&
                        manager.existsFolder(location!)) {
                      manager.moveFolder(created!, location);
                    }
                    placeCreatedFolder();
                  } catch (err) {
                    Log.error("Create Folder", err.toString());
                    if (created == null) {
                      setState(() => error = err.toString());
                      return;
                    }
                    context.showMessage(
                      message:
                          "Folder created, but its placement could not be applied."
                              .tl,
                    );
                  }
                  context.pop();
                },
                child: Text("Create".tl),
              ),
            ],
          );
        },
      );
    },
  );
  return created;
}

/// [renaming] is the folder being renamed, which may keep its own name in
/// another letter case.
String? validateFolderName(String newFolderName, {String? renaming}) {
  // Folders are tables, and table names ignore letter case.
  var lower = newFolderName.toLowerCase();
  var taken = LocalFavoritesManager().folderNames.any(
        (f) => f != renaming && f.toLowerCase() == lower,
      );
  if (newFolderName.isEmpty) {
    return "Folder name cannot be empty".tl;
  } else if (newFolderName.length > 50) {
    return "Folder name is too long".tl;
  } else if (taken) {
    return "Folder already exists".tl;
  } else if (LocalFavoritesManager.isReservedFolderName(newFolderName)) {
    return "This name is reserved".tl;
  }
  return null;
}

void addFavorite(List<Comic> comics) {
  if (comics.isEmpty) return;
  if (comics.length == 1) {
    final comic = comics.single;
    final type = ComicType.fromKey(comic.sourceKey);
    final source = type.comicSource;
    final manager = LocalFavoritesManager();
    showDialog(
      context: App.rootContext,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 520,
          height: 600,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        "Favorite".tl,
                        style: Theme.of(context).textTheme.titleLarge,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: "Close".tl,
                      onPressed: context.pop,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ComicFavoriteList(
                  cid: comic.id,
                  type: type,
                  isFavorite: null,
                  onFavorite: (_, __) {},
                  favoriteItem: FavoriteItem(
                    id: comic.id,
                    name: comic.title,
                    coverPath: comic.cover,
                    author: comic.subtitle ?? '',
                    type: type,
                    tags: comic.tags ?? [],
                  ),
                  comicSource: source,
                  hasNetwork: source?.favoriteData != null && source!.isLogged,
                  localFolders: manager.folderNames,
                  added: manager.find(comic.id, type),
                  closeOnFavorite: false,
                  favoriteId: comic.favoriteId,
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton(
                    onPressed: context.pop,
                    child: Text("Done".tl),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return;
  }
  var folders = LocalFavoritesManager().folderNames;

  showDialog(
    context: App.rootContext,
    builder: (context) {
      String? selectedFolder = appdata.settings['quickFavorite'];
      // 快速收藏未设置或指向已失效(被删除/改名)的文件夹时,
      // 回退到第一个可用文件夹,避免下拉显示无效旧值或确认时收藏失败。
      if (selectedFolder == null || !folders.contains(selectedFolder)) {
        selectedFolder = folders.isNotEmpty ? folders.first : null;
      }

      var tree = LocalFavoritesManager().folderTree;
      var labels = folders.map(tree.pathLabel).toList();

      return StatefulBuilder(builder: (context, setState) {
        return ContentDialog(
          title: "Select a folder".tl,
          content: ListTile(
            title: Text("Folder".tl),
            trailing: Select(
              current: selectedFolder == null
                  ? null
                  : tree.pathLabel(selectedFolder!),
              values: labels,
              minWidth: 112,
              onTap: (v) {
                setState(() {
                  selectedFolder = folders[v];
                });
              },
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () {
                if (selectedFolder != null) {
                  var added = 0;
                  for (var comic in comics) {
                    var ok = LocalFavoritesManager().addComic(
                      selectedFolder!,
                      FavoriteItem(
                        id: comic.id,
                        name: comic.title,
                        coverPath: comic.cover,
                        author: comic.subtitle ?? '',
                        type: ComicType.fromKey(comic.sourceKey),
                        tags: comic.tags ?? [],
                      ),
                    );
                    if (ok) added++;
                  }
                  context.pop();
                  App.rootContext.showMessage(
                    message: added == 0
                        ? "Already in favorites".tl
                        : added == comics.length
                            ? "Added to favorites".tl
                            : "Added @c comics to favorites"
                                .tlParams({"c": added}),
                  );
                }
              },
              child: Text("Confirm".tl),
            ),
          ],
        );
      });
    },
  );
}

Future<void> updateComicsInfo(BuildContext context, String folder) {
  final manager = HistoryRefreshTaskManager.instance;
  final task = manager.startFavoriteFolder(folder);
  return showDialog<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: manager,
      builder: (context, _) => ContentDialog(
        title: "Update Comics Info".tl,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(
              value: task.isRunning && task.total == 0 ? null : task.progress,
            ),
            const SizedBox(height: 8),
            Text("${task.checked}/${task.total}"),
            if (task.failed > 0) Text("${'Failed'.tl} · ${task.failed}"),
            if (task.errors.isNotEmpty && task.checked == 0)
              Text(task.errors.first),
          ],
        ).paddingHorizontal(16),
        actions: [
          if (task.isRunning) ...[
            TextButton(
              onPressed: () {
                manager.cancel(task.id);
                Navigator.pop(context);
              },
              child: Text("Cancel".tl),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text("Background".tl),
            ),
          ] else
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text("OK".tl),
            ),
        ],
      ),
    ),
  );
}

/// Reorders the subfolders of [parent] (null for the top level).
Future<void> sortFolders([String? parent]) async {
  var folders = [...LocalFavoritesManager().folderTree.childrenOf(parent)];

  await showPopUpWidget(
    App.rootContext,
    StatefulBuilder(builder: (context, setState) {
      return PopUpWidgetScaffold(
        title: "Sort".tl,
        tailing: [
          Tooltip(
            message: "Help".tl,
            child: IconButton(
              icon: const Icon(Icons.help_outline),
              onPressed: () {
                showInfoDialog(
                  context: context,
                  title: "Reorder".tl,
                  content: "Long press and drag to reorder.".tl,
                );
              },
            ),
          )
        ],
        body: ReorderableListView.builder(
          onReorderItem: (oldIndex, newIndex) {
            setState(() {
              var item = folders.removeAt(oldIndex);
              folders.insert(newIndex, item);
            });
          },
          itemCount: folders.length,
          itemBuilder: (context, index) {
            return ListTile(
              key: ValueKey(folders[index]),
              title: Text(folders[index]),
            );
          },
        ),
      );
    }),
  );

  LocalFavoritesManager().reorderFolders(parent, folders);
}

Future<void> importNetworkFolder(
  String source,
  int updatePageNum,
  String? folder,
  String? folderID,
) async {
  var comicSource = ComicSource.find(source);
  if (comicSource == null) {
    return;
  }
  if (folder != null && folder.isEmpty) {
    folder = null;
  }
  var resultName = folder ?? comicSource.name;
  var exists = LocalFavoritesManager().existsFolder(resultName);
  if (exists) {
    if (!LocalFavoritesManager()
        .isLinkedToNetworkFolder(resultName, source, folderID ?? "")) {
      App.rootContext.showMessage(message: "Folder already exists".tl);
      return;
    }
  }
  if (!exists) {
    LocalFavoritesManager().createFolder(resultName);
    LocalFavoritesManager().linkFolderToNetwork(
      resultName,
      source,
      folderID ?? "",
    );
  }
  bool isOldToNewSort = comicSource.favoriteData?.isOldToNewSort ?? false;
  var current = 0;
  int receivedComics = 0;
  int requestCount = 0;
  var isFinished = false;
  int maxPage = 1;
  List<FavoriteItem> comics = [];
  String? next;
  // 如果是从旧到新, 先取一下maxPage
  if (isOldToNewSort) {
    var res = await comicSource.favoriteData?.loadComic!(1, folderID);
    maxPage = res?.subData ?? 1;
  }
  Future<void> fetchNext() async {
    var retry = 3;
    while (updatePageNum > requestCount && !isFinished) {
      try {
        if (comicSource.favoriteData?.loadComic != null) {
          // 从旧到新的情况下, 假设有10页, 更新3页, 则从第8页开始, 8, 9, 10 三页
          next ??=
              isOldToNewSort ? (maxPage - updatePageNum + 1).toString() : '1';
          var page = int.parse(next!);
          var res = await comicSource.favoriteData!.loadComic!(page, folderID);
          var count = 0;
          receivedComics += res.data.length;
          for (var c in res.data) {
            if (!LocalFavoritesManager()
                .comicExists(resultName, c.id, ComicType(source.hashCode))) {
              count++;
              comics.add(FavoriteItem(
                id: c.id,
                name: c.title,
                coverPath: c.cover,
                type: ComicType(source.hashCode),
                author: c.subtitle ?? '',
                tags: c.tags ?? [],
              ));
            }
          }
          requestCount++;
          current += count;
          if (res.data.isEmpty || res.subData == page) {
            isFinished = true;
            next = null;
          } else {
            next = (page + 1).toString();
          }
        } else if (comicSource.favoriteData?.loadNext != null) {
          var res = await comicSource.favoriteData!.loadNext!(next, folderID);
          var count = 0;
          receivedComics += res.data.length;
          for (var c in res.data) {
            if (!LocalFavoritesManager()
                .comicExists(resultName, c.id, ComicType(source.hashCode))) {
              count++;
              comics.add(FavoriteItem(
                id: c.id,
                name: c.title,
                coverPath: c.cover,
                type: ComicType(source.hashCode),
                author: c.subtitle ?? '',
                tags: c.tags ?? [],
              ));
            }
          }
          requestCount++;
          current += count;
          if (res.data.isEmpty || res.subData == null) {
            isFinished = true;
            next = null;
          } else {
            next = res.subData;
          }
        } else {
          throw "Unsupported source";
        }
        return;
      } catch (e) {
        retry--;
        if (retry == 0) {
          rethrow;
        }
        continue;
      }
    }
    // 跳出循环, 表示已经完成, 强制为 true, 避免死循环
    isFinished = true;
  }

  bool isCanceled = false;
  String? errorMsg;
  bool isErrored() => errorMsg != null;

  void Function()? updateDialog;
  void Function()? closeDialog;

  showDialog(
    context: App.rootContext,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setState) {
          updateDialog = () => setState(() {});
          closeDialog = () => Navigator.pop(context);
          return ContentDialog(
            title: isFinished
                ? "Finished".tl
                : isErrored()
                    ? "Error".tl
                    : "Importing".tl,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: isFinished ? 1 : null,
                ),
                const SizedBox(height: 4),
                Text("Imported @a comics, loaded @b pages, received @c comics"
                    .tlParams({
                  "a": current,
                  "b": requestCount,
                  "c": receivedComics,
                })),
                const SizedBox(height: 4),
                if (isErrored()) Text("Error: $errorMsg"),
              ],
            ).paddingHorizontal(16),
            actions: [
              Button.filled(
                color: (isFinished || isErrored())
                    ? null
                    : context.colorScheme.error,
                onPressed: () {
                  isCanceled = true;
                  context.pop();
                },
                child: (isFinished || isErrored())
                    ? Text("OK".tl)
                    : Text("Cancel".tl),
              ),
            ],
          );
        },
      );
    },
  ).then((_) {
    isCanceled = true;
  });

  while (!isFinished && !isCanceled) {
    try {
      await fetchNext();
      updateDialog?.call();
    } catch (e) {
      errorMsg = e.toString();
      updateDialog?.call();
      break;
    }
  }
  try {
    if (appdata.settings['newFavoriteAddTo'] == "start" && !isOldToNewSort) {
      // 如果是插到最前, 并且是从新到旧, 反转一下
      comics = comics.reversed.toList();
    }
    for (var c in comics) {
      LocalFavoritesManager().addComic(resultName, c);
    }
    // 延迟一点, 让用户看清楚到底新增了多少
    await Future.delayed(const Duration(milliseconds: 500));
    closeDialog?.call();
  } catch (e, stackTrace) {
    Log.error("Unhandled Exception", e.toString(), stackTrace);
  }
}
