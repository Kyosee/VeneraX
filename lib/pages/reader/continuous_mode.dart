part of 'reader.dart';

const Set<PointerDeviceKind> _kTouchLikeDeviceTypes = <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.mouse,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

const double _kChangeChapterOffset = 160;

class _ContinuousMode extends StatefulWidget {
  const _ContinuousMode({super.key});

  @override
  State<_ContinuousMode> createState() => _ContinuousModeState();
}

class _ContinuousReaderEntry {
  const _ContinuousReaderEntry.image({
    required this.chapter,
    required this.page,
    required this.imageKey,
  }) : nextChapter = null,
       hasNext = false,
       isLoading = false,
       error = null;

  const _ContinuousReaderEntry.separator({
    required this.chapter,
    required this.hasNext,
    this.nextChapter,
    this.isLoading = false,
    this.error,
  }) : page = 0,
       imageKey = null;

  final int chapter;
  final int page;
  final String? imageKey;
  final int? nextChapter;
  final bool hasNext;
  final bool isLoading;
  final String? error;

  bool get isImage => imageKey != null;
  bool get isSeparator => !isImage;
}

/// Where a continuous-mode page turn comes to rest. [lowerHalf] is the second
/// stop of a split page turned one half at a time; it reads as the page's top
/// on any page that is not.
typedef _TurnStop = ({_ContinuousReaderEntry entry, bool lowerHalf});

class _ContinuousModeState extends State<_ContinuousMode>
    implements _ImageViewController {
  late _ReaderState reader;

  /// The reader's scroll controller. Owned directly now that the list is a
  /// plain [CustomScrollView] (the previous [ScrollablePositionedList] supplied
  /// one through a callback).
  final ScrollController _scrollController = ScrollController();

  ScrollController get scrollController => _scrollController;

  var photoViewController = PhotoViewController();

  var isCTRLPressed = false;
  static var _isMouseScrolling = false;
  var fingers = 0;
  bool disableScroll = false;

  int get preCacheCount => appdata.settings["preloadImageCount"];

  /// Image width as a fraction of the viewport height, applied when
  /// `limitImageWidth` is on. Replaces the old fixed 0.7 so a tall strip can be
  /// sized between the two former extremes instead of only fit-to-width or
  /// unconstrained. At the top of the range the cap exceeds the window's
  /// own ratio and stops applying, which is the unconstrained case.
  double get _imageWidthRatio {
    var value = appdata.settings.getReaderSetting(
      reader.cid,
      reader.type.sourceKey,
      'imageWidthPercent',
    );
    if (value is num) {
      return (value.toDouble() / 100).clamp(0.4, 1.5);
    }
    return 0.7;
  }

  /// Only the vertical strip has a free axis to stack the halves along.
  WidePageSplit get _widePageSplit =>
      reader.mode == ReaderMode.continuousTopToBottom
      ? WidePageSplit.fromSetting(
          appdata.settings.getReaderSetting(
            reader.cid,
            reader.type.sourceKey,
            'splitWidePages',
          ),
        )
      : WidePageSplit.off;

  /// Whether the user was scrolling the page.
  /// The gesture detector has a delay to detect tap event.
  /// To handle the tap event, we need to know if the user was scrolling before the delay.
  bool delayedIsScrolling = false;

  var imageStates = <State<ComicImage>>{};

  // ----- Sliding window of loaded chapters -----
  // Only a handful of chapters are ever held in memory at once. Images,
  // in-flight loads and errors are tracked per chapter.
  final _continuousChapterImages = <int, List<String>>{};
  final _continuousChapterLoads = <int, Future<void>>{};
  final _continuousChapterErrors = <int, String>{};
  final _continuousCachedImages = <String>{};
  late final ContinuousPageTurnCoordinator<_TurnStop> _pageTurnCoordinator;
  int _turnInteractionGeneration = 0;
  int? _boundaryTurnChapter;

  /// Pages already pre-downloaded in non-seamless (single-chapter) mode.
  final _cachedPages = <int>{};

  /// The chapter the reader was opened on. This, together with [_anchorPage],
  /// is the *pivot* of the center-keyed [CustomScrollView]: the pivot entry is
  /// laid out at scroll offset 0 and everything before it grows upward in a
  /// reverse sliver. Because the pivot is identified by (chapter, page) rather
  /// than by a list index, prepending an earlier chapter extends the reverse
  /// sliver without moving the pivot — so the viewport never jumps. This is the
  /// core fix for the "jump away then back" seen when a previous chapter loaded.
  late int _anchorChapter;
  late int _anchorPage;

  /// Flat, natural-order list of entries across all currently-loaded chapters,
  /// rebuilt only when the set of loaded chapters / their images change.
  List<_ContinuousReaderEntry> _entries = const [];

  /// Index into [_entries] of the pivot entry (the one carrying [_centerKey]).
  int _anchorIndex = 0;

  /// Center key handed to the [CustomScrollView]; marks the pivot sliver.
  /// Replaced together with [_pivotGeneration] whenever the pivot moves.
  GlobalKey _centerKey = GlobalKey();

  /// Bumped by [_repivot]. Both slivers are keyed on it so a pivot move
  /// rebuilds them instead of shifting every child's index under a live list.
  int _pivotGeneration = 0;

  /// Set while [_repivot] moves the offset to 0 ahead of the new layout;
  /// against the old extents that offset can read as the chapter start.
  bool _repivoting = false;

  /// Per-image GlobalKeys ("chapter:page") used to read each visible item's
  /// render box during scroll so we can resolve the current reading position
  /// without [ScrollablePositionedList]'s itemPositions listener.
  final _itemKeys = <String, GlobalKey>{};

  GlobalKey _itemKeyFor(int chapter, int page) =>
      _itemKeys.putIfAbsent('$chapter:$page', () => GlobalKey());

  void _rebuildEntries() {
    if (seamlessChapterReading) {
      _entries = _continuousEntries();
    } else {
      // Single-chapter mode keeps the edge-swipe navigation and optionally
      // appends this chapter's comments.
      final imgs = reader.images ?? const <String>[];
      _entries = [
        for (var i = 0; i < imgs.length; i++)
          _ContinuousReaderEntry.image(
            chapter: reader.chapter,
            page: i + 1,
            imageKey: imgs[i],
          ),
        if (reader.showChapterCommentsAtEnd)
          _ContinuousReaderEntry.separator(
            chapter: reader.chapter,
            hasNext: reader.visibleChapterFrom(reader.chapter, 1) != null,
            nextChapter: reader.visibleChapterFrom(reader.chapter, 1),
          ),
      ];
    }
    _anchorIndex = _indexOfEntry(_anchorChapter, _anchorPage);
    _lastCacheAroundChapter = -1;
    _lastCacheAroundPage = -1;
  }

  void delayedSetIsScrolling(bool value) {
    Future.delayed(const Duration(milliseconds: 300), () {
      if (!mounted) {
        return;
      }
      delayedIsScrolling = value;
    });
  }

  bool prepareToPrevChapter = false;
  bool prepareToNextChapter = false;
  bool jumpToNextChapter = false;
  bool jumpToPrevChapter = false;

  bool isZoomedIn = false;
  bool isLongPressing = false;

  @override
  bool get isImageZoomed => (photoViewController.scale ?? 1.0) > 1.01;

  @override
  void initState() {
    reader = context.reader;
    reader._imageViewController = this;
    _anchorChapter = reader.chapter;
    _anchorPage = reader.page;
    if (reader.images != null) {
      _continuousChapterImages[reader.chapter] = reader.images!;
    }
    _pageTurnCoordinator = ContinuousPageTurnCoordinator(
      prepare: _prepareTurnTarget,
      navigate: _navigateTurnTarget,
    );
    _rebuildEntries();
    _scrollController.addListener(onScroll);
    // Warm up around the anchor once the first frame is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      try {
        precacheImage(_createImageProvider(reader.page, context), context);
      } catch (_) {
        // Best-effort warm-up; never let it break reader startup.
      }
      _onScrollPositionSettled();
      // A chapter switched to while auto scrolling carries on, after a beat
      // to take in the new chapter's top.
      if (reader.autoScrollRunning) _scheduleAutoScrollResume();
    });
    super.initState();
  }

  @override
  void dispose() {
    _autoScrollResumeTimer?.cancel();
    _autoScrollEndTimer?.cancel();
    _pageTurnCoordinator.cancel();
    _scrollController.removeListener(onScroll);
    _scrollController.dispose();
    photoViewController.dispose();
    super.dispose();
  }

  void _increaseFingers() {
    fingers++;
  }

  void _decreaseFingers() {
    if (fingers > 0) {
      fingers--;
    } else {
      fingers = 0;
    }
  }

  bool get seamlessChapterReading =>
      reader.mode.isContinuous &&
      reader.widget.chapters != null &&
      reader.maxChapter > 1 &&
      appdata.settings.getReaderSetting(
            reader.cid,
            reader.type.sourceKey,
            'enableContinuousChapterReading',
          ) ==
          true;

  String _chapterTitle(int chapter) {
    return reader.widget.chapters?.titles.elementAtOrNull(chapter - 1) ??
        'Chapter @ep'.tlParams({'ep': chapter});
  }

  /// Builds the flat entry list in reading order, spanning every currently
  /// loaded chapter (earliest first). There is no leading spacer: index 0 is
  /// the first real entry. The pivot/center is chosen separately via
  /// [_indexOfEntry], without changing the chapters' original indices.
  List<_ContinuousReaderEntry> _continuousEntries() {
    if (reader.images != null &&
        !identical(_continuousChapterImages[reader.chapter], reader.images)) {
      _continuousChapterImages[reader.chapter] = reader.images!;
    }
    final entries = <_ContinuousReaderEntry>[];

    // Find the lowest consecutively loaded chapter at or below the anchor,
    // stepping over chapters hidden as duplicates.
    int lowestChapter = _anchorChapter;
    for (
      var ch = reader.visibleChapterFrom(_anchorChapter, -1);
      ch != null;
      ch = reader.visibleChapterFrom(ch, -1)
    ) {
      if (_continuousChapterImages.containsKey(ch)) {
        lowestChapter = ch;
      } else {
        break;
      }
    }

    // A "previous chapter" separator at the very top if earlier chapters exist.
    final prevChapter = reader.visibleChapterFrom(lowestChapter, -1);
    if (prevChapter != null) {
      entries.add(
        _ContinuousReaderEntry.separator(
          chapter: 0,
          hasNext: true,
          nextChapter: prevChapter,
          isLoading: _continuousChapterLoads.containsKey(prevChapter),
          error: _continuousChapterErrors[prevChapter],
        ),
      );
    }

    // Images from lowestChapter up through all consecutively loaded chapters,
    // skipping chapters hidden as duplicates.
    for (int? chapter = lowestChapter; chapter != null;) {
      final images = _continuousChapterImages[chapter];
      if (images == null) {
        break;
      }
      for (var i = 0; i < images.length; i++) {
        entries.add(
          _ContinuousReaderEntry.image(
            chapter: chapter,
            page: i + 1,
            imageKey: images[i],
          ),
        );
      }
      final nextChapter = reader.visibleChapterFrom(chapter, 1);
      entries.add(
        _ContinuousReaderEntry.separator(
          chapter: chapter,
          hasNext: nextChapter != null,
          nextChapter: nextChapter,
          isLoading:
              nextChapter != null &&
              _continuousChapterLoads.containsKey(nextChapter),
          error: nextChapter == null
              ? null
              : _continuousChapterErrors[nextChapter],
        ),
      );
      if (nextChapter == null ||
          !_continuousChapterImages.containsKey(nextChapter)) {
        break;
      }
      chapter = nextChapter;
    }
    return entries;
  }

  /// Index into [_entries] of the image entry at (chapter, page), or the
  /// nearest valid index if not found.
  int _indexOfEntry(int chapter, int page) {
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      if (entry.isImage && entry.chapter == chapter && entry.page == page) {
        return i;
      }
    }
    // Fall back to the first image of the requested chapter, else 0.
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      if (entry.isImage && entry.chapter == chapter) {
        return i;
      }
    }
    return _entries.isEmpty ? 0 : 0;
  }

  Future<void> _ensureContinuousChapterLoaded(
    int chapter, {
    bool retry = false,
  }) {
    if (chapter < 1 ||
        chapter > reader.maxChapter ||
        _continuousChapterImages.containsKey(chapter) ||
        (!retry && _continuousChapterErrors.containsKey(chapter))) {
      return Future.value();
    }
    final existing = _continuousChapterLoads[chapter];
    if (existing != null) {
      return existing;
    }
    _continuousChapterErrors.remove(chapter);
    // With the center-keyed CustomScrollView, an earlier chapter is prepended
    // into the reverse sliver that grows *away* from the pivot, so inserting it
    // does not move the pivot or any currently-visible content. No scroll
    // position compensation (and no "has the user scrolled yet" gate) is needed
    // — this is exactly the jump that the rewrite removes.
    final future = _loadContinuousChapterImages(chapter)
        .then((images) {
          if (!mounted) {
            return;
          }
          setState(() {
            _continuousChapterImages[chapter] = images;
            _continuousChapterErrors.remove(chapter);
            _rebuildEntries();
          });
          final currentIndex = _indexOfEntry(reader.chapter, reader.page);
          if (_entries.isNotEmpty && _entries[currentIndex].isImage) {
            _cacheAround(_entries[currentIndex]);
          }
        })
        .catchError((e, s) {
          Log.error('Continuous chapter reading', e, s);
          if (!mounted) {
            return;
          }
          setState(() {
            _continuousChapterErrors[chapter] = e.toString();
            _rebuildEntries();
          });
        })
        .whenComplete(() {
          _continuousChapterLoads.remove(chapter);
          if (mounted) {
            setState(_rebuildEntries);
          }
        });
    _continuousChapterLoads[chapter] = future;
    _rebuildEntries();
    return future;
  }

  Future<List<String>> _loadContinuousChapterImages(int chapter) async {
    if (reader.type == ComicType.local ||
        LocalManager().isDownloaded(
          reader.cid,
          reader.type,
          chapter,
          reader.widget.chapters,
        )) {
      try {
        final images = await LocalManager().getImages(
          reader.cid,
          reader.type,
          reader.widget.chapters?.ids.elementAtOrNull(chapter - 1) ?? chapter,
        );
        if (images.isEmpty) throw StateError('No local chapter images');
        return images;
      } catch (e) {
        Log.warning(
          'Reader',
          'Local chapter could not be read (${e.runtimeType})',
        );
        throw reader.type == ComicType.local
            ? 'Failed to read local files'.tl
            : 'Local files are missing or damaged. Please download this chapter again.'
                  .tl;
      }
    }
    final chapterId = reader.widget.chapters?.ids.elementAtOrNull(chapter - 1);
    final res = await reader.type.comicSource!.loadComicPages!(
      reader.widget.cid,
      chapterId,
    );
    if (res.error) {
      throw res.errorMessage ?? 'Failed to load next chapter';
    }
    if (res.data.isEmpty) throw 'No images were returned for this chapter'.tl;
    return res.data;
  }

  void _syncReaderLocation(_ContinuousReaderEntry entry) {
    if (!entry.isImage) {
      return;
    }
    final images = _continuousChapterImages[entry.chapter];
    if (images == null) {
      return;
    }
    // Only rebuild the scaffold when the logical location actually changes.
    // The scroll listener fires at sub-frame frequency; calling
    // readerScaffold.update() (a full setState on the toolbar/battery/clock/
    // progress) on every tick was a steady source of dropped frames.
    if (reader.chapter != entry.chapter) {
      reader.chapter = entry.chapter;
      reader.images = images;
      reader._loadedChapter = entry.chapter;
      reader.page = entry.page;
      context.readerScaffold.update();
    } else if (entry.page != reader.page) {
      reader.setPage(entry.page);
      context.readerScaffold.update();
    }
  }

  /// Whether the geometry walk is already scheduled for the next frame, so
  /// rapid scroll ticks coalesce into one resolution per frame.
  bool _positionResolveScheduled = false;

  /// The chapter comments, not an image, hold the reading line. The page the
  /// reader is on is then the chapter's last.
  bool _readingComments = false;

  void onScroll() {
    // Swipe-past-edge to change chapter only applies in non-seamless mode.
    if (!seamlessChapterReading) {
      _updateSwipeChangeChapter();
    }
    _schedulePositionResolve();
  }

  void _schedulePositionResolve() {
    if (_positionResolveScheduled) return;
    _positionResolveScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _positionResolveScheduled = false;
      if (mounted) _onScrollPositionSettled();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Distance from the viewport's leading edge to the line the current page is
  /// resolved against. Normally the leading edge (offset 1). But with
  /// center-on-turn on, a turned-to page is parked at the viewport center,
  /// leaving the *previous* page straddling the leading edge — resolving
  /// against the edge would write the page back to the previous one, so the
  /// next tap re-centers the same target and the reader looks stuck one page
  /// in (issue #117-2 regression). Probe the center instead so the centered
  /// page resolves as current.
  double _readingLine(double viewExtent) {
    final center =
        reader.mode == ReaderMode.continuousTopToBottom &&
        appdata.settings.getReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'readerCenterPageOnTurn',
            ) ==
            true;
    return center ? viewExtent / 2 : 1.0;
  }

  /// Resolves the current reading position from render-box geometry (replacing
  /// ScrollablePositionedList's itemPositions listener). Drives the scaffold
  /// page indicator for both modes, and chapter-window loading for seamless.
  void _onScrollPositionSettled() {
    if (_repivoting || !_scrollController.hasClients) return;
    final box = context.findRenderObject();
    if (box is! RenderBox) return;
    final viewportLeadingGlobal = box.localToGlobal(Offset.zero);
    final vertical = reader.mode == ReaderMode.continuousTopToBottom;
    final probe = _readingLine(vertical ? box.size.height : box.size.width);
    final scale = photoViewController.scale ?? 1.0;

    _ContinuousReaderEntry? current;
    var onComments = false;
    // Last image whose box lies entirely at/above the leading edge. When the
    // edge falls on a chapter separator (a mid-chapter join page or the final
    // "no next chapter" page) no image straddles it, and the next image begins
    // below it. Snapping to that next image would jump the indicator to the
    // following chapter's P1 (or, at the tail, back to the very first image);
    // instead we keep the finished chapter's last page so the read-complete
    // mark can appear (issue #115, seamless case).
    _ContinuousReaderEntry? lastAbove;
    // Find the image entry whose box straddles the viewport's leading edge.
    for (final entry in _entries) {
      if (entry.isSeparator &&
          (entry.chapter == 0 || !reader.showChapterCommentsAtEnd)) {
        continue;
      }
      final key = _itemKeys['${entry.chapter}:${entry.page}'];
      final ctx = key?.currentContext;
      if (ctx == null) continue;
      final itemBox = ctx.findRenderObject();
      if (itemBox is! RenderBox || !itemBox.attached) continue;
      final topLeft = itemBox.localToGlobal(Offset.zero);
      final extent =
          (vertical ? itemBox.size.height : itemBox.size.width) * scale;
      final start = vertical
          ? topLeft.dy - viewportLeadingGlobal.dy
          : _reverse
          ? viewportLeadingGlobal.dx + box.size.width - topLeft.dx - extent
          : topLeft.dx - viewportLeadingGlobal.dx;
      // The entry crossing the anchor line: starts at/above it and ends below.
      if (start <= probe && start + extent > probe) {
        onComments = entry.isSeparator;
        final images = _continuousChapterImages[entry.chapter];
        current = entry.isImage || images == null || images.isEmpty
            ? entry
            : _ContinuousReaderEntry.image(
                chapter: entry.chapter,
                page: images.length,
                imageKey: images.last,
              );
        break;
      }
      if (!entry.isImage) continue;
      if (start <= probe) {
        // Wholly above the anchor; remember as the running "last above".
        lastAbove = entry;
        continue;
      }
      // start > probe: first image beginning below the anchor. If an earlier
      // image sits above it, a separator holds the anchor between them — stay
      // on that finished page rather than advancing into the page below.
      current = lastAbove ?? entry;
      break;
    }
    current ??= lastAbove;
    // Scrolled to the very bottom: a final image shorter than the viewport
    // sits fully below the leading edge (its top never reaches it), so the
    // straddle search stops one image early and the indicator sticks at e.g.
    // 29/30 — never equalling maxPage, so the read-complete mark never shows
    // (issue #115, non-seamless case). Snap to the last laid-out image.
    final pos = _scrollController.position;
    if (!onComments &&
        pos.hasContentDimensions &&
        pos.maxScrollExtent > pos.minScrollExtent &&
        pos.pixels >= pos.maxScrollExtent - 1 &&
        !_hasPendingVisibleImages(box)) {
      current = _lastLaidOutImageEntry() ?? current;
    }
    current ??= _entries.firstWhere(
      (e) => e.isImage,
      orElse: () => _entries.isEmpty
          ? const _ContinuousReaderEntry.separator(chapter: 0, hasNext: false)
          : _entries.first,
    );
    _readingComments = onComments;
    if (!current.isImage) return;
    _syncReaderLocation(current);
    if (seamlessChapterReading) {
      _maybeLoadAroundCurrent(current);
      _cacheAround(current);
    } else {
      cacheImages(current.page);
    }
  }

  /// Loading placeholders cannot establish that the chapter end is visible.
  bool _hasPendingVisibleImages(RenderBox viewport) {
    final visible = viewport.localToGlobal(Offset.zero) & viewport.size;
    for (final state in imageStates) {
      if (state is! _ComicImageState ||
          !state.mounted ||
          state._imageInfo != null) {
        continue;
      }
      final box = state.context.findRenderObject();
      if (box is RenderBox &&
          box.attached &&
          box.hasSize &&
          visible.overlaps(box.localToGlobal(Offset.zero) & box.size)) {
        return true;
      }
    }
    return false;
  }

  /// Loads the previous/next chapter as the current reading position
  /// approaches a chapter boundary.
  void _maybeLoadAroundCurrent(_ContinuousReaderEntry current) {
    final chapterImages = _continuousChapterImages[current.chapter];
    if (chapterImages == null) return;
    const edge = 3; // pages from the boundary that trigger a window slide
    // Near the end -> ensure next chapter.
    if (current.page >= chapterImages.length - edge) {
      final next = reader.visibleChapterFrom(current.chapter, 1);
      if (next != null) {
        _ensureContinuousChapterLoaded(next);
      }
    }
    // Near the start -> ensure previous chapter.
    if (current.page <= edge + 1) {
      final prev = reader.visibleChapterFrom(current.chapter, -1);
      if (prev != null) {
        _ensureContinuousChapterLoaded(prev);
      }
    }
  }

  double? _futurePosition;

  void smoothTo(double offset) {
    if (HardwareKeyboard.instance.isShiftPressed) {
      return;
    }
    var currentLocation = scrollController.position.pixels;
    var old = _futurePosition;
    _futurePosition ??= currentLocation;
    double k = (_futurePosition! - currentLocation).abs() / 1600 + 1;
    final customSpeed = appdata.settings.getReaderSetting(
      context.reader.cid,
      context.reader.type.sourceKey,
      "readerScrollSpeed",
    );
    if (customSpeed is num) {
      k *= customSpeed;
    }
    _futurePosition = _futurePosition! + offset * k;
    var beforeOffset = (_futurePosition! - currentLocation).abs();
    _futurePosition = _futurePosition!.clamp(
      scrollController.position.minScrollExtent,
      scrollController.position.maxScrollExtent,
    );
    var afterOffset = (_futurePosition! - currentLocation).abs();
    if (_futurePosition == old) return;
    var target = _futurePosition!;
    var duration = const Duration(milliseconds: 160);
    if (afterOffset < beforeOffset) {
      duration = duration * (afterOffset / beforeOffset);
      if (duration < Duration(milliseconds: 10)) {
        duration = Duration(milliseconds: 10);
      }
    }
    scrollController
        .animateTo(_futurePosition!, duration: duration, curve: Curves.linear)
        .then((_) {
          var current = scrollController.position.pixels;
          if (current == target && current == _futurePosition) {
            _futurePosition = null;
          }
        });
  }

  void onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      if (!_isMouseScrolling) {
        setState(() {
          _isMouseScrolling = true;
        });
      }
      if (isCTRLPressed) {
        return;
      }
      void scroll(PointerSignalEvent _) {
        _cancelProgrammaticPageTurn();
        smoothTo(event.scrollDelta.dy);
      }

      if (_axis == Axis.horizontal && reader.showChapterCommentsAtEnd) {
        // Let the comments' vertical list consume the wheel first.
        GestureBinding.instance.pointerSignalResolver.register(event, scroll);
      } else {
        scroll(event);
      }
    }
  }

  void _cancelProgrammaticPageTurn() {
    _turnInteractionGeneration++;
    _boundaryTurnChapter = null;
    _pageTurnCoordinator.cancel();
  }

  // ----- Auto scroll -----
  // Runs as a scroll activity, so a touch, fling, wheel or page turn simply
  // replaces it; it comes back once the list has been left alone.

  static const _autoScrollResumeDelay = Duration(milliseconds: 600);

  AutoScrollActivity? _autoScrollActivity;
  Timer? _autoScrollResumeTimer;

  /// Holds the last page of a single chapter on screen before moving on.
  Timer? _autoScrollEndTimer;

  /// Sub-pixel distance owed from earlier frames.
  double _autoScrollCarry = 0;

  /// Image extent across the scroll axis; the speed is relative to it.
  double _crossExtent = 0;

  double _devicePixelRatio = 1;

  @override
  void syncAutoScroll() {
    if (!mounted) return;
    if (reader.autoScrollRunning) {
      // A resume already pending keeps its delay, e.g. the beat after a touch.
      if (_autoScrollResumeTimer == null) {
        _scheduleAutoScrollResume(Duration.zero);
      }
    } else {
      _stopAutoScroll();
    }
  }

  void _stopAutoScroll() {
    _autoScrollResumeTimer?.cancel();
    _autoScrollResumeTimer = null;
    _autoScrollEndTimer?.cancel();
    _autoScrollEndTimer = null;
    _autoScrollActivity?.delegate.goBallistic(0.0);
  }

  void _scheduleAutoScrollResume([Duration delay = _autoScrollResumeDelay]) {
    _autoScrollResumeTimer?.cancel();
    _autoScrollResumeTimer = Timer(delay, _resumeAutoScroll);
  }

  void _resumeAutoScroll() {
    _autoScrollResumeTimer = null;
    if (!mounted ||
        !reader.autoScrollRunning ||
        _autoScrollActivity != null ||
        _autoScrollEndTimer != null) {
      return;
    }
    if (!_scrollController.hasClients) {
      _scheduleAutoScrollResume();
      return;
    }
    final position = _scrollController.position;
    // A finger, a fling, the wheel, a page turn or a popup owns the list.
    if (fingers > 0 ||
        position.isScrollingNotifier.value ||
        _pageTurnCoordinator.intendedTarget != null ||
        reader._autoTurnInterrupted) {
      _scheduleAutoScrollResume();
      return;
    }
    // Don't carry the reader past a page that hasn't appeared yet, nor start
    // before the list has its extents: settling then has nothing to go by.
    if (_isVisibleImageLoading() || !position.hasContentDimensions) {
      _scheduleAutoScrollResume(const Duration(milliseconds: 300));
      return;
    }
    if (position.pixels >= position.maxScrollExtent - 0.5) {
      _onAutoScrollReachedEnd();
      return;
    }
    if (position is! ScrollPositionWithSingleContext) return;
    _futurePosition = null;
    final activity = AutoScrollActivity(
      position,
      vsync: position.context.vsync,
      nextPixels: _nextAutoScrollPixels,
      onDispose: _onAutoScrollActivityEnded,
    );
    // Set first: the start notification fires inside beginActivity.
    _autoScrollActivity = activity;
    position.beginActivity(activity);
  }

  void _onAutoScrollActivityEnded() {
    _autoScrollActivity = null;
    if (mounted && reader.autoScrollRunning) _scheduleAutoScrollResume();
  }

  double? _nextAutoScrollPixels(double seconds) {
    if (!mounted ||
        !_scrollController.hasClients ||
        fingers > 0 ||
        reader._autoTurnInterrupted) {
      return null;
    }
    final position = _scrollController.position;
    if (!position.hasContentDimensions ||
        position.pixels >= position.maxScrollExtent - 0.5 ||
        _isVisibleImageLoading()) {
      return null;
    }
    final (step, carry) = autoScrollStep(
      _autoScrollSpeed() * seconds,
      _autoScrollCarry,
      _devicePixelRatio,
    );
    _autoScrollCarry = carry;
    return math.min(position.pixels + step, position.maxScrollExtent);
  }

  /// Logical pixels per second.
  double _autoScrollSpeed() {
    final level = autoScrollSpeedOf(reader.effectiveSetting('autoScrollSpeed'));
    return autoScrollWidthsPerSecond(level) * _crossExtent;
  }

  void _onAutoScrollReachedEnd() {
    if (seamlessChapterReading) {
      final last = _entries.lastOrNull;
      if (last == null || !last.hasNext) {
        reader.stopAutoPageTurning(
          message: "Reached the end. Auto page turning stopped".tl,
        );
      } else if (last.error != null) {
        reader.stopAutoPageTurning(message: "Auto page turning stopped".tl);
      } else {
        // The next chapter is loading in behind the join page.
        _scheduleAutoScrollResume(const Duration(seconds: 1));
      }
      return;
    }
    // About as long as the last lines had while scrolling into view.
    final viewExtent = _scrollController.position.viewportDimension;
    final speed = _autoScrollSpeed();
    final seconds = speed > 0 ? (viewExtent / speed / 2).clamp(1.5, 6.0) : 3.0;
    _autoScrollEndTimer = Timer(
      Duration(milliseconds: (seconds * 1000).round()),
      _onAutoScrollEndHeld,
    );
  }

  void _onAutoScrollEndHeld() {
    _autoScrollEndTimer = null;
    if (!mounted || !reader.autoScrollRunning) return;
    final position = _scrollController.hasClients
        ? _scrollController.position
        : null;
    if (position == null ||
        position.pixels < position.maxScrollExtent - 0.5 ||
        reader._autoTurnInterrupted) {
      // Scrolled back up meanwhile, or a popup is up: decide again later.
      _scheduleAutoScrollResume();
      return;
    }
    context.readerScaffold.setFloatingButton(0);
    if (!reader.toNextChapter()) {
      reader.stopAutoPageTurning(
        message: "Reached the end. Auto page turning stopped".tl,
      );
    }
  }

  /// Whether a page on screen is still waiting for its image.
  bool _isVisibleImageLoading() {
    final viewportBox = context.findRenderObject();
    if (viewportBox is! RenderBox || !viewportBox.hasSize) return false;
    final viewport = viewportBox.localToGlobal(Offset.zero) & viewportBox.size;
    for (final state in imageStates.whereType<_ComicImageState>()) {
      if (!state.mounted ||
          state._imageInfo != null ||
          state._lastException != null) {
        continue;
      }
      final box = state.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final rect = MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      );
      if (rect.isFinite && !rect.isEmpty && rect.overlaps(viewport)) {
        return true;
      }
    }
    return false;
  }

  /// Entry [_cacheAround] last ran for; the scroll listener settles every
  /// frame, and the entry list scan is wasted while the page has not moved.
  int _lastCacheAroundChapter = -1;
  int _lastCacheAroundPage = -1;

  /// Pre-download (never decode) around the current entry in seamless mode.
  ///
  /// Decoding is left to the sliver's cacheExtent through [ComicImage], whose
  /// scroll-aware provider holds off during fast flings. Decoding here via
  /// [precacheImage] bypassed that and ran mid-fling on every page the window
  /// slid over, which is what made seamless mode feel choppier (issue #260).
  void _cacheAround(_ContinuousReaderEntry current) {
    if (current.chapter == _lastCacheAroundChapter &&
        current.page == _lastCacheAroundPage) {
      return;
    }
    _lastCacheAroundChapter = current.chapter;
    _lastCacheAroundPage = current.page;
    final idx = _indexOfEntry(current.chapter, current.page);
    var remaining = preCacheCount;
    for (var i = idx + 1; i < _entries.length && remaining > 0; i++) {
      final entry = _entries[i];
      if (!entry.isImage) continue;
      remaining--;
      final cacheKey = '${entry.chapter}:${entry.page}:${entry.imageKey}';
      if (_continuousCachedImages.add(cacheKey)) {
        _preDownloadImageEntry(entry, context);
      }
    }
    remaining = preCacheCount;
    for (var i = idx - 1; i >= 0 && remaining > 0; i--) {
      final entry = _entries[i];
      if (!entry.isImage) continue;
      remaining--;
      final cacheKey = '${entry.chapter}:${entry.page}:${entry.imageKey}';
      if (_continuousCachedImages.add(cacheKey)) {
        _preDownloadImageEntry(entry, context);
      }
    }
  }

  /// Pre-download around [current] page in non-seamless (single-chapter) mode.
  void cacheImages(int current) {
    for (int i = current + 1; i <= current + preCacheCount; i++) {
      if (i >= 1 && i <= reader.maxPage && _cachedPages.add(i)) {
        _preDownloadImage(i, context);
      }
    }
  }

  void _updateSwipeChangeChapter() {
    if (prepareToPrevChapter) {
      jumpToNextChapter = false;
      jumpToPrevChapter =
          scrollController.offset <
          scrollController.position.minScrollExtent - _kChangeChapterOffset;
    } else if (prepareToNextChapter) {
      jumpToNextChapter =
          scrollController.offset >
          scrollController.position.maxScrollExtent + _kChangeChapterOffset;
      jumpToPrevChapter = false;
    }
  }

  bool onScaleUpdate([double? scale]) {
    if (prepareToNextChapter || prepareToPrevChapter) {
      setState(() {
        prepareToPrevChapter = false;
        prepareToNextChapter = false;
      });
      context.readerScaffold.setFloatingButton(0);
    }
    var isZoomedIn = (scale ?? photoViewController.scale) != 1.0;
    if (isZoomedIn != this.isZoomedIn) {
      setState(() {
        this.isZoomedIn = isZoomedIn;
      });
    }
    return false;
  }

  Widget _buildChapterJoinPage(
    BuildContext context,
    _ContinuousReaderEntry entry,
  ) {
    if (entry.chapter > 0 && reader.showChapterCommentsAtEnd) {
      final chapters = reader.widget.chapters!;
      final vertical = reader.mode == ReaderMode.continuousTopToBottom;
      final gestures = context.readerScaffold._gestureDetectorState;
      final comments = EmbeddedChapterCommentsPage(
        key: ValueKey('chapter-comments-${entry.chapter}'),
        comicId: reader.cid,
        epId: chapters.ids.elementAt(entry.chapter - 1),
        source: reader.type.comicSource!,
        comicTitle: reader.widget.name,
        chapterTitle: _chapterTitle(entry.chapter),
        scrollWithReader: vertical,
        chapterNavigation: _buildCommentsNavigation(entry),
        onPageTap: gestures?.onChapterCommentsTap,
      );
      return KeyedSubtree(
        key: _itemKeyFor(entry.chapter, 0),
        child: SizedBox(
          width: MediaQuery.sizeOf(context).width,
          height: vertical ? null : MediaQuery.sizeOf(context).height,
          child: gestures?.wrapChapterComments(comments) ?? comments,
        ),
      );
    }
    // chapter == 0 means this is a "previous chapter" separator at the top
    final isPrevChapterSeparator = entry.chapter == 0;
    final title = !entry.hasNext
        ? 'No next chapter'.tl
        : isPrevChapterSeparator
        ? 'Previous Chapter'.tl
        : 'Next Chapter'.tl;
    final subtitle = entry.hasNext && entry.nextChapter != null
        ? _chapterTitle(entry.nextChapter!)
        : reader.widget.name;
    final status = entry.error != null
        ? 'Tap to retry'.tl
        : entry.isLoading
        ? 'Loading'.tl
        : null;
    // Not reader.size: that reads the RenderBox during build, so it returns the
    // previous layout's size and stays stale after a rotation.
    final viewportSize = MediaQuery.sizeOf(context);
    return ColoredBox(
      color: reader.readerBackgroundColor,
      child: SizedBox(
        width: viewportSize.width,
        height: viewportSize.height,
        child: Center(
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: entry.hasNext && entry.nextChapter != null
                ? () {
                    setState(() {
                      _continuousChapterErrors.remove(entry.nextChapter);
                      _rebuildEntries();
                    });
                    _ensureContinuousChapterLoaded(
                      entry.nextChapter!,
                      retry: true,
                    );
                  }
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      !entry.hasNext
                          ? Icons.done_all_rounded
                          : isPrevChapterSeparator
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 42,
                      color: context.colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      title,
                      style: ts.s18.bold,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      subtitle,
                      style: ts.s14.withColor(context.colorScheme.outline),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (entry.error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        userFacingErrorMessage(entry.error!),
                        style: ts.s12.withColor(context.colorScheme.error),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    if (status != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        status,
                        style: ts.s12.withColor(
                          entry.error != null
                              ? context.colorScheme.error
                              : context.colorScheme.outline,
                        ),
                      ),
                    ],
                    if (entry.error != null && entry.nextChapter != null)
                      if (_redownloadChapterAction(
                            context,
                            chapterId: reader.widget.chapters!.ids.elementAt(
                              entry.nextChapter! - 1,
                            ),
                          )
                          case final action?)
                        action,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCommentsNavigation(_ContinuousReaderEntry entry) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton.icon(
            onPressed: entry.hasNext && !entry.isLoading
                ? () async {
                    final next = entry.nextChapter!;
                    if (seamlessChapterReading) {
                      await _ensureContinuousChapterLoaded(next, retry: true);
                      if (!mounted ||
                          !_continuousChapterImages.containsKey(next)) {
                        return;
                      }
                    }
                    reader.toChapter(next);
                  }
                : null,
            icon: Icon(
              entry.hasNext
                  ? Icons.arrow_forward_rounded
                  : Icons.done_all_rounded,
            ),
            label: Text(
              entry.error != null
                  ? 'Tap to retry'.tl
                  : entry.isLoading
                  ? 'Loading'.tl
                  : entry.hasNext
                  ? 'Next Chapter'.tl
                  : 'No next chapter'.tl,
            ),
          ),
          if (entry.error != null)
            Text(
              userFacingErrorMessage(entry.error!),
              style: ts.s12.withColor(context.colorScheme.error),
              textAlign: TextAlign.center,
            ),
          if (entry.nextChapter != null)
            Text(
              _chapterTitle(entry.nextChapter!),
              style: ts.s12.withColor(context.colorScheme.outline),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
        ],
      ),
    );
  }

  /// Builds a single image entry widget, tagged with its position key so the
  /// scroll listener can read its render box.
  Widget _buildImageEntry(_ContinuousReaderEntry entry) {
    double? width, height;
    if (reader.mode == ReaderMode.continuousLeftToRight ||
        reader.mode == ReaderMode.continuousRightToLeft) {
      height = double.infinity;
    } else {
      width = double.infinity;
    }
    final image = _createImageProviderFromKey(
      entry.imageKey!,
      context,
      entry.page,
      chapter: entry.chapter,
    );
    return KeyedSubtree(
      key: _itemKeyFor(entry.chapter, entry.page),
      child: ColoredBox(
        color: reader.readerBackgroundColor,
        child: ComicImage(
          filterQuality: FilterQuality.medium,
          image: image,
          width: width,
          height: height,
          fit: BoxFit.contain,
          widePageSplit: _widePageSplit,
          onInit: (state) => imageStates.add(state),
          onDispose: (state) => imageStates.remove(state),
        ),
      ),
    );
  }

  /// Builds the widget for a flat entry (image, chapter-join separator, or a
  /// non-seamless single page).
  Widget _buildEntry(_ContinuousReaderEntry entry) {
    if (entry.isSeparator) {
      if (seamlessChapterReading &&
          entry.hasNext &&
          entry.nextChapter != null) {
        Future.microtask(
          () => _ensureContinuousChapterLoaded(entry.nextChapter!),
        );
      }
      return _buildChapterJoinPage(context, entry);
    }
    Widget child = _buildImageEntry(entry);
    // 相邻图片之间的可选间隙(issue #117-3)。沿主轴在图片后加内边距，间隙区域
    // 由外层 ColoredBox 背景色填充。仅图片条目加，衔接页不受影响。
    final spacing =
        (appdata.settings.getReaderSetting(
                  reader.cid,
                  reader.type.sourceKey,
                  'readerPageSpacing',
                )
                as num?)
            ?.toDouble() ??
        0.0;
    if (spacing > 0) {
      child = reader.mode == ReaderMode.continuousTopToBottom
          ? child.paddingBottom(spacing)
          : child.paddingRight(spacing);
    }
    return child;
  }

  ScrollPhysics get _physics =>
      isCTRLPressed || _isMouseScrolling || disableScroll
      ? const NeverScrollableScrollPhysics()
      : isZoomedIn
      ? const ClampingScrollPhysics()
      : const BouncingScrollPhysics();

  ScrollBehavior get _scrollBehavior => const MaterialScrollBehavior().copyWith(
    scrollbars: false,
    dragDevices: _kTouchLikeDeviceTypes,
  );

  Axis get _axis => reader.mode == ReaderMode.continuousTopToBottom
      ? Axis.vertical
      : Axis.horizontal;

  bool get _reverse => reader.mode == ReaderMode.continuousRightToLeft;

  /// Center-keyed scroll view used by both seamless and single-chapter modes.
  ///
  /// The pivot entry ([_anchorIndex]) carries [_centerKey]. Entries *before*
  /// the pivot live in the first sliver, which (being before center) is laid
  /// out toward the leading edge; entries from the pivot onward live in the
  /// second sliver after the center. Two payoffs:
  ///  - Opening at a restored page lands exactly on it (the pivot sits at
  ///    offset 0) regardless of the variable image heights above it.
  ///  - Prepending an earlier chapter only grows the first sliver away from the
  ///    pivot, so the content the user is looking at stays pinned — no jump.
  Widget _buildScrollView() {
    final before = _anchorIndex; // entries strictly before the pivot
    final afterCount = _entries.length - _anchorIndex; // pivot + following
    // 连续滚动模式的卡顿主因：cacheExtent 决定 SliverList 在视口外提前多远
    // 构建并解码 item。原值仅 1.5 个视口，而漫画竖图常达 1~3 屏高，往往连下一
    // 张完整图都覆盖不到 —— 该图滚入视口时才在主 isolate 即时解码大图，导致掉帧
    // (issue #32 上下滚动卡顿)。按用户的预加载页数放大提前量(默认4→4屏)，
    // 并设 2 屏下限，使后续若干长图在进入视口前已解码就绪。continuous 模式
    // enableResize=true 已降采样，单张解码成本可控，放大提前量代价主要是内存，
    // 由 imageCache 的 LRU(按可用RAM 100~500MB)约束。
    final viewExtent = _axis == Axis.vertical
        ? reader.size.height
        : reader.size.width;
    final cacheExtent = viewExtent * preCacheCount.clamp(2, 6).toDouble();
    return CustomScrollView(
      controller: _scrollController,
      center: _centerKey,
      scrollDirection: _axis,
      reverse: _reverse,
      physics: _physics,
      scrollBehavior: _scrollBehavior,
      anchor: 0.0,
      scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
      slivers: [
        // Leading sliver: entries before the pivot, in reverse so element 0 of
        // the builder is the entry immediately above the pivot.
        SliverList(
          key: ValueKey('lead$_pivotGeneration'),
          delegate: SliverChildBuilderDelegate(
            (context, i) => _buildEntry(_entries[before - 1 - i]),
            childCount: before,
            addAutomaticKeepAlives: false,
            addSemanticIndexes: false,
          ),
        ),
        // Trailing sliver (the center): pivot entry and everything after it.
        SliverList(
          key: _centerKey,
          delegate: SliverChildBuilderDelegate(
            (context, i) => _buildEntry(_entries[before + i]),
            childCount: afterCount,
            addAutomaticKeepAlives: false,
            addSemanticIndexes: false,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget widget = _buildScrollView();

    widget = Stack(
      children: [
        Positioned.fill(child: buildBackground(context)),
        Positioned.fill(child: widget),
      ],
    );

    // Pointer handling wraps PhotoView instead of living inside its child:
    // capping the image width letterboxes that child, and handlers confined to
    // it leave the margins dead to the wheel and trackpad.
    Widget buildPointerLayer(Widget child) => Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        _increaseFingers();
        if (fingers > 1 && !disableScroll) {
          setState(() {
            disableScroll = true;
          });
        }
        // Don't leave the chapter from under a finger; releasing re-decides.
        _autoScrollEndTimer?.cancel();
        _autoScrollEndTimer = null;
        _futurePosition = null;
        if (_isMouseScrolling) {
          setState(() {
            _isMouseScrolling = false;
          });
        }
      },
      onPointerUp: (event) {
        _decreaseFingers();
        if (fingers <= 1 && disableScroll) {
          setState(() {
            disableScroll = false;
          });
        }
        if (fingers == 0 && reader.autoScrollRunning) {
          _scheduleAutoScrollResume();
        }
        if (!seamlessChapterReading && fingers == 0) {
          if (jumpToPrevChapter) {
            context.readerScaffold.setFloatingButton(0);
            reader.toPrevChapter(toLastPage: true);
          } else if (jumpToNextChapter) {
            context.readerScaffold.setFloatingButton(0);
            reader.toNextChapter();
          }
        }
      },
      onPointerCancel: (event) {
        _decreaseFingers();
        if (fingers <= 1 && disableScroll) {
          setState(() {
            disableScroll = false;
          });
        }
        if (fingers == 0 && reader.autoScrollRunning) {
          _scheduleAutoScrollResume();
        }
      },
      onPointerPanZoomUpdate: (event) {
        if (event.scale == 1.0) {
          _cancelProgrammaticPageTurn();
          smoothTo(0 - event.panDelta.dy);
        }
      },
      onPointerMove: (event) {
        Offset value = event.delta;
        if (photoViewController.scale == 1 || fingers != 1) {
          return;
        }
        Offset offset;
        var sp = scrollController.position;
        if (sp.pixels <= sp.minScrollExtent ||
            sp.pixels >= sp.maxScrollExtent) {
          offset = Offset(value.dx, value.dy);
        } else {
          if (reader.mode == ReaderMode.continuousTopToBottom) {
            offset = Offset(value.dx, 0);
          } else {
            offset = Offset(0, value.dy);
          }
        }
        if (isLongPressing) {
          offset += value;
        }
        photoViewController.updateMultiple(
          position: photoViewController.position + offset,
        );
      },
      onPointerSignal: onPointerSignal,
      child: child,
    );

    widget = NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        if (notification.depth == 0 && !_repivoting) {
          _schedulePositionResolve();
        }
        return false;
      },
      child: widget,
    );
    widget = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (_repivoting) return true;
        if (notification is ScrollStartNotification) {
          // A tap during auto scroll should open the menu, not just stop a
          // fling the way it does after a swipe.
          if (_autoScrollActivity == null) delayedSetIsScrolling(true);
          if (notification.dragDetails != null) {
            _cancelProgrammaticPageTurn();
          }
        } else if (notification is ScrollEndNotification) {
          delayedSetIsScrolling(false);
          if (reader.autoScrollRunning) _scheduleAutoScrollResume();
        }

        var scale = photoViewController.scale ?? 1.0;

        if (!seamlessChapterReading &&
            notification is ScrollUpdateNotification &&
            (scale - 1).abs() < 0.05) {
          if (!scrollController.hasClients) return false;
          if (scrollController.position.pixels <=
                  scrollController.position.minScrollExtent &&
              !reader.isFirstChapterOfGroup) {
            if (!prepareToPrevChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              context.readerScaffold.setFloatingButton(-1);
              setState(() {
                prepareToPrevChapter = true;
              });
            }
          } else if (scrollController.position.pixels >=
                  scrollController.position.maxScrollExtent &&
              !reader.isLastChapterOfGroup) {
            if (!prepareToNextChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              context.readerScaffold.setFloatingButton(1);
              setState(() {
                prepareToNextChapter = true;
              });
            }
          } else {
            context.readerScaffold.setFloatingButton(0);
            if (prepareToPrevChapter || prepareToNextChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              setState(() {
                prepareToPrevChapter = false;
                prepareToNextChapter = false;
              });
            }
          }
        }

        return true;
      },
      child: widget,
    );
    final viewportSize = MediaQuery.sizeOf(context);
    var width = viewportSize.width;
    var height = viewportSize.height;
    // The ratio drives both the trigger and the cap: comparing against a fixed
    // 0.7 while capping at a larger ratio would widen the image past the
    // viewport it was meant to narrow.
    final widthRatio = _imageWidthRatio;
    if (appdata.settings.getReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'limitImageWidth',
            ) ==
            true &&
        width / height > widthRatio &&
        reader.mode == ReaderMode.continuousTopToBottom) {
      width = height * widthRatio;
    }
    _crossExtent = _axis == Axis.vertical ? width : height;
    _devicePixelRatio = MediaQuery.devicePixelRatioOf(context);

    return buildPointerLayer(
      PhotoView.customChild(
        backgroundDecoration: BoxDecoration(
          color: reader.readerBackgroundColor,
        ),
        childSize: Size(width, height),
        minScale: 1.0,
        maxScale: _axis == Axis.vertical ? 5.0 : 2.5,
        strictScale: true,
        controller: photoViewController,
        onScaleUpdate: onScaleUpdate,
        child: SizedBox(width: width, height: height, child: widget),
      ),
    );
  }

  Widget buildBackground(BuildContext context) {
    return Column(
      children: [
        SizedBox(height: context.padding.top + 16),
        if (prepareToPrevChapter)
          _SwipeChangeChapterProgress(
            controller: scrollController,
            isPrev: true,
          ),
        const Spacer(),
        if (prepareToNextChapter)
          _SwipeChangeChapterProgress(
            controller: scrollController,
            isPrev: false,
          ),
        SizedBox(height: 36),
      ],
    );
  }

  /// Resolves the scroll-offset delta needed to bring (chapter,page)'s leading
  /// edge to the viewport's leading edge, or null if that item isn't currently
  /// laid out. The returned value is added to the current pixels.
  double? _offsetDeltaToEntry(int chapter, int page) {
    if (!_scrollController.hasClients) return null;
    final key = _itemKeys['$chapter:$page'];
    final ctx = key?.currentContext;
    final selfBox = context.findRenderObject();
    if (ctx == null || selfBox is! RenderBox) return null;
    final itemBox = ctx.findRenderObject();
    if (itemBox is! RenderBox || !itemBox.attached) return null;
    // The list scrolls in unscaled pixels inside PhotoView.
    final edge = _reverse ? selfBox.size.topRight(Offset.zero) : Offset.zero;
    final local = itemBox.globalToLocal(selfBox.localToGlobal(edge));
    if (_axis == Axis.vertical) return -local.dy;
    return _reverse ? local.dx - itemBox.size.width : -local.dx;
  }

  /// Scrolls (animated or instant) so that (chapter,page) sits at the leading
  /// edge.
  ///
  /// Explicit jumps (no [maxStepExtent]) re-pivot the scroll view onto the
  /// target instead of scrolling to it — see [_repivot]. Scrolling can only be
  /// exact for the pivot itself: the extent of every entry between the pivot
  /// and the target is baked into the target's offset, and until an image has
  /// loaded its entry is a fixed placeholder, so those offsets are wrong by
  /// pages and keep shifting as the images arrive.
  ///
  /// Tap-to-turn keeps the scrolling path: its target is the adjacent entry,
  /// laid out or at most a couple of viewports away, and rapid taps are meant
  /// to advance gradually rather than teleport. For an off-screen target we
  /// iterate: estimate a scroll offset from the index distance to a laid-out
  /// reference item, jump, let the frame lay out, then read the real delta
  /// and correct.
  Future<void> _goToEntry(
    int chapter,
    int page, {
    required bool animate,
    bool center = false,
    bool lowerHalf = false,
    bool Function()? isCurrent,
    double? maxStepExtent,
  }) async {
    bool isStale() => isCurrent != null && !isCurrent();
    if (isStale()) return;

    if (maxStepExtent == null) {
      if (_indexOfEntry(chapter, page) != _anchorIndex) {
        _repivot(chapter, page);
        return;
      }
      // The pivot is the one entry whose offset is exact by construction.
      await _applyScroll(
        _landingOffset(chapter, page, center, lowerHalf),
        animate: animate,
      );
      return;
    }

    if (!_scrollController.hasClients) return;

    // Fast path: target already laid out — one precise move.
    final delta = _offsetDeltaToEntry(chapter, page);
    if (delta != null) {
      await _applyScroll(
        _scrollController.position.pixels +
            delta +
            _landingOffset(chapter, page, center, lowerHalf),
        animate: animate,
      );
      return;
    }

    // Iterative approach for off-screen targets.
    final targetIdx = _indexOfEntry(chapter, page);
    final currentIdx = _indexOfEntry(reader.chapter, reader.page);
    final maxAttempts = math.min(
      32,
      math.max(6, (targetIdx - currentIdx).abs() * 2),
    );
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (!_scrollController.hasClients || !mounted || isStale()) return;
      final pos = _scrollController.position;

      // Find any currently laid-out image entry to use as a reference point.
      final ref = _firstLaidOutEntry();
      if (ref == null) {
        // Nothing measurable yet: step toward the target so an unresolved
        // middle target cannot be mistaken for the scroll tail.
        await _applyScroll(
          pos.pixels +
              (targetIdx < currentIdx ? -maxStepExtent : maxStepExtent),
          animate: false,
        );
        await WidgetsBinding.instance.endOfFrame;
        if (isStale()) return;
        continue;
      }

      final refDelta = _offsetDeltaToEntry(ref.chapter, ref.page) ?? 0;
      final refIdx = _indexOfEntry(ref.chapter, ref.page);
      if (refIdx == targetIdx) {
        await _applyScroll(
          pos.pixels +
              refDelta +
              _landingOffset(chapter, page, center, lowerHalf),
          animate: animate,
        );
        return;
      }
      // Estimate per-entry extent from the reference item's own size.
      final unit = _entryExtent(ref) ?? (reader.size.height);
      final estimate = estimateContinuousTurnOffset(
        currentPixels: pos.pixels,
        referenceDelta: refDelta,
        targetIndex: targetIdx,
        referenceIndex: refIdx,
        itemExtent: unit,
        minScrollExtent: pos.minScrollExtent,
        maxScrollExtent: pos.maxScrollExtent,
        maxStepExtent: maxStepExtent,
      );
      await _applyScroll(estimate, animate: false);
      await WidgetsBinding.instance.endOfFrame;
      if (isStale()) return;

      // Did the target come into layout? If so, finish precisely.
      final d = _offsetDeltaToEntry(chapter, page);
      if (d != null) {
        await _applyScroll(
          _scrollController.position.pixels +
              d +
              _landingOffset(chapter, page, center, lowerHalf),
          animate: animate,
        );
        return;
      }
    }
  }

  /// Makes (chapter, page) the pivot and shows it at the leading edge.
  ///
  /// The pivot is laid out at scroll offset 0 and entries before it grow into
  /// negative offsets, so no image loading anywhere can move it — the same
  /// guarantee that makes opening the reader on a restored page exact. Both
  /// slivers are re-keyed so their children are rebuilt for the new index
  /// mapping; the per-entry GlobalKeys carry the already-decoded images over.
  void _repivot(int chapter, int page) {
    if (!mounted || _entries.isEmpty) return;
    // _indexOfEntry falls back to the chapter's first image; anchor on what
    // it resolved to, so later _rebuildEntries calls agree with it.
    final index = _indexOfEntry(chapter, page);
    final entry = _entries[index];
    if (entry.isImage) {
      chapter = entry.chapter;
      page = entry.page;
    }
    _cancelProgrammaticPageTurn();
    if (prepareToPrevChapter || prepareToNextChapter) {
      prepareToPrevChapter = false;
      prepareToNextChapter = false;
      jumpToPrevChapter = false;
      jumpToNextChapter = false;
      context.readerScaffold.setFloatingButton(0);
    }
    setState(() {
      _anchorChapter = chapter;
      _anchorPage = page;
      _anchorIndex = index;
      _pivotGeneration++;
      _centerKey = GlobalKey();
    });
    // The offset may already be 0, in which case jumpTo stays silent and the
    // scroll listener would never re-read the page under the new layout.
    _schedulePositionResolve();
    if (!_scrollController.hasClients) return;
    _repivoting = true;
    try {
      _scrollController.jumpTo(0);
    } finally {
      _repivoting = false;
    }
  }

  double get _visiblePageHeight =>
      reader.size.height / (photoViewController.scale ?? 1.0);

  /// Where the viewport's leading edge comes to rest relative to the target
  /// page's: half way down for the [lowerHalf] of a page turned by halves, and
  /// with [center] on, above it so a page — or the half of one — shorter than
  /// the viewport sits vertically centered. Taller pages stay pinned to the top
  /// so their top isn't clipped (issue #117-2).
  double _landingOffset(int chapter, int page, bool center, bool lowerHalf) {
    if ((!center && !lowerHalf) ||
        reader.mode != ReaderMode.continuousTopToBottom) {
      return 0;
    }
    final ctx = _itemKeys['$chapter:$page']?.currentContext;
    final box = ctx?.findRenderObject();
    if (box is! RenderBox || !box.attached) return 0;
    final halves = _turnsByHalves(ctx!, box);
    final stopExtent = halves ? box.size.height / 2 : box.size.height;
    var offset = halves && lowerHalf ? stopExtent : 0.0;
    final viewExtent = _visiblePageHeight;
    if (center && stopExtent < viewExtent) {
      offset -= (viewExtent - stopExtent) / 2;
    }
    return offset;
  }

  /// Whether a page turn stops on each half of this page: it is shown split
  /// and too tall for one screen, so a turn to the next page would skip the
  /// part of its lower half that never came into view.
  bool _turnsByHalves(BuildContext pageContext, RenderBox box) {
    if (box.size.height <= _visiblePageHeight) return false;
    var split = false;
    void visit(Element element) {
      if (element is StatefulElement && element.state is _ComicImageState) {
        split = (element.state as _ComicImageState).isShownSplit;
        return;
      }
      element.visitChildren(visit);
    }

    (pageContext as Element).visitChildren(visit);
    return split;
  }

  bool _entryTurnsByHalves(_ContinuousReaderEntry entry) {
    if (!entry.isImage || _widePageSplit == WidePageSplit.off) return false;
    final ctx = _itemKeys['${entry.chapter}:${entry.page}']?.currentContext;
    final box = ctx?.findRenderObject();
    if (box is! RenderBox || !box.attached) return false;
    return _turnsByHalves(ctx!, box);
  }

  bool _isOnLowerHalf(_ContinuousReaderEntry entry) {
    final ctx = _itemKeys['${entry.chapter}:${entry.page}']?.currentContext;
    final box = ctx?.findRenderObject();
    final start = _offsetDeltaToEntry(entry.chapter, entry.page);
    if (box is! RenderBox || start == null) return false;
    final viewExtent = _visiblePageHeight;
    return isReadingLowerHalf(
      pageStart: start,
      pageExtent: box.size.height,
      viewExtent: viewExtent,
      readingLine: _readingLine(viewExtent),
    );
  }

  /// Continuous-mode page turn: move to the adjacent *image* entry in the flat
  /// [_entries] list, skipping chapter-join separators and crossing chapter
  /// boundaries (seamless). Scrolling — never a page-number rebuild — so it
  /// neither reloads the chapter (issue #117-4) nor stalls on a join page
  /// (issue #117-5). Returns false at a hard boundary (no adjacent image) so
  /// the caller falls back to chapter navigation.
  @override
  bool turnPage(bool forward) {
    if (_entries.isEmpty) return false;
    final intended = _pageTurnCoordinator.intendedTarget;
    final curIdx = intended == null
        ? _indexOfEntry(reader.chapter, reader.page)
        : _indexOfEntry(intended.entry.chapter, intended.entry.page);
    final current = intended?.entry ?? _entries[curIdx];
    final fromComments = intended == null && _readingComments;
    if (fromComments && !forward && current.isImage) {
      // Back from the chapter comments shows the chapter's last page.
      _requestTurn((entry: current, lowerHalf: true));
      return true;
    }
    // A split page taller than the screen takes two turns, one per half.
    if (!fromComments && _entryTurnsByHalves(current)) {
      final onLower = intended?.lowerHalf ?? _isOnLowerHalf(current);
      if (forward != onLower) {
        _requestTurn((entry: current, lowerHalf: forward));
        return true;
      }
    }
    final step = forward ? 1 : -1;
    for (var i = curIdx + step; i >= 0 && i < _entries.length; i += step) {
      final entry = _entries[i];
      if (!entry.isImage) continue;
      // Turning back lands on the previous page's last half.
      _requestTurn((entry: entry, lowerHalf: !forward));
      return true;
    }
    if (seamlessChapterReading) {
      final chapterImages = _continuousChapterImages[current.chapter];
      final atBoundary =
          current.isImage &&
          chapterImages != null &&
          (forward ? current.page >= chapterImages.length : current.page <= 1);
      final adjacentChapter = reader.visibleChapterFrom(
        current.chapter,
        forward ? 1 : -1,
      );
      if (atBoundary && adjacentChapter != null) {
        _requestBoundaryTurn(adjacentChapter, forward: forward);
        return true;
      }
    }
    // No adjacent image in the loaded window — let the caller try chapter nav.
    return false;
  }

  void _requestTurn(_TurnStop stop) {
    if (_boundaryTurnChapter != null) {
      _turnInteractionGeneration++;
      _boundaryTurnChapter = null;
    }
    _futurePosition = null;
    unawaited(_pageTurnCoordinator.request(stop));
  }

  Future<void> _prepareTurnTarget(
    _TurnStop stop,
    bool Function() isCurrent,
  ) async {
    final entry = stop.entry;
    if (!mounted || !entry.isImage) return;
    try {
      await _precacheImageEntry(entry, context);
    } catch (_) {
      // Keep the normal image error UI reachable when warm-up fails.
    }
  }

  Future<void> _navigateTurnTarget(_TurnStop stop, bool Function() isCurrent) {
    final entry = stop.entry;
    if (!mounted || !entry.isImage || !isCurrent()) return Future.value();
    final center =
        appdata.settings.getReaderSetting(
          reader.cid,
          reader.type.sourceKey,
          'readerCenterPageOnTurn',
        ) ==
        true;
    final animate = reader.enablePageAnimation(reader.cid, reader.type);
    _futurePosition = null;
    return _goToEntry(
      entry.chapter,
      entry.page,
      animate: animate,
      center: center,
      lowerHalf: stop.lowerHalf,
      isCurrent: isCurrent,
      maxStepExtent:
          (reader.mode == ReaderMode.continuousTopToBottom
              ? reader.size.height
              : reader.size.width) *
          2,
    );
  }

  void _requestBoundaryTurn(int chapter, {required bool forward}) {
    if (_boundaryTurnChapter != null) return;
    _boundaryTurnChapter = chapter;
    final generation = _turnInteractionGeneration;
    unawaited(
      _ensureContinuousChapterLoaded(chapter, retry: !reader.autoPageTurning)
          .then((_) {
            if (!mounted ||
                generation != _turnInteractionGeneration ||
                _boundaryTurnChapter != chapter) {
              return;
            }
            final images = _continuousChapterImages[chapter];
            if (images == null || images.isEmpty) {
              reader._onChapterLoadFailed();
              return;
            }
            final targetPage = forward ? 1 : images.length;
            final targets = _entries.where(
              (entry) =>
                  entry.isImage &&
                  entry.chapter == chapter &&
                  entry.page == targetPage,
            );
            if (targets.isEmpty) return;
            final stop = (entry: targets.first, lowerHalf: !forward);
            unawaited(_pageTurnCoordinator.request(stop));
          })
          .whenComplete(() {
            if (_boundaryTurnChapter == chapter) {
              _boundaryTurnChapter = null;
            }
          }),
    );
  }

  @override
  bool jumpToChapter(int chapter, {bool toLastPage = false}) {
    // Non-seamless is keyed by chapter and remounts via the caller's rebuild.
    if (!seamlessChapterReading) return false;
    // Scrollable only if the chapter is already loaded; else fall back to a
    // remount+reload (return false) since scrolling can't reach an unloaded one.
    final images = _continuousChapterImages[chapter];
    if (images == null || images.isEmpty) return false;
    final targetPage = toLastPage ? images.length : 1;
    reader.chapter = chapter;
    reader.images = images;
    reader._loadedChapter = chapter;
    reader.page = targetPage;
    context.readerScaffold.update();
    final animate = reader.enablePageAnimation(reader.cid, reader.type);
    _futurePosition = null;
    _goToEntry(chapter, targetPage, animate: animate);
    return true;
  }

  /// Scroll-axis extent of a laid-out entry, or null if not laid out.
  double? _entryExtent(_ContinuousReaderEntry entry) {
    final ctx = _itemKeys['${entry.chapter}:${entry.page}']?.currentContext;
    final box = ctx?.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    return reader.mode == ReaderMode.continuousTopToBottom
        ? box.size.height
        : box.size.width;
  }

  /// The first image entry that currently has an attached render box.
  _ContinuousReaderEntry? _firstLaidOutEntry() {
    for (final entry in _entries) {
      if (!entry.isImage) continue;
      final ctx = _itemKeys['${entry.chapter}:${entry.page}']?.currentContext;
      final box = ctx?.findRenderObject();
      if (box is RenderBox && box.attached) return entry;
    }
    return null;
  }

  /// The last image entry that currently has an attached render box — the
  /// trailing edge of laid-out content. Used to resolve the reading position
  /// when scrolled to the very bottom, where a short final image sits below the
  /// viewport's leading edge and the straddle search misses it (issue #115).
  _ContinuousReaderEntry? _lastLaidOutImageEntry() {
    for (var i = _entries.length - 1; i >= 0; i--) {
      final entry = _entries[i];
      if (!entry.isImage) continue;
      final ctx = _itemKeys['${entry.chapter}:${entry.page}']?.currentContext;
      final box = ctx?.findRenderObject();
      if (box is RenderBox && box.attached) return entry;
    }
    return null;
  }

  Future<void> _applyScroll(double offset, {required bool animate}) async {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final target = offset.clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if (animate) {
      await _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.ease,
      );
    } else {
      _scrollController.jumpTo(target);
    }
  }

  @override
  Future<void> animateToPage(int page) {
    return _goToEntry(reader.chapter, page, animate: true);
  }

  @override
  void handleDoubleTap(Offset location) {
    if (reader.effectiveSetting('quickCollectImage') == 'DoubleTap') {
      final target = getImageTargetByOffset(location);
      if (target != null) {
        context.readerScaffold.addImageFavorite(target: target);
      }
      return;
    }
    final initialScale = photoViewController.getInitialScale?.call();
    if (initialScale == null) return;
    const zoomFactor = 1.75;
    final zoomIn = photoViewController.scale == initialScale;
    final target = zoomIn ? initialScale * zoomFactor : initialScale;
    final box = context.findRenderObject() as RenderBox;
    // Cancel the displacement caused by scaling around the viewport center.
    final toCenter = box.size.center(Offset.zero) - box.globalToLocal(location);
    photoViewController.animateScale?.call(
      target,
      zoomIn ? toCenter * (zoomFactor - 1) : Offset.zero,
    );
    onScaleUpdate(target);
  }

  @override
  void handleLongPressDown(Offset location) {
    if (reader.effectiveSetting('longPressAction') != 'zoom' ||
        delayedIsScrolling) {
      return;
    }
    double target = photoViewController.getInitialScale!.call()! * 1.75;
    var size = reader.size;
    Offset zoomPosition;
    if (reader.effectiveSetting('longPressZoomPosition') != 'center') {
      zoomPosition = Offset(
        size.width / 2 - location.dx,
        size.height / 2 - location.dy,
      );
    } else {
      zoomPosition = Offset(0, 0);
    }
    photoViewController.animateScale?.call(target, zoomPosition);
    onScaleUpdate(target);
    isLongPressing = true;
  }

  @override
  void handleLongPressUp(Offset location) {
    if (!isLongPressing) {
      return;
    }
    double target = photoViewController.getInitialScale!.call()!;
    photoViewController.animateScale?.call(target);
    onScaleUpdate(target);
    isLongPressing = false;
  }

  @override
  void toPage(int page) {
    _futurePosition = null;
    _goToEntry(reader.chapter, page, animate: false);
  }

  @override
  void handleKeyEvent(KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.controlLeft ||
        event.logicalKey == LogicalKeyboardKey.controlRight) {
      setState(() {
        if (event is KeyDownEvent) {
          isCTRLPressed = true;
        } else if (event is KeyUpEvent) {
          isCTRLPressed = false;
        }
      });
    }
    if (event is KeyUpEvent) {
      return;
    }
    bool? forward;
    if (reader.mode == ReaderMode.continuousLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = true;
    } else if (reader.mode == ReaderMode.continuousRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = true;
    } else if (reader.mode == ReaderMode.continuousTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      forward = true;
    } else if (reader.mode == ReaderMode.continuousTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      forward = false;
    } else if (reader.mode == ReaderMode.continuousLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = false;
    } else if (reader.mode == ReaderMode.continuousRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = false;
    }
    if (forward == true) {
      scrollController.animateTo(
        scrollController.offset + context.height * 0.25,
        duration: const Duration(milliseconds: 200),
        curve: Curves.ease,
      );
    } else if (forward == false) {
      scrollController.animateTo(
        scrollController.offset - context.height * 0.25,
        duration: const Duration(milliseconds: 200),
        curve: Curves.ease,
      );
    }
  }

  @override
  bool handleOnTap(Offset location) {
    if (delayedIsScrolling) {
      return true;
    }
    return false;
  }

  @override
  _ReaderImageTarget? getImageTargetByOffset(Offset offset) {
    if (reader.isLoading) return null;
    for (final imageState in imageStates) {
      if ((imageState as _ComicImageState).containsPoint(offset)) {
        final provider = imageState.widget.image;
        if (provider is! ReaderImageProvider) continue;
        final chapter = reader.widget.chapters == null
            ? 1
            : reader.widget.chapters!.ids.toList().indexOf(provider.eid) + 1;
        final images = _continuousChapterImages[chapter];
        if (images == null || images.isEmpty) return null;
        return _ReaderImageTarget(
          provider: provider,
          chapter: chapter,
          maxPage: images.length,
          coverKey: images.first,
        );
      }
    }
    return null;
  }
}

class _SwipeChangeChapterProgress extends StatefulWidget {
  const _SwipeChangeChapterProgress({this.controller, required this.isPrev});

  final ScrollController? controller;

  final bool isPrev;

  @override
  State<_SwipeChangeChapterProgress> createState() =>
      _SwipeChangeChapterProgressState();
}

class _SwipeChangeChapterProgressState
    extends State<_SwipeChangeChapterProgress> {
  double value = 0;

  late final isPrev = widget.isPrev;

  ScrollController? controller;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      controller = widget.controller;
      controller!.addListener(onScroll);
    }
  }

  @override
  void didUpdateWidget(covariant _SwipeChangeChapterProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      controller?.removeListener(onScroll);
      controller = widget.controller;
      controller?.addListener(onScroll);
      if (value != 0) {
        setState(() {
          value = 0;
        });
      }
    }
  }

  @override
  void dispose() {
    super.dispose();
    controller?.removeListener(onScroll);
  }

  void onScroll() {
    var position = controller!.position.pixels;
    var offset = isPrev
        ? controller!.position.minScrollExtent - position
        : position - controller!.position.maxScrollExtent;
    var newValue = offset / _kChangeChapterOffset;
    newValue = newValue.clamp(0.0, 1.0);
    if (newValue != value) {
      setState(() {
        value = newValue;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final msg = widget.isPrev
        ? "Swipe down for previous chapter".tl
        : "Swipe up for next chapter".tl;

    return CustomPaint(
      painter: _ProgressPainter(
        value: value,
        backgroundColor: context.colorScheme.surfaceContainerLow,
        color: context.colorScheme.surfaceContainerHighest,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            widget.isPrev ? Icons.arrow_downward : Icons.arrow_upward,
            color: context.colorScheme.onSurface,
            size: 16,
          ),
          const SizedBox(width: 4),
          Flexible(child: Text(msg)),
        ],
      ).paddingVertical(6).paddingHorizontal(16),
    );
  }
}

class _ProgressPainter extends CustomPainter {
  final double value;

  final Color backgroundColor;

  final Color color;

  const _ProgressPainter({
    required this.value,
    required this.backgroundColor,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromLTRBR(0, 0, size.width, size.height, Radius.circular(16)),
      paint,
    );

    paint.color = color;
    canvas.drawRRect(
      RRect.fromLTRBR(
        0,
        0,
        size.width * value,
        size.height,
        Radius.circular(16),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return oldDelegate is! _ProgressPainter ||
        oldDelegate.value != value ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.color != color;
  }
}
