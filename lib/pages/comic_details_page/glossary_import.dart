part of 'glossary_editor.dart';

class _GlossaryComic {
  const _GlossaryComic(
    this.key,
    this.title,
    this.source, {
    this.cover = '',
    this.localComic,
  });
  final String key;
  final String title;
  final String source;
  final String cover;
  final LocalComic? localComic;

  String get cid => key.substring(0, key.lastIndexOf('@'));
  String get sourceKey => key.substring(key.lastIndexOf('@') + 1);
  TranslationConfig get config => TranslationConfig.of(cid, sourceKey);
}

class _GlossaryImportDialog extends StatefulWidget {
  const _GlossaryImportDialog({
    required this.cid,
    required this.sourceKey,
    required this.titleFor,
    this.fromComic,
    this.file,
    required this.sourceTitle,
  });

  final String cid;
  final String sourceKey;
  final String Function(String) titleFor;
  final _GlossaryComic? fromComic;
  final GlossaryFileData? file;
  final String sourceTitle;

  @override
  State<_GlossaryImportDialog> createState() => _GlossaryImportDialogState();
}

class _GlossaryImportDialogState extends State<_GlossaryImportDialog> {
  final _service = ImageTranslationService.instance;
  bool _replace = false;
  bool _preferImported = false;
  bool _shared = false;
  bool _saving = false;
  String? _error;
  Map<String, String> _previewCurrent = const {};
  Map<String, String> _previewIncoming = const {};
  Set<String> _previewMembers = const {};

  @override
  void initState() {
    super.initState();
    _service.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _service.removeListener(_refresh);
    super.dispose();
  }

  Map<String, String> get _incoming {
    final source = widget.fromComic;
    return source == null
        ? widget.file!.terms
        : _service.glossaryOf(source.cid, source.sourceKey);
  }

  Future<void> _apply() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _service.importGlossary(
        widget.cid,
        widget.sourceKey,
        _incoming,
        replace: _replace,
        preferImported: _preferImported,
        fromComic: widget.fromComic?.key,
        shared: _shared,
        sourceLang: widget.file?.sourceLang,
        targetLang: widget.file?.targetLang,
        expectedCurrent: _previewCurrent,
        expectedIncoming: _previewIncoming,
        expectedMembers: _previewMembers,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is FormatException
              ? error.message.tl
              : 'Could not save glossary. Existing terms were kept.'.tl;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _service.glossaryOf(widget.cid, widget.sourceKey);
    final incoming = _incoming;
    final merged = ComicGlossaries.combined(
      current,
      incoming,
      replace: _replace,
      preferImported: _preferImported,
    );
    final conflicts = incoming.entries
        .where(
          (entry) =>
              current.containsKey(entry.key) &&
              current[entry.key] != entry.value,
        )
        .toList();
    final added = incoming.keys
        .where((key) => !current.containsKey(key))
        .length;
    final removed = _replace
        ? current.keys.where((key) => !incoming.containsKey(key)).length
        : 0;
    final source = widget.fromComic;
    final members = source == null
        ? _service.glossaryMembers(widget.cid, widget.sourceKey)
        : _service.glossaryMembers(source.cid, source.sourceKey);
    _previewCurrent = current;
    _previewIncoming = incoming;
    _previewMembers = members;
    final file = widget.file;
    final languageWarning = !_service.canShareGlossary(
      widget.cid,
      widget.sourceKey,
      fromComic: source?.key,
      sourceLang: file?.sourceLang,
      targetLang: file?.targetLang,
    );
    final canShare = (source != null || members.length > 1) && !languageWarning;
    final affected = _shared
        ? {...members, '${widget.cid}@${widget.sourceKey}'}
        : {'${widget.cid}@${widget.sourceKey}'};
    final invalid = file?.invalidEntries ?? const <MapEntry<String, String>>[];
    final valid =
        incoming.isNotEmpty &&
        merged.length <= ComicGlossaries.maxEntries &&
        (!_shared || canShare);
    return PopScope(
      canPop: !_saving,
      child: ContentDialog(
        title: 'Import glossary'.tl,
        icon: Icons.input_rounded,
        dismissible: !_saving,
        content: SizedBox(
          width: 520,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.sourceTitle,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                leading: const Icon(Icons.help_outline),
                title: Text('How to import'.tl),
                children: [
                  for (final tip in [
                    'Merge keeps existing terms and adds new ones. Replace uses the imported terms and removes terms absent from the import.',
                    'For the same original term, choose whether to keep your current translation or use the imported translation.',
                    widget.fromComic != null
                        ? 'Independent copy changes only this comic. Share one glossary links this comic to the source; edits, learning and blocked terms then affect every linked comic.'
                        : 'For a file import, Update shared glossary changes every linked comic. Independent copy detaches this comic and keeps the others unchanged.',
                    'Check the preview and affected comics before importing. Saved page translations only change after retranslation.',
                    'Each translation request sends only matching terms from its original text, up to 80. Longer and more frequent matches take priority; all other terms stay saved.',
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(tip.tl),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<bool>(
                initialValue: _replace,
                isExpanded: true,
                decoration: InputDecoration(labelText: 'Import method'.tl),
                items: [
                  DropdownMenuItem(
                    value: false,
                    child: Text(
                      'Merge terms'.tl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: true,
                    child: Text(
                      'Replace terms'.tl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _replace = value!),
              ),
              if (!_replace && conflicts.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<bool>(
                  initialValue: _preferImported,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Conflicting translations'.tl,
                  ),
                  items: [
                    DropdownMenuItem(
                      value: false,
                      child: Text(
                        'Keep current translations'.tl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: true,
                      child: Text(
                        'Use imported translations'.tl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _preferImported = value!),
                ),
              ],
              const SizedBox(height: 12),
              DropdownButtonFormField<bool>(
                initialValue: _shared,
                decoration: InputDecoration(
                  labelText: 'Glossary maintenance'.tl,
                ),
                isExpanded: true,
                items: [
                  DropdownMenuItem(
                    value: false,
                    child: Text(
                      'Independent copy'.tl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: true,
                    enabled: canShare,
                    child: Text(
                      source == null
                          ? 'Update shared glossary'.tl
                          : 'Share one glossary'.tl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _shared = value!),
              ),
              const SizedBox(height: 8),
              Text(
                (_shared
                        ? 'Edits, learned terms and blocked terms apply to every linked comic.'
                        : 'Copies the terms to this comic. Later edits are independent; existing sharing is detached.')
                    .tl,
              ),
              if (languageWarning)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'The translation languages differ. Check the imported names; sharing requires matching languages.'
                        .tl,
                    style: TextStyle(color: context.colorScheme.error),
                  ),
                ),
              const Divider(height: 24),
              Text(
                'Import preview'.tl,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Text(
                '@added new · @conflicts conflicts · @removed removed · @total total'
                    .tlParams({
                      'added': added,
                      'conflicts': conflicts.length,
                      'removed': removed,
                      'total': merged.length,
                    }),
              ),
              if (merged.length > ComicGlossaries.maxEntries)
                Text(
                  'The resulting glossary exceeds 10,000 terms'.tl,
                  style: TextStyle(color: context.colorScheme.error),
                ),
              if (incoming.isEmpty)
                Text('No valid glossary terms to import'.tl),
              if (conflicts.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text('Conflicting translations'.tl),
                  children: [
                    SizedBox(
                      height: math.min(240, conflicts.length * 72.0),
                      child: ListView.builder(
                        itemCount: conflicts.length,
                        itemBuilder: (_, index) {
                          final entry = conflicts[index];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(entry.key),
                            subtitle: Text(
                              '@current → @imported'.tlParams({
                                'current': current[entry.key]!,
                                'imported': entry.value,
                              }),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              if (invalid.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    '@count invalid terms will be skipped'.tlParams({
                      'count': invalid.length,
                    }),
                  ),
                  children: [
                    if (invalid.length > 30)
                      Text(
                        'Only the first @count entries are shown'.tlParams({
                          'count': 30,
                        }),
                      ),
                    for (final entry in invalid.take(30))
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          entry.key,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          entry.value,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('Terms after import'.tl),
                children: [
                  SizedBox(
                    height: math.min(240, merged.length * 72.0),
                    child: Builder(
                      builder: (context) {
                        final entries = merged.entries.toList();
                        return ListView.builder(
                          itemCount: entries.length,
                          itemBuilder: (_, index) {
                            final entry = entries[index];
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(entry.key),
                              subtitle: Text(entry.value),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
              Text(
                'Affected comics'.tl,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              for (final key in affected) Text('• ${widget.titleFor(key)}'),
              const SizedBox(height: 8),
              Text(
                'Saved translations stay unchanged. Retranslate pages to apply new terms.'
                    .tl,
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: context.colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            onPressed: !_saving && valid ? _apply : null,
            child: Text('Import'.tl),
          ),
        ],
      ),
    );
  }
}
