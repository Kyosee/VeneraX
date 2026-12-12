part of 'settings_page.dart';

typedef _ReleaseNotes = ({String version, String? date, String? path});

class ChangelogPage extends StatefulWidget {
  const ChangelogPage({super.key, required this.version});

  final String version;

  @override
  State<ChangelogPage> createState() => _ChangelogPageState();
}

class _ChangelogPageState extends State<ChangelogPage> {
  late final _history = _loadHistory();
  int _selected = 0;

  Future<List<_ReleaseNotes>> _loadHistory() async {
    final current = widget.version
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first;
    final knownVersion = current.isNotEmpty && current != '0.0.0';
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final paths = manifest.listAssets().toSet();
    final lang = _changelogLangSlug();

    String? notesFor(String version) {
      final tags = [
        'v$version',
        if (version.contains('-')) ...[
          if (App.isOhos) 'harmonyos-$version',
          'mobile-$version',
        ],
      ];
      for (final tag in tags) {
        for (final language in {lang, 'en'}) {
          final path = 'release-notes/$tag.$language.md';
          if (paths.contains(path)) return path;
        }
      }
      return null;
    }

    // The published index is generated after packaging. Never infer previous
    // releases from files alone: drafts and failed builds can leave notes too.
    final entries = <_ReleaseNotes>[
      if (knownVersion) (version: current, date: null, path: notesFor(current)),
    ];
    final String index;
    try {
      index = await rootBundle.loadString('CHANGELOG.md');
    } catch (e) {
      Log.warning('Changelog', 'Unable to load release history: $e');
      return entries;
    }
    final heading = RegExp(
      r'^## \[v(\d+\.\d+\.\d+)\]\([^)]+\) - (\d{4}-\d{2}-\d{2})',
      multiLine: true,
    );
    for (final match in heading.allMatches(index)) {
      final version = match[1]!;
      if (knownVersion && !_compareVersion(current, version)) continue;
      final path = notesFor(version);
      if (path != null) {
        entries.add((version: version, date: match[2], path: path));
      }
    }
    return entries;
  }

  Future<void> _openReleases() async {
    try {
      if (await launchUrlString(
        'https://github.com/$kUpdateRepoOwner/$kUpdateRepoName/releases',
      )) {
        return;
      }
    } catch (e, s) {
      Log.error('Open Releases', e.toString(), s);
    }
    if (mounted) context.showMessage(message: 'Failed to open release page'.tl);
  }

  @override
  Widget build(BuildContext context) {
    final unavailable = 'Release notes are unavailable'.tl;
    return Scaffold(
      appBar: Appbar(
        title: Text('Changelog'.tl),
        actions: [
          IconButton(
            tooltip: 'All releases on GitHub'.tl,
            icon: const Icon(Icons.open_in_new),
            onPressed: _openReleases,
          ),
        ],
      ),
      body: FutureBuilder<List<_ReleaseNotes>>(
        future: _history,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text(unavailable));
          final entries = snapshot.data;
          if (entries == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (entries.isEmpty) return Center(child: Text(unavailable));
          final path = entries[_selected].path;
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int>(
                    value: _selected,
                    isExpanded: true,
                    borderRadius: BorderRadius.circular(12),
                    items: [
                      for (final (index, entry) in entries.indexed)
                        DropdownMenuItem(
                          value: index,
                          child: Text(
                            entry.date == null
                                ? 'Current version: @v'.tlParams({
                                    'v': entry.version,
                                  })
                                : 'v${entry.version}  ·  ${entry.date}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _selected = value);
                    },
                  ),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: path == null
                    ? Center(child: Text(unavailable))
                    : GuideDocumentView(
                        assetPath: path,
                        parse: parseAppChangelog,
                        errorText: unavailable,
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
