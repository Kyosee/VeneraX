import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_state_repository.dart';
import 'package:venera/foundation/image_translation/comic_glossary.dart';
import 'package:venera/foundation/image_translation/glossary_file.dart';
import 'package:venera/foundation/image_translation/translation_config.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/image_translation/llm_translator.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/io.dart';

part 'glossary_import.dart';

/// Per-comic glossary editor: lists the name/proper-noun translations the
/// model learned while translating this comic, and lets the user correct a
/// wrong rendering, add a term, or delete one. Edits take effect on the next
/// page/chapter without a full re-translate, so a name established wrongly on
/// an early page can be fixed in place.
class GlossaryEditorPage extends StatefulWidget {
  const GlossaryEditorPage({
    super.key,
    required this.cid,
    required this.sourceKey,
    required this.title,
  });

  final String cid;
  final String sourceKey;
  final String title;

  @override
  State<GlossaryEditorPage> createState() => _GlossaryEditorPageState();
}

class _GlossaryEditorPageState extends State<GlossaryEditorPage> {
  late List<MapEntry<String, String>> _entries;
  late List<String> _blocked;
  final _service = ImageTranslationService.instance;
  final _titles = <String, String>{};
  final _covers = <String, ({String cover, LocalComic? localComic})>{};
  bool _busy = false;
  String _search = '';
  final _searchController = TextEditingController();
  final _importSearchController = TextEditingController();
  String get _comicKey => '${widget.cid}@${widget.sourceKey}';

  @override
  void initState() {
    super.initState();
    _reload();
    _service.addListener(_onUpdate);
    _titles[_comicKey] = widget.title;
    _loadTitles();
  }

  @override
  void dispose() {
    _service.removeListener(_onUpdate);
    _searchController.dispose();
    _importSearchController.dispose();
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(_reload);
  }

  void _loadTitles() {
    if (TranslationStore().isInitialized) {
      for (final comic in TranslationStore().comics) {
        final key = '${comic.comicId}@${comic.sourceKey}';
        if (comic.title.isNotEmpty) _titles[key] = comic.title;
        _covers[key] = (cover: comic.cover, localComic: null);
      }
    }
    if (!App.isInitialized) return;
    for (final key in _service.glossaryComicKeys) {
      final split = key.lastIndexOf('@');
      if (split < 1) continue;
      final state = const ComicStateRepository().load(
        key.substring(split + 1),
        key.substring(0, split),
      );
      if (state.title?.isNotEmpty == true) _titles[key] = state.title!;
      _covers[key] = (
        cover: state.cover?.isNotEmpty == true
            ? state.cover!
            : _covers[key]?.cover ?? '',
        localComic: state.localComic,
      );
    }
  }

  String _titleFor(String key) => _titles[key] ?? key;

  Future<void> _change(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        context.showMessage(
          message: error is FormatException
              ? error.message.tl
              : 'Could not save glossary. Existing terms were kept.'.tl,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseImport() async {
    final fromFile = await showDialog<bool>(
      context: context,
      builder: (context) => ContentDialog(
        title: 'Import glossary'.tl,
        icon: Icons.input_rounded,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.library_books_outlined),
              title: Text('From another comic'.tl),
              onTap: () => Navigator.pop(context, false),
            ),
            ListTile(
              leading: const Icon(Icons.file_open_outlined),
              title: Text('From a file'.tl),
              subtitle: const Text('JSON · CSV · TSV · TXT'),
              onTap: () => Navigator.pop(context, true),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel'.tl),
          ),
        ],
      ),
    );
    if (!mounted || fromFile == null) return;
    if (fromFile) {
      await _importFile();
    } else {
      await _importComic();
    }
  }

  Future<void> _importComic() async {
    _loadTitles();
    final currentMembers = _service.glossaryMembers(
      widget.cid,
      widget.sourceKey,
    );
    final comics = <_GlossaryComic>[];
    for (final key in _service.glossaryComicKeys) {
      final split = key.lastIndexOf('@');
      if (split < 1 || currentMembers.contains(key)) continue;
      final sourceKey = key.substring(split + 1);
      if (_service.glossaryOf(key.substring(0, split), sourceKey).isEmpty) {
        continue;
      }
      comics.add(
        _GlossaryComic(
          key,
          _titleFor(key),
          ComicSource.find(sourceKey)?.name ?? sourceKey,
          cover: _covers[key]?.cover ?? '',
          localComic: _covers[key]?.localComic,
        ),
      );
    }
    comics.sort((a, b) => a.title.compareTo(b.title));
    var query = '';
    _importSearchController.clear();
    final selected = await showDialog<_GlossaryComic>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => ContentDialog(
          title: 'From another comic'.tl,
          icon: Icons.library_books_outlined,
          content: SizedBox(
            width: 480,
            height: math.min(400, MediaQuery.sizeOf(context).height * .5),
            child: ListView(
              children: [
                Text(
                  'This list includes every comic with saved terms, even when AI translation is off or translated pages were deleted. The Translation Library shows current translations and comics with AI translation enabled.'
                      .tl,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _importSearchController,
                  decoration: InputDecoration(labelText: 'Search'.tl),
                  onChanged: (value) =>
                      update(() => query = value.toLowerCase()),
                ),
                if (comics.isEmpty)
                  Center(child: Text('No other glossaries available'.tl))
                else
                  for (final comic in comics.where(
                    (comic) => '${comic.title} ${comic.source} ${comic.key}'
                        .toLowerCase()
                        .contains(query),
                  ))
                    ListTile(
                      leading: _comicCover(comic),
                      title: Text(
                        comic.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${comic.source} · ${comic.cid}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            (ImageTranslationService.isEnabledForComic(
                                      comic.cid,
                                      comic.sourceKey,
                                    )
                                    ? 'AI translation on'
                                    : 'AI translation off · glossary kept')
                                .tl,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
                      ),
                      onTap: () => Navigator.pop(context, comic),
                    ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancel'.tl),
            ),
          ],
        ),
      ),
    );
    if (!mounted || selected == null) return;
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _GlossaryImportDialog(
        cid: widget.cid,
        sourceKey: widget.sourceKey,
        titleFor: _titleFor,
        fromComic: selected,
        sourceTitle: selected.title,
      ),
    );
  }

  Widget _comicCover(_GlossaryComic comic) {
    final placeholder = ColoredBox(
      color: context.colorScheme.surfaceContainerHighest,
      child: Center(
        child: Icon(Icons.book_outlined, color: context.colorScheme.outline),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        width: 42,
        height: 56,
        child: Image(
          image: comicDetailCoverProvider(
            sourceKey: comic.sourceKey,
            id: comic.cid,
            cover: comic.cover,
            localComic: comic.localComic,
          ),
          fit: BoxFit.cover,
          frameBuilder: (_, child, frame, wasSynchronouslyLoaded) =>
              wasSynchronouslyLoaded || frame != null ? child : placeholder,
          errorBuilder: (_, error, stackTrace) => placeholder,
        ),
      ),
    );
  }

  Future<void> _importFile() async {
    try {
      final file = await selectFile(ext: GlossaryFile.extensions);
      if (file == null || !mounted) return;
      if (await File(file.path).length() > GlossaryFile.maxBytes) {
        throw const FormatException('Glossary file is too large');
      }
      final parsed = GlossaryFile.decode(
        await file.readAsBytes(),
        file.name.split('.').last.toLowerCase(),
      );
      if (!mounted) return;
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _GlossaryImportDialog(
          cid: widget.cid,
          sourceKey: widget.sourceKey,
          titleFor: _titleFor,
          file: parsed,
          sourceTitle: file.name,
        ),
      );
    } catch (error) {
      if (mounted) {
        context.showMessage(
          message: error is FormatException
              ? error.message.tl
              : 'Could not read glossary file'.tl,
        );
      }
    }
  }

  Future<void> _export() async {
    final format = await showDialog<String>(
      context: context,
      builder: (context) => ContentDialog(
        title: 'Export glossary'.tl,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final extension in GlossaryFile.extensions)
              ListTile(
                title: Text(extension.toUpperCase()),
                onTap: () => Navigator.pop(context, extension),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel'.tl),
          ),
        ],
      ),
    );
    if (!mounted || format == null) return;
    final languages = _service.glossaryLanguages(widget.cid, widget.sourceKey);
    try {
      final text = GlossaryFile.encode(
        _service.glossaryOf(widget.cid, widget.sourceKey),
        format,
        sourceLang: languages.source,
        targetLang: languages.target,
      );
      final saved = await saveFile(
        data: Uint8List.fromList(utf8.encode(text)),
        filename: 'glossary.$format',
      );
      if (mounted && saved) {
        context.showMessage(message: 'Glossary exported'.tl);
      }
    } catch (_) {
      if (mounted) context.showMessage(message: 'Could not export glossary'.tl);
    }
  }

  Future<void> _help() async {
    const examples = {
      'JSON':
          '{"version":1,"sourceLang":"ja","targetLang":"zh","terms":{"まひろ":"真寻","みはり":"美波里"}}',
      'CSV': 'source,translation\nまひろ,真寻\nみはり,美波里',
      'TSV': 'source\ttranslation\nまひろ\t真寻\nみはり\t美波里',
      'TXT': 'まひろ = 真寻\nみはり = 美波里',
    };
    await showDialog<void>(
      context: context,
      builder: (context) => ContentDialog(
        title: 'Glossary file formats'.tl,
        content: SizedBox(
          width: 500,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Use UTF-8 JSON, CSV, TSV or TXT, up to 2 MiB. A glossary holds up to 10,000 short terms; each source and translation is at most 16 characters. Sentences, URLs, control characters and numeric-only source terms are rejected.'
                    .tl,
              ),
              const SizedBox(height: 12),
              Text(
                'JSON accepts a source-to-translation object or the version 1 format below. CSV and TSV require a source,translation header (use a tab for TSV). TXT has no header: use one source=translation or source<Tab>translation pair per line. Blank lines are ignored.'
                    .tl,
              ),
              Text(
                'Language fields are optional and checked when present. Conflicting duplicate terms must be corrected before import. Blocked terms are not exported.'
                    .tl,
              ),
              for (final entry in examples.entries) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        entry.key,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy'.tl,
                      icon: const Icon(Icons.copy_outlined),
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: entry.value),
                        );
                        if (context.mounted) {
                          context.showMessage(message: 'Copied'.tl);
                        }
                      },
                    ),
                  ],
                ),
                SelectableText(entry.value),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close'.tl),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmTableAction(bool detach) async {
    final members = _service.glossaryMembers(widget.cid, widget.sourceKey);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => ContentDialog(
        title: (detach ? 'Detach shared glossary' : 'Clear glossary').tl,
        tone: detach ? DialogTone.info : DialogTone.danger,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              (detach
                      ? 'This comic keeps a copy of the terms and blocked terms. Other linked comics stay unchanged.'
                      : 'All terms in this glossary will be removed. Blocked terms and saved translations are kept.')
                  .tl,
            ),
            if (!detach) ...[
              const SizedBox(height: 8),
              Text('Affected comics'.tl),
              for (final key in members) Text('• ${_titleFor(key)}'),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Confirm'.tl),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _change(
      () => detach
          ? _service.detachGlossary(widget.cid, widget.sourceKey)
          : _service.clearGlossary(
              widget.cid,
              widget.sourceKey,
              expectedMembers: members,
            ),
    );
  }

  void _reload() {
    var service = ImageTranslationService.instance;
    _entries = service
        .glossaryOf(widget.cid, widget.sourceKey)
        .entries
        .toList();
    _blocked = service.blockedTermsOf(widget.cid, widget.sourceKey);
  }

  Future<void> _editEntry({String? source, String? translation}) async {
    final sourceController = TextEditingController(text: source ?? '');
    final translationController = TextEditingController(
      text: translation ?? '',
    );
    final isNew = source == null;
    var saving = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, update) => PopScope(
          canPop: !saving,
          child: ContentDialog(
            title: (isNew ? 'Add term' : 'Edit term').tl,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: sourceController,
                  enabled: isNew && !saving,
                  decoration: InputDecoration(
                    labelText: 'Original'.tl,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: translationController,
                  enabled: !saving,
                  decoration: InputDecoration(
                    labelText: 'Translation'.tl,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialogContext),
                child: Text('Cancel'.tl),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final src = sourceController.text.trim();
                        final dst = translationController.text.trim();
                        if (src.isEmpty || dst.isEmpty) {
                          dialogContext.showMessage(
                            message: 'Both fields are required'.tl,
                          );
                          return;
                        }
                        update(() => saving = true);
                        try {
                          final ok = await _service.setGlossaryEntry(
                            widget.cid,
                            widget.sourceKey,
                            src,
                            dst,
                          );
                          if (!dialogContext.mounted) return;
                          if (ok) {
                            Navigator.pop(dialogContext);
                          } else {
                            dialogContext.showMessage(
                              message:
                                  'Term rejected: too long, or the glossary is full'
                                      .tl,
                            );
                          }
                        } catch (error) {
                          if (dialogContext.mounted) {
                            dialogContext.showMessage(
                              message: error is FormatException
                                  ? error.message.tl
                                  : 'Could not save glossary. Existing terms were kept.'
                                        .tl,
                            );
                          }
                        } finally {
                          if (dialogContext.mounted) {
                            update(() => saving = false);
                          }
                        }
                      },
                child: Text('Save'.tl),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _removeEntry(String source, {bool block = false}) {
    _change(
      () => ImageTranslationService.instance.removeGlossaryEntry(
        widget.cid,
        widget.sourceKey,
        source,
        block: block,
      ),
    );
  }

  void _unblock(String source) {
    _change(
      () => ImageTranslationService.instance.unblockTerm(
        widget.cid,
        widget.sourceKey,
        source,
      ),
    );
  }

  /// Delete vs block: a plain delete lets the term be re-learned next time the
  /// model reports it; blocking bans it for good. Ask which the user wants.
  Future<void> _confirmRemove(String source) async {
    await showDialog(
      context: context,
      builder: (context) => ContentDialog(
        title: "Remove term".tl,
        compact: true,
        tone: DialogTone.danger,
        content: Text(
          "Delete only, or block it so it's never added again?".tl,
        ).paddingHorizontal(16),
        actions: [
          OutlinedButton(onPressed: context.pop, child: Text("Cancel".tl)),
          OutlinedButton(
            onPressed: () {
              context.pop();
              _removeEntry(source);
            },
            child: Text("Delete".tl),
          ),
          FilledButton(
            onPressed: () {
              context.pop();
              _removeEntry(source, block: true);
            },
            child: Text("Block".tl),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final paused = !_service.isGlossaryLanguageCompatible(
      widget.cid,
      widget.sourceKey,
    );
    final canEdit = !_busy && !paused;
    final entries = _entries
        .where(
          (entry) =>
              '${entry.key} ${entry.value}'.toLowerCase().contains(_search),
        )
        .toList();
    final blocked = _blocked
        .where((term) => term.toLowerCase().contains(_search))
        .toList();
    return Scaffold(
      appBar: Appbar(
        title: Text("Glossary".tl),
        actions: [
          Tooltip(
            message: "Add term".tl,
            child: IconButton(
              icon: const Icon(Icons.add),
              onPressed: canEdit ? () => _editEntry() : null,
            ),
          ),
          IconButton(
            tooltip: 'Import glossary'.tl,
            icon: const Icon(Icons.input_rounded),
            onPressed: _busy ? null : _chooseImport,
          ),
          PopupMenuButton<String>(
            tooltip: 'More'.tl,
            enabled: !_busy,
            onSelected: (value) {
              switch (value) {
                case 'export':
                  _export();
                case 'help':
                  _help();
                case 'detach':
                  _confirmTableAction(true);
                case 'clear':
                  _confirmTableAction(false);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'export',
                enabled: _entries.isNotEmpty,
                child: Text('Export glossary'.tl),
              ),
              PopupMenuItem(
                value: 'help',
                child: Text('Glossary file formats'.tl),
              ),
              if (_service
                      .glossaryMembers(widget.cid, widget.sourceKey)
                      .length >
                  1)
                PopupMenuItem(
                  value: 'detach',
                  child: Text('Detach shared glossary'.tl),
                ),
              PopupMenuItem(
                value: 'clear',
                enabled: canEdit && _entries.isNotEmpty,
                child: Text('Clear glossary'.tl),
              ),
            ],
          ),
        ],
      ),
      body: ListView.builder(
        itemCount:
            1 + entries.length + (blocked.isEmpty ? 0 : blocked.length + 1),
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '@count / @limit terms'.tlParams({
                          'count': _entries.length,
                          'limit': ComicGlossaries.maxEntries,
                        }),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Each translation request sends only matching terms from its original text, up to 80. Longer and more frequent matches take priority; all other terms stay saved.'
                            .tl,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      TextField(
                        controller: _searchController,
                        decoration: InputDecoration(
                          labelText: 'Search'.tl,
                          prefixIcon: const Icon(Icons.search),
                        ),
                        onChanged: (value) => setState(
                          () => _search = value.trim().toLowerCase(),
                        ),
                      ),
                    ],
                  ),
                ),
                if (paused)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'This comic uses different translation languages. Its shared glossary is paused until the languages match or you detach it.'
                          .tl,
                      style: TextStyle(color: context.colorScheme.error),
                    ),
                  ),
                if (_service
                        .glossaryMembers(widget.cid, widget.sourceKey)
                        .length >
                    1)
                  ExpansionTile(
                    title: Text(
                      'Shared by @count comics'.tlParams({
                        'count': _service
                            .glossaryMembers(widget.cid, widget.sourceKey)
                            .length,
                      }),
                    ),
                    subtitle: Text(
                      'Edits, learned terms and blocked terms apply to every linked comic.'
                          .tl,
                    ),
                    children: [
                      for (final key in _service.glossaryMembers(
                        widget.cid,
                        widget.sourceKey,
                      ))
                        ListTile(title: Text(_titleFor(key))),
                    ],
                  ),
                if (_entries.isEmpty && _blocked.isEmpty)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        LlmTranslator.activeIsPublicFree
                            ? "Google Translate does not use the glossary. Switch to an AI model to keep names consistent."
                                  .tl
                            : "No glossary terms yet".tl,
                        style: ts.s16.withColor(context.colorScheme.outline),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                else if (LlmTranslator.activeIsPublicFree)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      "Google Translate does not use the glossary. Switch to an AI model to keep names consistent."
                          .tl,
                      style: ts.s14.withColor(context.colorScheme.outline),
                    ),
                  ),
              ],
            );
          }
          index--;
          if (index < entries.length) {
            final entry = entries[index];
            return ListTile(
              title: Text(entry.key),
              subtitle: Text(entry.value),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: canEdit
                        ? () => _editEntry(
                            source: entry.key,
                            translation: entry.value,
                          )
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: canEdit ? () => _confirmRemove(entry.key) : null,
                  ),
                ],
              ),
            );
          }
          index -= entries.length;
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    "Blocked terms".tl,
                    style: ts.s14.withColor(context.colorScheme.outline),
                  ),
                ),
              ],
            );
          }
          final term = blocked[index - 1];
          return ListTile(
            leading: Icon(
              Icons.block,
              size: 20,
              color: context.colorScheme.outline,
            ),
            title: Text(term),
            trailing: TextButton(
              onPressed: canEdit ? () => _unblock(term) : null,
              child: Text("Unblock".tl),
            ),
          );
        },
      ),
    );
  }
}
