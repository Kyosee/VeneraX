import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/guide_document.dart';
import 'package:venera/utils/opencc.dart';
import 'package:venera/utils/translations.dart';

export 'package:venera/foundation/guide_document.dart' show GuideAnchor;

/// In-app reader for the user guide.
///
/// The guide ships as a markdown asset (see [guide_document.dart]) so the copy
/// on the repository page and this one can never drift apart.
///
/// [anchor] scrolls to a section on open, so a feature's own screen can link
/// straight into its part of the guide.
class GuidePage extends StatelessWidget {
  const GuidePage({super.key, this.anchor, this.assetPath, this.title});

  final GuideAnchor? anchor;

  /// Markdown asset to read instead of the localized user guide.
  final String? assetPath;

  /// Appbar title; defaults to the guide's own.
  final String? title;

  /// Opens the guide, optionally at one section.
  static void open(BuildContext context, {GuideAnchor? anchor}) {
    context.to(() => GuidePage(anchor: anchor));
  }

  /// Opens another markdown doc shipped under `doc/`. Bundling them keeps the
  /// in-app help readable offline and independent of the repository staying up.
  static void openDocument(
    BuildContext context, {
    required String assetPath,
    required String title,
  }) {
    context.to(() => GuidePage(assetPath: assetPath, title: title));
  }

  @override
  Widget build(BuildContext context) {
    final path =
        assetPath ??
        (App.locale.languageCode == 'zh'
            ? 'doc/guide.zh.md'
            : 'doc/guide.en.md');
    return Scaffold(
      appBar: Appbar(title: Text(title ?? 'Guide'.tl)),
      body: GuideDocumentView(assetPath: path, anchor: anchor),
    );
  }
}

/// A bundled document with selectable text, localized links and section jumps.
class GuideDocumentView extends StatefulWidget {
  GuideDocumentView({
    required this.assetPath,
    this.anchor,
    this.parse = parseGuideMarkdown,
    this.errorText,
  }) : super(key: ValueKey(assetPath));

  final String assetPath;
  final GuideAnchor? anchor;
  final List<GuideBlock> Function(String) parse;
  final String? errorText;

  @override
  State<GuideDocumentView> createState() => _GuideDocumentViewState();
}

class _GuideDocumentViewState extends State<GuideDocumentView> {
  List<GuideBlock>? blocks;

  bool failed = false;

  /// Keys of the anchored headings, so [_jumpToAnchor] can bring one on screen.
  final _anchorKeys = <String, GlobalKey>{};

  /// Keys of every heading by its text, so a contents entry can scroll to it.
  final _headingKeys = <String, GlobalKey>{};

  /// Keep separate keys when headings share the same text.
  final _headingBlockKeys = <GuideBlock, GlobalKey>{};

  final _linkRecognizers = <(String, String), TapGestureRecognizer>{};
  static const _documentNames = {
    'guide.zh.md',
    'guide.en.md',
    'model-notices.zh.md',
    'model-notices.en.md',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (var recognizer in _linkRecognizers.values) {
      recognizer.dispose();
    }
    super.dispose();
  }

  void _load() async {
    try {
      var text = await rootBundle.loadString(widget.assetPath);
      var parsed = widget.parse(text);
      if (!mounted) return;
      setState(() {
        blocks = parsed;
        for (var block in parsed) {
          var id = block.anchor;
          if (id != null) {
            _anchorKeys[id] = GlobalKey();
          }
          if (_isHeading(block)) {
            // Shared with the anchor key when a heading has both, so one
            // element never carries two GlobalKeys.
            var key = id == null ? GlobalKey() : _anchorKeys[id]!;
            _headingBlockKeys[block] = key;
            _headingKeys[_localize(block.text)] = key;
          }
        }
      });
      _jumpToAnchor();
    } catch (e) {
      if (!mounted) return;
      setState(() => failed = true);
    }
  }

  static bool _isHeading(GuideBlock block) {
    return block.type == GuideBlockType.heading1 ||
        block.type == GuideBlockType.heading2 ||
        block.type == GuideBlockType.heading3;
  }

  void _jumpToAnchor() {
    var id = widget.anchor?.id;
    if (id == null) return;
    // After the first layout the target has a render object to scroll to.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollTo(_anchorKeys[id]);
    });
  }

  void _scrollTo(GlobalKey? key) {
    var target = key?.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 300),
      alignment: 0.05,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (failed || blocks?.isEmpty == true) {
      return Center(
        child: Text(widget.errorText ?? 'Failed to load the guide'.tl),
      );
    }
    var content = blocks;
    if (content == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return SmoothCustomScrollView(
      slivers: [
        // One eagerly laid-out column rather than a lazy list: a sliver list
        // only builds what is near the viewport, so an anchored heading further
        // down has no render object and [Scrollable.ensureVisible] would find
        // nothing to scroll to. The guide is a few screens of static text, so
        // laying it out at once costs little and makes the jump reliable. It
        // also lets one selection span the whole document.
        SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (var block in content) _buildBlock(block)],
          ),
        ).toSliver(),
        SliverPadding(
          padding: EdgeInsets.only(bottom: context.padding.bottom + 24),
        ),
      ],
    );
  }

  Widget _buildBlock(GuideBlock block) {
    var key = _headingBlockKeys[block];
    return switch (block.type) {
      GuideBlockType.heading1 => _buildHeading(block, key, ts.bold.s24, 20, 8),
      GuideBlockType.heading2 => _buildSectionHeading(block, key),
      GuideBlockType.heading3 => _buildHeading(block, key, ts.bold.s16, 16, 4),
      GuideBlockType.paragraph => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: _buildRichText(block.spans, ts.s14),
      ),
      GuideBlockType.bullet => _buildListItem(block, "•"),
      GuideBlockType.numbered => _buildListItem(block, "${block.number}."),
      GuideBlockType.tableRow => _buildTableRow(block),
      GuideBlockType.codeBlock => _buildCodeBlock(block),
    };
  }

  /// Fenced blocks keep their own whitespace, so they render monospaced and
  /// scroll sideways rather than wrapping — a wrapped directory tree is
  /// unreadable.
  Widget _buildCodeBlock(GuideBlock block) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerHighest.toOpacity(0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Text(
          block.text,
          style: ts.s12.copyWith(fontFamily: 'monospace', height: 1.45),
        ),
      ),
    );
  }

  /// A table row renders as term over description: the guides use tables only
  /// as two-column lists, and a real grid would not fit a phone's width.
  Widget _buildTableRow(GuideBlock block) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 3, 16, 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildRichText(block.spans, ts.bold.s14),
          if (block.trailingSpans.isNotEmpty) ...[
            const SizedBox(height: 2),
            _buildRichText(
              block.trailingSpans,
              ts.s12.withColor(context.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeading(
    GuideBlock block,
    Key? key,
    TextStyle style,
    double topPadding,
    double bottomPadding,
  ) {
    return Padding(
      key: key,
      padding: EdgeInsets.fromLTRB(16, topPadding, 16, bottomPadding),
      child: _buildRichText(block.spans, style),
    );
  }

  /// Section headings carry a rule so long sections stay easy to tell apart
  /// while scrolling.
  Widget _buildSectionHeading(GuideBlock block, Key? key) {
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildRichText(
            block.spans,
            ts.bold.s20.withColor(context.colorScheme.primary),
          ),
          const SizedBox(height: 6),
          Divider(
            height: 1,
            thickness: 1,
            color: context.colorScheme.outlineVariant.toOpacity(0.6),
          ),
        ],
      ),
    );
  }

  Widget _buildListItem(GuideBlock block, String marker) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16 + block.indent * 20, 3, 16, 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 22,
            child: Text(
              marker,
              style: ts.s14.withColor(context.colorScheme.outline),
            ),
          ),
          Expanded(child: _buildRichText(block.spans, ts.s14)),
        ],
      ),
    );
  }

  /// Plain [Text.rich], not [SelectableText]: the whole document sits inside one
  /// [SelectionArea], which nested selectable widgets would fight with.
  Widget _buildRichText(List<GuideSpan> spans, TextStyle base) {
    return Text.rich(
      TextSpan(
        children: [
          for (var span in spans)
            if (span.isLink)
              _buildLinkSpan(span, base)
            else
              TextSpan(
                text: _localize(span.text),
                style: switch (span.style) {
                  GuideSpanStyle.bold => base.bold,
                  GuideSpanStyle.code => base.copyWith(
                    fontFamily: 'monospace',
                    backgroundColor:
                        context.colorScheme.surfaceContainerHighest,
                  ),
                  _ => base,
                },
              ),
        ],
      ),
      style: base.copyWith(height: 1.55),
    );
  }

  InlineSpan _buildLinkSpan(GuideSpan span, TextStyle base) {
    final label = _localize(span.text);
    final destination = span.destination!;
    final VoidCallback onTap;
    if (destination.startsWith('#')) {
      // GitHub generates localized heading slugs, so also match the visible label.
      final key = _anchorKeys[destination.substring(1)] ?? _headingKeys[label];
      if (key == null) return TextSpan(text: label, style: base);
      onTap = () => _scrollTo(key);
    } else if (_documentNames.contains(destination)) {
      onTap = () => GuidePage.openDocument(
        context,
        assetPath: 'doc/$destination',
        title: label,
      );
    } else {
      final uri = Uri.tryParse(destination);
      if (uri == null || !uri.isScheme('https') || uri.host.isEmpty) {
        return TextSpan(text: label, style: base);
      }
      onTap = () => _openSource(uri);
    }
    var recognizer = _linkRecognizers.putIfAbsent((
      destination,
      label,
    ), () => TapGestureRecognizer()..onTap = onTap);
    return TextSpan(
      text: label,
      style: base.copyWith(color: context.colorScheme.primary),
      recognizer: recognizer,
    );
  }

  Future<void> _openSource(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } on Exception {
      // The platform could not open a browser.
    }
    if (mounted) context.showMessage(message: '${"Failed".tl} · ${uri.host}');
  }

  /// The Chinese guide is written in Simplified Chinese; a Traditional Chinese
  /// reader gets it converted rather than a second copy to keep in step.
  String _localize(String text) {
    if (App.locale.languageCode == 'zh' && App.locale.countryCode == 'TW') {
      return OpenCC.simplifiedToTraditional(text);
    }
    return text;
  }
}
