import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/webdav_library_store.dart';
import 'package:venera/network/webdav_library.dart';
import 'package:venera/tv/pages/tv_lan_config_page.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/tv/widgets/tv_comic_grid.dart';
import 'package:venera/utils/import_comic.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';

/// 100% TV-native WebDAV Comic Library browser supporting multi-library
/// switching, poster grids, and archive import without touching mobile pages.
class TvWebdavLibraryView extends StatefulWidget {
  const TvWebdavLibraryView({
    super.key,
    required this.contentFocusNode,
    required this.onMoveLeftEdge,
    required this.refreshSignal,
    this.initialLibraryId,
    this.returnIdentity,
    this.returnFocusNode,
    this.onRememberCard,
    this.onReturnCardBuilt,
  });

  final FocusNode contentFocusNode;
  final VoidCallback onMoveLeftEdge;
  final int refreshSignal;
  final String? initialLibraryId;
  final (dynamic, String)? returnIdentity;
  final FocusNode? returnFocusNode;
  final ValueChanged<TvComicEntry>? onRememberCard;
  final VoidCallback? onReturnCardBuilt;

  @override
  State<TvWebdavLibraryView> createState() => _TvWebdavLibraryViewState();
}

class _TvWebdavLibraryViewState extends State<TvWebdavLibraryView> {
  String? _selectedId;
  bool _loading = false;
  String? _error;
  List<TvComicEntry> _comicEntries = const [];
  List<WebdavEntry> _archives = const [];
  bool _downloadingArchive = false;

  @override
  void initState() {
    super.initState();
    _selectedId = widget.initialLibraryId;
    _syncSelectionAndLoad();
  }

  @override
  void didUpdateWidget(covariant TvWebdavLibraryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialLibraryId != null &&
        widget.initialLibraryId != oldWidget.initialLibraryId) {
      _selectedId = widget.initialLibraryId;
      _syncSelectionAndLoad();
    } else if (oldWidget.refreshSignal != widget.refreshSignal) {
      _syncSelectionAndLoad();
    }
  }

  void _syncSelectionAndLoad() {
    final libs = WebdavLibraryStore.visible();
    if (libs.isEmpty) {
      setState(() {
        _selectedId = null;
        _comicEntries = const [];
        _archives = const [];
        _error = null;
        _loading = false;
      });
      return;
    }
    if (_selectedId == null || !libs.any((e) => e.id == _selectedId)) {
      _selectedId = libs.first.id;
    }
    _loadCurrent();
  }

  Future<void> _loadCurrent() async {
    final id = _selectedId;
    if (id == null) return;
    final config = WebdavLibraryStore.find(id);
    final client = WebdavLibraryClient.forId(id);
    if (config == null || client == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await client.listEntries(null);
    if (!mounted || _selectedId != id) return;
    if (res.error) {
      setState(() {
        _loading = false;
        _error = res.errorMessage;
        _comicEntries = const [];
        _archives = const [];
      });
      return;
    }
    final comics = res.data
        .where((e) => !e.isArchiveFile)
        .map(
          (e) => Comic(
            e.name,
            'cover.jpg',
            e.comicId,
            null,
            null,
            '',
            config.sourceKey,
            null,
            null,
          ),
        );
    final resolved = await TvComicEntry.resolveAll(comics);
    if (!mounted || _selectedId != id) return;
    setState(() {
      _loading = false;
      _comicEntries = resolved;
      _archives = res.data.where((e) => e.isArchiveFile).toList();
    });
  }

  Future<void> _importArchive(WebdavEntry entry) async {
    final id = _selectedId;
    if (id == null || _downloadingArchive) return;
    final client = WebdavLibraryClient.forId(id);
    if (client == null) return;
    setState(() => _downloadingArchive = true);
    final dir = Directory(FilePath.join(App.cachePath, 'webdav_archive'));
    await dir.create(recursive: true);
    final savePath = FilePath.join(dir.path, entry.name);
    if (!mounted) return;
    context.showMessage(message: '${"Downloading".tl}: ${entry.name}');
    try {
      final res = await client.downloadArchive(entry.path, savePath);
      if (!mounted) return;
      if (res.error) {
        context.showMessage(message: res.errorMessage ?? 'Download failed'.tl);
        return;
      }
      await ImportComic(copyToLocal: true).cbzFile(File(savePath));
      if (mounted) context.showMessage(message: 'Import completed'.tl);
    } catch (e) {
      if (mounted) context.showMessage(message: e.toString());
    } finally {
      File(savePath).deleteIgnoreError();
      if (mounted) setState(() => _downloadingArchive = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final libs = WebdavLibraryStore.visible();
    final colors = Theme.of(context).colorScheme;
    if (libs.isEmpty) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Container(
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.cloud_off_rounded,
                    size: 42,
                    color: colors.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No WebDAV comic libraries configured'.tl,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Use your phone on the same Wi-Fi to add a NAS / Alist / WebDAV comic folder.'
                        .tl,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  TvFocusButton(
                    focusNode: widget.contentFocusNode,
                    icon: Icons.qr_code_2_rounded,
                    label: 'LAN Phone Setup'.tl,
                    variant: TvButtonVariant.primary,
                    onPressed: () => context.to(
                      () =>
                          TvLanConfigPage(onConfigured: _syncSelectionAndLoad),
                    ),
                    onKeyEvent: (_, event) {
                      if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                          event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                        widget.onMoveLeftEdge();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
              children: [
                for (var i = 0; i < libs.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  TvFocusChip(
                    focusNode: i == 0 ? widget.contentFocusNode : null,
                    label: libs[i].displayName,
                    icon: Icons.cloud_outlined,
                    selected: libs[i].id == _selectedId,
                    onPressed: () {
                      setState(() => _selectedId = libs[i].id);
                      _loadCurrent();
                    },
                    onKeyEvent: (_, event) {
                      if (i == 0 &&
                          (event is KeyDownEvent || event is KeyRepeatEvent) &&
                          event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                        widget.onMoveLeftEdge();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                  ),
                ],
                const SizedBox(width: 10),
                TvFocusChip(
                  label: 'Refresh'.tl,
                  icon: Icons.refresh_rounded,
                  onPressed: _loading ? null : _loadCurrent,
                ),
                const SizedBox(width: 10),
                TvFocusChip(
                  label: 'LAN Phone Setup'.tl,
                  icon: Icons.qr_code_2_rounded,
                  onPressed: () => context.to(
                    () => TvLanConfigPage(onConfigured: _syncSelectionAndLoad),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
        if (_loading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (_error != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_error!, style: Theme.of(context).textTheme.bodyLarge),
                  const SizedBox(height: 14),
                  TvFocusButton(
                    icon: Icons.refresh_rounded,
                    label: 'Retry'.tl,
                    variant: TvButtonVariant.primary,
                    onPressed: _loadCurrent,
                  ),
                ],
              ),
            ),
          )
        else if (_comicEntries.isEmpty && _archives.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                'No comics'.tl,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          )
        else ...[
          if (_comicEntries.isNotEmpty)
            TvComicSliverGrid(
              items: _comicEntries,
              returnIdentity: widget.returnIdentity,
              returnFocusNode: widget.returnFocusNode,
              onReturnCardBuilt: widget.onReturnCardBuilt,
              onMoveLeftEdge: widget.onMoveLeftEdge,
              onActivate: (item) => TvComicActions.openDetails(
                context,
                item,
                onBeforeNavigate: () => widget.onRememberCard?.call(item),
              ),
              onMore: (item) => TvComicActions.showCardMenu(context, item),
            ),
          if (_archives.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 16, 4, 10),
                child: Text(
                  'Archives'.tl,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            SliverList.separated(
              itemCount: _archives.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, idx) {
                final arc = _archives[idx];
                return TvFocusButton(
                  expand: true,
                  icon: Icons.archive_outlined,
                  label: arc.name,
                  subtitle: _downloadingArchive
                      ? 'Downloading'.tl
                      : 'Download & import to local comics'.tl,
                  onPressed: _downloadingArchive
                      ? null
                      : () => _importArchive(arc),
                );
              },
            ),
          ],
        ],
      ],
    );
  }
}
