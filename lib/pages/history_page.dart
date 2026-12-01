import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/history_tasks.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/pages/reading_statistics_page.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/translations.dart';

const _historyReadFilterList = ['All', 'UnCompleted', 'Completed'];

/// Above this row count, history is loaded in a background isolate so entering
/// the page doesn't jank the navigation transition. See history.dart.
const _asyncHistoryLimit = 500;

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage>
    with SelectionMixin<HistoryPage, History> {
  @override
  void initState() {
    HistoryManager().addListener(onUpdate);
    appdata.settings.addListener(_onSettingsChanged);
    if (HistoryManager().length < _asyncHistoryLimit) {
      // Small dataset: load synchronously now. It's cheap, doesn't jank the
      // transition, and avoids a one-frame loading flash.
      comics = HistoryManager().getAll();
      isLoading = false;
    } else {
      // Large dataset: defer past the first frame and load off the UI thread.
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadAsync());
    }
    super.initState();
  }

  @override
  void dispose() {
    HistoryManager().removeListener(onUpdate);
    appdata.settings.removeListener(_onSettingsChanged);
    searchTextController.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  void _loadAsync() async {
    if (!mounted) return;
    setState(() => isLoading = true);
    try {
      final value = await HistoryManager()
          .getAllAsync()
          .minTime(const Duration(milliseconds: 200));
      if (!mounted) return;
      setState(() {
        comics = value;
        isLoading = false;
      });
    } catch (e, s) {
      Log.error("History", "async load failed: $e", s);
      if (!mounted) return;
      // Don't get stuck on the spinner: fall back to a synchronous load
      // (getAll has its own corruption guard and returns [] on failure).
      setState(() {
        comics = HistoryManager().getAll();
        isLoading = false;
      });
    }
  }

  void onUpdate() {
    setState(() {
      comics = HistoryManager().getAll();
      isLoading = false;
      if (multiSelectMode) {
        selectedItems.removeWhere((comic, _) => !comics.contains(comic));
        if (selectedItems.isEmpty) {
          multiSelectMode = false;
        }
      }
    });
  }

  List<History> comics = [];
  bool isLoading = true;
  var searchTextController = TextEditingController();
  var keyword = "";
  var readFilterSelect = "All";
  var sourceFilterSelect = <String>{};

  @override
  List<History> get selectableItems => filteredComics;

  List<History> get filteredComics {
    return comics.where((comic) {
      if (sourceFilterSelect.isNotEmpty &&
          !sourceFilterSelect.contains(comic.sourceKey)) {
        return false;
      }
      var readCompleted = comic.maxPage != null && comic.page == comic.maxPage;
      if (readFilterSelect == "UnCompleted" && readCompleted) {
        return false;
      }
      if (readFilterSelect == "Completed" && !readCompleted) {
        return false;
      }
      var kw = keyword.trim().toLowerCase();
      if (kw.isEmpty) {
        return true;
      }
      return comic.title.toLowerCase().contains(kw) ||
          comic.subtitle.toLowerCase().contains(kw) ||
          sourceLabel(comic.sourceKey).toLowerCase().contains(kw);
    }).toList();
  }

  List<String> get sourceFilterValues {
    var values = {
      ...comics.map((comic) => comic.sourceKey),
      ...sourceFilterSelect,
    }.toList();
    values.sort((a, b) => sourceLabel(a).compareTo(sourceLabel(b)));
    return values;
  }

  Map<String, List<History>> get groupedFilteredComics {
    var result = <String, List<History>>{};
    for (var comic in filteredComics) {
      result.putIfAbsent(_dateGroupTitle(comic.time), () => []).add(comic);
    }
    return result;
  }

  String _dateGroupTitle(DateTime time) {
    var now = DateTime.now();
    var today = DateUtils.dateOnly(now);
    var day = DateUtils.dateOnly(time);
    if (day == today) {
      return "Today";
    }
    if (day == today.subtract(const Duration(days: 1))) {
      return "Yesterday";
    }
    var startOfWeek = today.subtract(Duration(days: today.weekday - 1));
    if (!day.isBefore(startOfWeek)) {
      return "This Week";
    }
    return "Earlier";
  }

  String sourceLabel(String sourceKey) {
    if (sourceKey == 'local') {
      return 'Local'.tl;
    }
    if (sourceKey.startsWith('Unknown:')) {
      return sourceKey;
    }
    return ComicSource.find(sourceKey)?.name ?? sourceKey;
  }

  void showFilterDialog() {
    var readFilter = readFilterSelect;
    var sourceFilter = {...sourceFilterSelect};
    final sourceValues = sourceFilterValues;
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return ContentDialog(
              title: "Filter".tl,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    title: Text("Filter reading status".tl),
                    trailing: Select(
                      current: readFilter.tl,
                      values: _historyReadFilterList.map((e) => e.tl).toList(),
                      minWidth: 96,
                      onTap: (index) {
                        setDialogState(() {
                          readFilter = _historyReadFilterList[index];
                        });
                      },
                    ),
                  ),
                  ListTile(title: Text("Filter comic source".tl)),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: sourceValues.map((sourceKey) {
                      return CheckboxListTile(
                        title: Text(sourceLabel(sourceKey)),
                        value: sourceFilter.contains(sourceKey),
                        onChanged: (checked) {
                          setDialogState(() {
                            if (checked ?? false) {
                              sourceFilter.add(sourceKey);
                            } else {
                              sourceFilter.remove(sourceKey);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    setDialogState(() {
                      readFilter = "All";
                      sourceFilter.clear();
                    });
                  },
                  child: Text("Reset".tl),
                ),
                FilledButton(
                  onPressed: () {
                    setState(() {
                      readFilterSelect = readFilter;
                      sourceFilterSelect = sourceFilter;
                      selectedItems.removeWhere(
                        (comic, _) => !filteredComics.contains(comic),
                      );
                    });
                    context.pop();
                  },
                  child: Text("Confirm".tl),
                ),
              ],
            );
          },
        );
      },
    );
  }

  bool get _clearSingleHistoryProgress =>
      appdata.settings['clearReadingProgressOnSingleHistoryDelete'] == true;

  String get _keepReadingProgressMessage =>
      'This removes records from the history list only. Reading progress and reading time statistics will be kept.'
          .tl;

  Future<History?> _removeHistory(
    History comic, {
    bool clearProgress = false,
  }) async {
    if (clearProgress) {
      return HistoryManager().clearReadingProgress(comic.id, comic.type);
    } else {
      HistoryManager().hide(comic.id, comic.type);
      return comic;
    }
  }

  void _removeHistoriesWithConfirm(List<History> histories) {
    if (histories.isEmpty) {
      return;
    }
    final clearProgress = histories.length == 1 && _clearSingleHistoryProgress;
    showConfirmDialog(
      context: context,
      title: histories.length == 1
          ? 'Delete 1 history entry?'.tl
          : 'Delete @c history entries?'.tlParams({'c': histories.length}),
      content: clearProgress
          ? 'This removes the record from the history list and clears its reading progress according to your settings. Reading time statistics will be kept.'
                .tl
          : _keepReadingProgressMessage,
      confirmText: histories.length == 1 ? 'Delete record' : 'Delete records',
      destructive: true,
      onConfirm: () async {
        final historiesToRemove = List<History>.from(histories);
        final removedHistories = <History>[];
        exitSelectMode();
        try {
          for (final comic in historiesToRemove) {
            final removed = await _removeHistory(
              comic,
              clearProgress: clearProgress,
            );
            if (removed != null) removedHistories.add(removed);
          }
        } catch (e) {
          if (mounted) context.showMessage(message: e.toString());
          return;
        }
        if (mounted && removedHistories.isNotEmpty) {
          showToast(
            context: context,
            message: clearProgress
                ? 'History and reading progress deleted'.tl
                : "Deleted @c histories".tlParams({
                    "c": removedHistories.length,
                  }),
            actionLabel: 'Undo'.tl,
            onAction: () {
              for (final comic in removedHistories) {
                HistoryManager().addHistory(comic);
              }
            },
          );
        }
      },
    );
  }

  void _removeHistorySwipe(History comic) async {
    History? removed;
    final clearProgress = _clearSingleHistoryProgress;
    try {
      removed = await _removeHistory(comic, clearProgress: clearProgress);
    } catch (e) {
      if (mounted) context.showMessage(message: e.toString());
      return;
    }
    if (mounted && removed != null) {
      final historyToRestore = removed;
      showToast(
        context: context,
        message: clearProgress
            ? 'History and reading progress deleted'.tl
            : "Deleted @c histories".tlParams({"c": 1}),
        actionLabel: 'Undo'.tl,
        onAction: () => HistoryManager().addHistory(historyToRestore),
      );
    }
  }

  void _refreshHistory(History comic) async {
    var result = await HistoryManager().refreshHistoryInfo(comic);
    if (result) {
      if (mounted) {
        App.rootContext.showMessage(message: "Refresh Success".tl);
      }
    } else {
      if (mounted) {
        App.rootContext.showMessage(message: "Refresh Failed".tl);
      }
    }
  }

  void _refreshAllHistories() async {
    HistoryRefreshTaskManager.instance.startRefreshAll();
    App.rootContext.showMessage(message: "Task started".tl);
  }

  void _showClearHistoryDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return ContentDialog(
          title: 'Clear History'.tl,
          compact: true,
          tone: DialogTone.danger,
          content: Text(_keepReadingProgressMessage),
          actions: [
            OutlinedButton(
              onPressed: () {
                HistoryManager().clearUnfavoritedHistory();
                context.pop();
              },
              child: Text('Clear Unfavorited'.tl),
            ),
            FilledButton(
              onPressed: () {
                HistoryManager().clearHistory();
                context.pop();
              },
              child: Text('Clear all history'.tl),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    List<Widget> selectActions = [
      IconButton(
        icon: const Icon(Icons.select_all),
        tooltip: "Select All".tl,
        onPressed: selectAll,
      ),
      IconButton(
        icon: const Icon(Icons.deselect),
        tooltip: "Deselect".tl,
        onPressed: deSelect,
      ),
      IconButton(
        icon: const Icon(Icons.flip),
        tooltip: "Invert Selection".tl,
        onPressed: invertSelection,
      ),
      IconButton(
        icon: const Icon(Icons.delete),
        tooltip: "Delete".tl,
        onPressed: selectedItems.isEmpty
            ? null
            : () => _removeHistoriesWithConfirm(
                List<History>.from(selectedItems.keys),
              ),
      ),
      MenuButton(
        entries: [
          MenuEntry(
            icon: Icons.favorite_border,
            text: "Add to favorites".tl,
            onClick: () {
              if (selectedItems.isEmpty) return;
              addFavorite(List<History>.from(selectedItems.keys));
            },
          ),
          MenuEntry(
            icon: Icons.watch_later_outlined,
            text: "Read later".tl,
            onClick: () async {
              if (selectedItems.isEmpty) return;
              final picked = List<History>.from(selectedItems.keys);
              await ReadLaterManager().addComics(picked);
              exitSelectMode();
              if (mounted) {
                App.rootContext.showMessage(
                  message: "Added to read later".tl,
                );
              }
            },
          ),
          // Hidden while the selection holds a collection, since collections
          // cannot nest. Matches the favorites list.
          if (!selectedItems.keys.any(
            (e) => ComicCollectionStore.isCollectionSourceKey(e.sourceKey),
          ))
            MenuEntry(
              icon: Icons.library_books_outlined,
              text: "Add to collection".tl,
              onClick: () {
                if (selectedItems.isEmpty) return;
                final picked = List<Comic>.from(selectedItems.keys);
                exitSelectMode();
                showAddToCollectionDialog(context, picked);
              },
            ),
        ],
      ),
    ];

    List<Widget> normalActions = [
      IconButton(
        key: const Key('reading-statistics-entry'),
        icon: const Icon(Icons.bar_chart),
        tooltip: 'Reading Statistics'.tl,
        onPressed: () => context.to(() => const ReadingStatisticsPage()),
      ),
      IconButton(
        icon: const Icon(Icons.filter_alt_outlined),
        tooltip: "Filter".tl,
        color: readFilterSelect != "All" || sourceFilterSelect.isNotEmpty
            ? context.colorScheme.primaryContainer
            : null,
        onPressed: showFilterDialog,
      ),
      IconButton(
        icon: const Icon(Icons.checklist),
        tooltip: multiSelectMode ? "Exit Multi-Select".tl : "Multi-Select".tl,
        onPressed: () {
          setState(() {
            multiSelectMode = !multiSelectMode;
          });
        },
      ),
      MenuButton(
        entries: [
          MenuEntry(
            icon: Icons.refresh,
            text: 'Refresh All Histories'.tl,
            onClick: _refreshAllHistories,
          ),
          MenuEntry(
            icon: Icons.delete_sweep_outlined,
            text: 'Clear History'.tl,
            color: context.colorScheme.error,
            onClick: _showClearHistoryDialog,
          ),
        ],
      ),
    ];

    return PopScope(
      canPop: !multiSelectMode,
      onPopInvokedWithResult: (didPop, result) {
        if (multiSelectMode) {
          exitSelectMode();
        }
      },
      child: Scaffold(
        body: SmoothCustomScrollView(
          scrollbarTopPadding: context.padding.top + 56,
          slivers: [
            SliverAppbar(
              leading: Tooltip(
                message: multiSelectMode ? "Cancel".tl : "Back".tl,
                child: IconButton(
                  onPressed: () {
                    if (multiSelectMode) {
                      exitSelectMode();
                    } else {
                      context.pop();
                    }
                  },
                  icon: multiSelectMode
                      ? const Icon(Icons.close)
                      : const Icon(Icons.arrow_back),
                ),
              ),
              title: multiSelectMode
                  ? Text(selectedItems.length.toString())
                  : Text('History'.tl),
              actions: multiSelectMode ? selectActions : normalActions,
            ),
            if (!multiSelectMode)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: AppSearchField(
                    controller: searchTextController,
                    onChanged: (value) {
                      setState(() {
                        keyword = value;
                        selectedItems.removeWhere(
                          (comic, _) => !filteredComics.contains(comic),
                        );
                      });
                    },
                  ),
                ),
              ),
            if (isLoading && comics.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (filteredComics.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    comics.isEmpty ? "No history".tl : "No matching history".tl,
                    style: ts.s16,
                  ),
                ),
              )
            else
              for (var entry in groupedFilteredComics.entries) ...[
                SliverToBoxAdapter(
                  child: Text(
                    entry.key.tl,
                    style: ts.s16,
                  ).paddingHorizontal(16).paddingTop(12).paddingBottom(4),
                ),
                SliverGridComics(
                  comics: entry.value,
                  selections: selectedItems,
                  enableContextMenu: !multiSelectMode,
                  onLongPressed: null,
                  swipeActionBuilder: multiSelectMode
                      ? null
                      : (c) => (
                            start: null,
                            end: SwipePane(
                              dismissOnFullSwipe: true,
                              keepItemOnFullSwipe: _clearSingleHistoryProgress,
                              onFullSwipe: () =>
                                  _removeHistorySwipe(c as History),
                              actions: [
                                SwipeAction(
                                  icon: Icons.delete_outline,
                                  label: 'Delete'.tl,
                                  onPressed: () =>
                                      _removeHistorySwipe(c as History),
                                ),
                              ],
                            ),
                          ),
                  onTap: multiSelectMode
                      ? (c, heroID) {
                          toggleSelect(c as History);
                        }
                      : null,
                  badgeBuilder: (c) {
                    return ComicSource.find(c.sourceKey)?.name;
                  },
                  menuBuilder: (c) {
                    return [
                      MenuEntry(
                        action: MenuAction.select,
                        icon: Icons.checklist,
                        text: 'Multi-Select'.tl,
                        onClick: () => setState(() {
                          multiSelectMode = true;
                          selectedItems[c as History] = true;
                        }),
                      ),
                      MenuEntry(
                        group: MenuGroup.more,
                        icon: Icons.refresh,
                        text: 'Refresh Info'.tl,
                        onClick: () {
                          _refreshHistory(c as History);
                        },
                      ),
                      MenuEntry(
                        action: MenuAction.remove,
                        destructive: true,
                        icon: Icons.delete_outline,
                        text: 'Remove'.tl,
                        color: context.colorScheme.error,
                        onClick: () {
                          _removeHistoriesWithConfirm([c as History]);
                        },
                      ),
                    ];
                  },
                ),
              ],
          ],
        ),
      ),
    );
  }

  String getDescription(History h) {
    var res = "";
    if (h.ep >= 1) {
      res += "Chapter @ep".tlParams({"ep": h.ep});
    }
    if (h.page >= 1) {
      if (h.ep >= 1) {
        res += " - ";
      }
      res += "Page @page".tlParams({"page": h.page});
    }
    return res;
  }
}
