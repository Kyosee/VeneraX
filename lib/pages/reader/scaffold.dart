part of 'reader.dart';

const _readerChromeAnimationDuration = Duration(milliseconds: 140);

// Native sliders can return values just below an integer page.
@visibleForTesting
int readerPageFromSliderValue(double value) => value.round();

class _ReaderScaffold extends StatefulWidget {
  const _ReaderScaffold({required this.child});

  final Widget child;

  @override
  State<_ReaderScaffold> createState() => _ReaderScaffoldState();
}

class _ReaderScaffoldState extends State<_ReaderScaffold> {
  bool _isOpen = false;

  static const kTopBarHeight = 56.0;

  static const kBottomBarHeight = 105.0;

  bool get isOpen => _isOpen;

  bool get isReversed =>
      context.reader.mode == ReaderMode.galleryRightToLeft ||
      context.reader.mode == ReaderMode.continuousRightToLeft;

  int showFloatingButtonValue = 0;

  var lastValue = 0;

  _ReaderGestureDetectorState? _gestureDetectorState;

  void setFloatingButton(int value) {
    lastValue = showFloatingButtonValue;
    if (value == 0) {
      if (showFloatingButtonValue != 0) {
        showFloatingButtonValue = 0;
        update();
      }
    }
    if (value == 1 && showFloatingButtonValue == 0) {
      showFloatingButtonValue = 1;
      update();
    } else if (value == -1 && showFloatingButtonValue == 0) {
      showFloatingButtonValue = -1;
      update();
    }
  }

  _DragListener? _imageFavoriteDragListener;

  void addDragListener() async {
    if (!mounted) return;

    // 横向阅读的时候, 如果纵向滑就触发收藏, 纵向阅读的时候, 如果横向滑动就触发收藏
    if (context.reader.effectiveSetting('quickCollectImage') == 'Swipe') {
      if (_imageFavoriteDragListener == null) {
        double crossAxisDistance = 0;
        double mainAxisDistance = 0;
        bool startedAtEdge = false;
        bool startedZoomed = false;
        _ReaderImageTarget? target;
        // 系统返回手势（iOS 滑动返回、安卓手势导航）从屏幕左右边缘起始；
        // 该区域起始的拖动不参与滑动收藏判定，否则返回手势会被误认成收藏。
        const edgeExclusion = 44.0;
        _imageFavoriteDragListener = _DragListener(
          onStart: (point, imageTarget) {
            crossAxisDistance = 0;
            mainAxisDistance = 0;
            var width = context.reader.size.width;
            startedAtEdge =
                point.dx < edgeExclusion || point.dx > width - edgeExclusion;
            // 图片放大后单指拖动是平移图片，不应被判成滑动收藏（#143）。
            startedZoomed =
                context.reader._imageViewController?.isImageZoomed ?? false;
            target = imageTarget;
          },
          onMove: (offset) {
            // 每次读取当前阅读模式：监听器只注册一次，若捕获创建时的模式，
            // 阅读中途切换方向后收藏手势的轴向判断会一直沿用旧模式。
            switch (context.reader.mode) {
              case ReaderMode.continuousTopToBottom:
              case ReaderMode.galleryTopToBottom:
                crossAxisDistance += offset.dx;
                mainAxisDistance += offset.dy;
              case ReaderMode.continuousLeftToRight:
              case ReaderMode.galleryLeftToRight:
              case ReaderMode.galleryRightToLeft:
              case ReaderMode.continuousRightToLeft:
                crossAxisDistance += offset.dy;
                mainAxisDistance += offset.dx;
            }
          },
          onEnd: () {
            // 除跨轴位移达标外，还要求整段手势明显以跨轴为主：长距离翻页/滚动
            // 里的斜向漂移（主轴位移远大于跨轴）不应触发收藏。放大状态下（拖动=
            // 平移图片）整段手势不参与收藏判定。
            final zoomedNow =
                context.reader._imageViewController?.isImageZoomed ?? false;
            if (target != null &&
                !startedAtEdge &&
                !startedZoomed &&
                !zoomedNow &&
                crossAxisDistance.abs() > 150 &&
                crossAxisDistance.abs() > mainAxisDistance.abs() * 2) {
              addImageFavorite(target: target);
            }
            crossAxisDistance = 0;
            mainAxisDistance = 0;
          },
        );
      }
      _gestureDetectorState!.addDragListener(_imageFavoriteDragListener!);
    } else if (_imageFavoriteDragListener != null) {
      _gestureDetectorState!.removeDragListener(_imageFavoriteDragListener!);
    }
  }

  @override
  void initState() {
    sliderFocus.canRequestFocus = false;
    sliderFocus.addListener(() {
      if (sliderFocus.hasFocus) {
        sliderFocus.nextFocus();
      }
    });
    super.initState();
    // Refresh the translation status badge as pages start/finish/fail; the
    // top bar lives in an OverlayEntry that a parent setState won't rebuild.
    ImageTranslationService.instance.addListener(_onTranslationStatusChanged);
    Future.delayed(const Duration(milliseconds: 200), addDragListener);
    context.reader._scaffoldState = this;
  }

  void _onTranslationStatusChanged() {
    if (mounted) setState(() {});
  }

  final _repairListeners = Map<ImagesDownloadTask, VoidCallback>.identity();

  @override
  void dispose() {
    for (final entry in _repairListeners.entries) {
      entry.key.removeListener(entry.value);
    }
    ImageTranslationService.instance.removeListener(
      _onTranslationStatusChanged,
    );
    // The orientation lock belongs to the reader only: hand the device back to
    // the platform default so other pages stay unaffected.
    if (rotation != null) {
      SystemChrome.setPreferredOrientations(resolveReadingOrientations(null));
    }
    sliderFocus.dispose();
    super.dispose();
  }

  void openOrClose() {
    if (isTvApp) {
      setState(() {
        _isOpen = !_isOpen;
      });
      context.reader._onMenuToggled(_isOpen);
      if (!_isOpen) {
        context.reader.focusNode.requestFocus();
      }
      return;
    }
    // Keep the platform chrome stable for the whole reading session. Changing
    // it here changes Android's viewport while an image stream may still be
    // resolving, which can strand the rebuilt page in its loading state (#210).
    setState(() {
      _isOpen = !_isOpen;
    });
    context.reader._onMenuToggled(_isOpen);
  }

  Future<void> _openTvChaptersDrawer() async {
    final reader = context.reader;
    final chapters = reader.widget.chapters;
    if (chapters == null || chapters.length == 0) return;
    reader._tvDialogOpen = true;
    try {
      final selected = await showTvReaderChaptersDrawer(
        context: context,
        chapters: chapters,
        // Same list as the phone chapter view: custom order, duplicates
        // collapsed, the current chapter always kept.
        order: [
          for (final c in reader.chapterOrder)
            if (!reader.isChapterHidden(c) || c == reader.chapter) c,
        ],
        currentChapter: reader.chapter,
        groupOf: chapters.isGrouped ? reader.groupIndexOfChapter : null,
      );
      if (mounted && selected != null && selected != reader.chapter) {
        reader._clearTvPendingChapter();
        reader.toChapter(selected);
        if (_isOpen) openOrClose();
      }
    } finally {
      reader._tvDialogOpen = false;
      if (mounted && !_isOpen) reader.focusNode.requestFocus();
    }
  }

  Future<void> _openTvSettingsDrawer() async {
    final reader = context.reader;
    reader._tvDialogOpen = true;
    var changed = false;
    void save(String key, Object value) {
      appdata.settings.setEffectiveReaderSetting(
        reader.cid,
        reader.type.sourceKey,
        key,
        value,
      );
      changed = true;
    }

    try {
      await showTvReaderSettingsDrawer(
        context: context,
        comicTitle: reader.widget.name,
        getMode: () => reader.mode,
        getLayout: () => reader.tvLayoutMode,
        getPreload: () => reader.tvPreloadCount,
        getAutoMode: () =>
            reader.effectiveSetting('autoPageTurningMode') as String? ??
            autoTurnModePage,
        getAutoInterval: () => autoTurnIntervalOf(
          reader.effectiveSetting('autoPageTurningInterval'),
        ),
        getAutoScrollSpeed: () => autoScrollSpeedOf(
          reader.effectiveSetting('autoScrollSpeed'),
        ),
        getNightMode: () => appdata.settings['readerNightMode'] == true,
        getAutoTurning: () => reader.autoPageTurning,
        onSetMode: (mode) {
          if (mode == reader.mode) return;
          save('adaptiveReading', false);
          save('readerMode', mode.key);
          reader._refreshReadingMode();
        },
        onSetLayout: (layout) {
          save('tvLayoutMode', layout.key);
          save('tvFitWidth', layout == TvReaderLayoutMode.fitWidth);
          reader._refreshReadingMode();
        },
        onSetPreload: (count) {
          save('tvPreloadCount', count);
          reader.update();
        },
        onSetAutoMode: (mode) {
          save('autoPageTurningMode', mode);
          reader.update();
        },
        onSetAutoInterval: (interval) {
          save('autoPageTurningInterval', interval);
          reader.update();
        },
        onSetAutoScrollSpeed: (speed) {
          save('autoScrollSpeed', speed);
          reader.update();
        },
        onSetNightMode: (on) {
          appdata.settings['readerNightMode'] = on;
          changed = true;
          update();
        },
        onToggleAutoTurn: () {
          reader.toggleAutoPageTurning();
          if (_isOpen) openOrClose();
        },
      );
    } finally {
      reader._tvDialogOpen = false;
      if (changed) unawaited(appdata.saveData());
      if (mounted) {
        update();
        if (!_isOpen) reader.focusNode.requestFocus();
      }
    }
  }

  /// Reader-only orientation lock: null follows the device, false locks
  /// portrait, true locks landscape. Reverted in [dispose].
  bool? rotation;

  void update() {
    setState(() {});
  }

  /// Phones in landscape have little height to spare, so the bars collapse to a
  /// single compact row there.
  bool get compactBars =>
      App.isMobile && MediaQuery.orientationOf(context) == Orientation.landscape;

  /// Compact top bar height. The floor follows the text scale: the title area
  /// stacks a 16sp and a 12sp line when a chapter name is present, so a fixed
  /// 48 overflows once the system font is enlarged.
  double get topBarHeight => compactBars
      ? math.min(
          kTopBarHeight,
          math.max(48.0, MediaQuery.textScalerOf(context).scale(16 + 12) + 16),
        )
      : kTopBarHeight;

  double get bottomBarHeight => compactBars ? 56.0 : kBottomBarHeight;

  void toggleReadingOrientation() {
    setState(() {
      rotation = nextReadingOrientation(rotation);
    });
    SystemChrome.setPreferredOrientations(
      resolveReadingOrientations(rotation),
    );
  }

  /// Night mode overlay tint, selected by `readerNightModeColor` setting.
  Color _nightModeColor() {
    switch (appdata.settings['readerNightModeColor']) {
      case 'black':
        return const Color(0xFF000000);
      case 'red':
        return const Color(0xFF3A0000);
      case 'warm':
      default:
        return const Color(0xFF2A1800);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isTvApp) {
      final reader = context.reader;
      final chapters = reader.widget.chapters;
      final chapterTitle = chapters?.titles.elementAtOrNull(reader.chapter - 1);
      final pendingNext = reader._tvPendingNextChapter;
      final pendingTitle = pendingNext != null
          ? chapters?.titles.elementAtOrNull(pendingNext - 1)
          : null;
      return Stack(
        children: [
          Positioned.fill(child: widget.child),
          if (appdata.settings['readerNightMode'] == true)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: _nightModeColor().toOpacity(
                    ((appdata.settings['readerNightModeIntensity'] as num?)
                                ?.toDouble() ??
                            0.45)
                        .clamp(0.1, 0.85),
                  ),
                ),
              ),
            ),
          if (appdata.settings['showPageNumberInReader'] == true && !_isOpen)
            buildPageInfoText(),
          if (pendingNext != null && !_isOpen)
            Positioned(
              left: 32,
              right: 32,
              bottom: 28,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: context.colorScheme.primary.withValues(
                          alpha: 0.8,
                        ),
                        width: 1.5,
                      ),
                    ),
                    child: Text(
                      '${"Next Chapter".tl}: ${pendingTitle ?? "$pendingNext"}  ·  ${"Press again or OK to continue".tl}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_isOpen)
            Positioned.fill(
              child: TvReaderOsd(
                comicTitle: reader.widget.name,
                chapterTitle: chapterTitle,
                currentPage: reader.page,
                maxPage: reader.maxPage,
                isRtl: isReversed,
                hasChapters: chapters != null && chapters.length > 1,
                hasPrevChapter:
                    reader.visibleChapterFrom(reader.chapter, -1) != null,
                hasNextChapter:
                    reader.visibleChapterFrom(reader.chapter, 1) != null,
                autoPageTurning: reader.autoPageTurning,
                onClose: openOrClose,
                onJumpToPage: (target) {
                  reader.toPage(target);
                  update();
                },
                onPrevChapter: () {
                  reader._clearTvPendingChapter();
                  reader.toPrevChapter();
                  openOrClose();
                },
                onNextChapter: () {
                  final next = reader.visibleChapterFrom(reader.chapter, 1);
                  if (next != null) {
                    reader._clearTvPendingChapter();
                    reader.toChapter(next);
                  }
                  openOrClose();
                },
                onOpenChapters: _openTvChaptersDrawer,
                onOpenSettings: _openTvSettingsDrawer,
                onToggleAutoTurn: () {
                  reader.toggleAutoPageTurning();
                  openOrClose();
                },
              ),
            ),
        ],
      );
    }
    final isOnChapterCommentsPage = context.reader.isOnChapterCommentsPage;
    return Stack(
      children: [
        Positioned.fill(
          // Keep page turns, swipe collection and zoomed pans from becoming a
          // mid-page back gesture, including during content animations.
          child: SwipeRegionMarker(
            active: () {
              final reader = context.reader;
              return (reader.mode != ReaderMode.galleryTopToBottom &&
                      reader.mode != ReaderMode.continuousTopToBottom) ||
                  (!reader.isOnChapterCommentsPage &&
                      reader.effectiveSetting('quickCollectImage') == 'Swipe') ||
                  (reader._imageViewController?.isImageZoomed ?? false);
            },
            child: AbsorbPointer(
              absorbing: context.reader.isPageAnimating,
              child: ReaderRotationTransition(
                backgroundColor: context.reader.readerBackgroundColor,
                enabled:
                    appdata.settings['einkFullRefresh'] != true &&
                    appdata.settings['einkRipplePageTurn'] != true,
                child: widget.child,
              ),
            ),
          ),
        ),
        if (appdata.settings['readerNightMode'] == true)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: _nightModeColor().toOpacity(
                  ((appdata.settings['readerNightModeIntensity'] as num?)
                              ?.toDouble() ??
                          0.45)
                      .clamp(0.1, 0.85),
                ),
              ),
            ),
          ),
        if (appdata.settings['showPageNumberInReader'] == true &&
            !isOnChapterCommentsPage)
          buildPageInfoText(),
        if (!isOnChapterCommentsPage) buildStatusInfo(),
        Positioned(
          right: 16,
          bottom: 36,
          child: IgnorePointer(
            ignoring: showFloatingButtonValue == 0,
            child: AnimatedSlide(
              duration: _readerChromeAnimationDuration,
              curve: Curves.easeOutCubic,
              offset: showFloatingButtonValue == 0
                  ? const Offset(0, 2)
                  : Offset.zero,
              child: buildEpChangeButton(),
            ),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: topBarHeight + context.padding.top,
          child: AnimatedSlide(
            duration: _readerChromeAnimationDuration,
            curve: Curves.easeOutCubic,
            offset: _isOpen ? Offset.zero : const Offset(0, -1),
            child: RepaintBoundary(child: buildTop()),
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: AnimatedSlide(
            duration: _readerChromeAnimationDuration,
            curve: Curves.easeOutCubic,
            offset: _isOpen ? Offset.zero : const Offset(0, 1),
            child: RepaintBoundary(child: buildBottom()),
          ),
        ),
        // Topmost: an e-ink refresh must cover the bars and page info as well.
        Positioned.fill(
          child: IgnorePointer(
            child: ValueListenableBuilder<Color?>(
              valueListenable: context.reader._einkRefresher.overlay,
              builder: (context, color, _) => color == null
                  ? const SizedBox.shrink()
                  : ColoredBox(color: color),
            ),
          ),
        ),
      ],
    );
  }

  Widget buildTop() {
    final epName = context.reader.widget.chapters?.titles.elementAtOrNull(
      context.reader.chapter - 1,
    );

    return BlurEffect(
      child: Container(
        padding: EdgeInsets.only(top: context.padding.top),
        decoration: BoxDecoration(
          color: context.colorScheme.surface.toOpacity(0.92),
          border: Border(
            bottom: BorderSide(color: Colors.grey.toOpacity(0.5), width: 0.5),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.only(
            left: context.padding.left,
            right: context.padding.right,
          ),
          child: Row(
            children: [
              const SizedBox(width: 8),
              const BackButton(),
              const SizedBox(width: 8),
              Expanded(
                child: epName == null
                    ? Text(
                        context.reader.widget.name,
                        style: ts.s18,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            context.reader.widget.name,
                            style: ts.s16,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            epName,
                            style: ts.s12,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
              ),
              const SizedBox(width: 8),
              if (shouldShowChapterComments())
                Tooltip(
                  message: "Chapter Comments".tl,
                  child: IconButton(
                    icon: const Icon(Icons.comment),
                    onPressed: openChapterComments,
                  ),
                ),
              ...buildTranslationControls(),
              MenuButton(entries: buildMoreMenuEntries()),
              Tooltip(
                message: "Settings".tl,
                child: IconButton(
                  icon: const Icon(Icons.settings),
                  onPressed: openSetting,
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }

  /// Cache keys of the translated variants of the images on screen plus the
  /// comic's own render mode, or null when translation is not enabled for this
  /// comic or no image is on screen. The mode travels with the keys because
  /// the status/error markers are per rendered image, and the mode is a
  /// per-comic setting.
  ({List<String> cacheKeys, InpaintMode mode})? _currentTranslationTargets() {
    final reader = context.reader;
    if (!ImageTranslationService.enabledFor(reader.cid, reader.type.sourceKey)) {
      return null;
    }
    final (start, end) = reader.pageImageRange;
    if (start >= end) return null;
    return (
      cacheKeys: [
        for (var i = start; i < end; i++)
          ImageTranslationService.cacheKeyFor(
            reader.type.comicSource?.key,
            reader.cid,
            reader.eid,
            i + 1,
          ),
      ],
      mode: TranslationConfig.of(reader.cid, reader.type.sourceKey).mode,
    );
  }

  /// The top-bar translation affordances: a status badge (translating / failed
  /// with retry) and a toggle to peek at the original art. Empty when
  /// translation is off for this comic.
  List<Widget> buildTranslationControls() {
    final reader = context.reader;
    if (!ImageTranslationService.enabledFor(reader.cid, reader.type.sourceKey)) {
      return const [];
    }
    final service = ImageTranslationService.instance;
    final targets = _currentTranslationTargets();
    final widgets = <Widget>[];

    // Show-original toggle: lets the reader compare against the source art
    // without disabling translation in settings.
    widgets.add(
      Builder(
        builder: (buttonContext) => Tooltip(
          message: reader.showOriginalPages
              ? "Show translated".tl
              : "Show original".tl,
          triggerMode: TooltipTriggerMode.manual,
          child: IconButton(
            icon: Icon(
              reader.showOriginalPages ? Icons.translate : Icons.image_outlined,
            ),
            onPressed: reader.toggleShowOriginalPages,
            onLongPress: targets == null
                ? null
                : () {
                    final box = buttonContext.findRenderObject() as RenderBox;
                    showMenuX(context, box.localToGlobal(Offset.zero), [
                      MenuEntry(
                        icon: Icons.g_translate_rounded,
                        text: 'Re-translate this page'.tl,
                        onClick: _retranslateSelectedPage,
                      ),
                    ]);
                  },
          ),
        ),
      ),
    );

    if (targets != null && !reader.showOriginalPages) {
      PageTranslationStatus statusOf(String key) =>
          service.statusOf(key, targets.mode);
      final failed = [
        for (final key in targets.cacheKeys)
          if (statusOf(key) == PageTranslationStatus.failed) key,
      ];
      // With several images on screen, a failure, which wants a tap, is shown
      // before work still running on another.
      if (failed.isNotEmpty) {
        widgets.add(
          Tooltip(
            message:
                service.errorOf(failed.first, targets.mode) ??
                "Translation failed".tl,
            child: IconButton(
              icon: Icon(
                Icons.error_outline,
                color: context.colorScheme.error,
              ),
              onPressed: () => _retryTranslation(failed, targets.mode),
            ),
          ),
        );
      } else if (targets.cacheKeys.any(
        (key) => statusOf(key) == PageTranslationStatus.translating,
      )) {
        widgets.add(
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      }
    }
    return widgets;
  }

  Future<void> _retranslateSelectedPage() async {
    final reader = context.reader;
    final eid = reader.eid;
    final images = reader.images;
    if (images == null || _currentTranslationTargets() == null) return;
    final index = await selectImage();
    if (!mounted ||
        reader.eid != eid ||
        !identical(reader.images, images) ||
        index == null ||
        index < 0 ||
        index >= images.length) {
      return;
    }
    final page = index + 1;
    final provider = _createImageProviderFromKey(images[index], context, page);
    // Explicit translation also works while the reader displays original art.
    final config = TranslationConfig.of(provider.cid, provider.sourceKey);
    final key = ImageTranslationService.cacheKeyFor(
      provider.sourceKey,
      provider.cid,
      eid,
      page,
      config: config,
    );
    final legacyKey = ImageTranslationService.legacyCacheKeyFor(
      images[index],
      provider.sourceKey,
      provider.cid,
      eid,
      config: config,
    );
    final service = ImageTranslationService.instance;
    if (service.statusOf(key, config.mode) == PageTranslationStatus.translating) {
      context.showMessage(message: 'Translating'.tl);
      return;
    }
    await showConfirmDialog(
      context: context,
      title: 'Re-translate this page'.tl,
      content: 'Translate page @page again? A paid service may charge for this request.'
          .tlParams({'page': page}),
      onConfirm: () async {
        try {
          final bytes = await provider.loadOriginal();
          if (!mounted) return;
          final chapter = ImageTranslationService.chapterIdentity(
            sourceKey: provider.sourceKey,
            cid: provider.cid,
            eid: eid,
            config: config,
            comicTitle: provider.comicTitle,
            chapterTitle: provider.chapterTitle,
            comicCover: provider.comicCover,
          );
          final replaced = await service.retranslatePage(
            key,
            '${provider.cid}@${provider.sourceKey}',
            bytes,
            config,
            chapter: chapter,
            legacyCacheKey: legacyKey,
          );
          if (!mounted) return;
          if (!replaced) {
            final previous = ImageTranslationService.pageTranslation(
              key,
              legacyKey,
            );
            context.showMessage(
              message: previous.isEmpty
                  ? 'No translatable text found on this page'.tl
                  : 'No translatable text found. Previous translation kept.'.tl,
            );
          }
        } catch (e, s) {
          Log.error('Image Translation', 'Single-page translation failed: $e', s);
          if (mounted) context.showMessage(message: 'Translation failed'.tl);
        }
      },
    );
  }

  bool _visiblePageHasTranslation() {
    final reader = context.reader;
    if (!ImageTranslationService.isEnabledForComic(
      reader.cid,
      reader.type.sourceKey,
    )) {
      return false;
    }
    final images = reader.images;
    if (images == null) return false;
    final (first, end) = reader.pageImageRange;
    for (var i = first; i < end && i < images.length; i++) {
      final source = reader.type.comicSource?.key;
      final key = ImageTranslationService.cacheKeyFor(
        source,
        reader.cid,
        reader.eid,
        i + 1,
      );
      final legacyKey = ImageTranslationService.legacyCacheKeyFor(
        images[i],
        source,
        reader.cid,
        reader.eid,
      );
      if (ImageTranslationService.pageTranslation(key, legacyKey).isNotEmpty) {
        return true;
      }
    }
    return false;
  }

  Future<void> _viewPageTranslation() async {
    final reader = context.reader;
    final images = reader.images, eid = reader.eid;
    if (images == null) return;
    final index = await selectImage();
    if (!mounted ||
        index == null ||
        index < 0 ||
        index >= images.length ||
        reader.eid != eid ||
        !identical(reader.images, images)) {
      return;
    }
    final provider = _createImageProviderFromKey(
      images[index],
      context,
      index + 1,
    );
    final key = provider.translationKey;
    if (key == null) return;
    final regions = ImageTranslationService.pageTranslation(
      key,
      provider.legacyTranslationKey,
    );
    if (regions.isEmpty) {
      context.showMessage(
        message: 'No translatable text found on this page'.tl,
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => ContentDialog(
        title: 'View page translation'.tl,
        content: SelectableText(regions.map((r) => r.text).join('\n\n')),
      ),
    );
  }

  void _retryTranslation(List<String> cacheKeys, InpaintMode mode) {
    final service = ImageTranslationService.instance;
    var error = service.errorOf(cacheKeys.first, mode);
    for (final key in cacheKeys) {
      service.clearFailure(key, mode);
    }
    // Dropping the cached image entries makes the providers reload and
    // re-schedule the pages; the failure back-off was just cleared so they run
    // immediately.
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    if (mounted) setState(() {});
    if (error != null) {
      context.showMessage(message: error);
    }
  }

  bool _isImageLiked(int imageNumber) => ImageFavoriteManager().has(
    context.reader.cid,
    context.reader.type.sourceKey,
    context.reader.eid,
    imageNumber,
    context.reader.chapter,
  );

  /// Whether an image on screen is collected. Several can share the screen;
  /// collecting asks which one.
  bool isLiked() {
    final (start, end) = context.reader.pageImageRange;
    for (var i = start; i < end; i++) {
      if (_isImageLiked(i + 1)) return true;
    }
    return false;
  }

  /// Whether the in-reader download button should show: only for online source
  /// comics (not local ones, whose images are file:// paths) that aren't already
  /// fully downloaded, and whose source can actually download (#16).
  bool canDownloadFromReader({_ReaderImageTarget? target}) {
    final reader = context.reader;
    if (reader.type == ComicType.local) return false;
    final source = ComicSource.find(reader.type.sourceKey);
    if (source == null || source.loadComicPages == null) return false;
    final imageKey = target?.provider.imageKey ?? reader.images?.firstOrNull;
    if (imageKey?.startsWith('file://') == true) {
      return false;
    }
    return true;
  }

  /// Queue a download from inside the reader. For a multi-chapter comic this
  /// downloads the chapter currently open; for a single-chapter comic it
  /// downloads the whole thing. Mirrors the dedup checks the detail page uses
  /// so tapping it twice is harmless (#16).
  void redownloadChapter(String chapterId) async {
    final reader = context.reader;
    final manager = LocalManager();
    final source = reader.type.comicSource;
    if (source == null || reader.type == ComicType.local) return;
    if (!await ensureDownloadStorageWritable() || !mounted) return;
    if (manager.isDownloading(reader.cid, reader.type)) {
      showToast(message: 'The comic is downloading'.tl, context: context);
      return;
    }
    final local = manager.find(reader.cid, reader.type);
    if (local == null) return;
    final task = ImagesDownloadTask(
      source: source,
      comicId: reader.cid,
      comicTitle: reader.widget.name,
      chapters: local.hasChapters ? [chapterId] : null,
      redownload: true,
    );
    void onComplete() {
      if (!task.isComplete &&
          manager.downloadingTasks.any((item) => identical(item, task))) {
        return;
      }
      task.removeListener(onComplete);
      _repairListeners.remove(task);
      if (!task.isComplete || !mounted || !reader.mounted) return;
      reader._openingImage = reader.images == null
          ? reader.page
          : reader.pageImageRange.$1 + 1;
      reader.images = null;
      reader.isLoading = true;
      reader.chapterJumpNonce++;
      reader.update();
    }

    task.addListener(onComplete);
    _repairListeners[task] = onComplete;
    manager.addTask(task);
    showToast(message: 'Download started'.tl, context: context);
  }

  void downloadFromReader({String? chapterId}) async {
    final reader = context.reader;
    final source = ComicSource.find(reader.type.sourceKey);
    if (source == null) return;
    final chapters = reader.widget.chapters;

    if (chapters == null) {
      // Single-chapter comic: download the whole comic if not already done.
      if (LocalManager().isDownloading(reader.cid, reader.type) ||
          LocalManager().isDownloaded(reader.cid, reader.type, 0)) {
        showToast(message: "Already downloaded".tl, context: context);
        return;
      }
      if (!await ensureDownloadStorageWritable()) return;
      LocalManager().addTask(
        ImagesDownloadTask(
          source: source,
          comicId: reader.cid,
          comicTitle: reader.widget.name,
        ),
      );
      if (!mounted) return;
      showToast(message: "Download started".tl, context: context);
      return;
    }

    // Multi-chapter: download just the chapter currently being read.
    final eid = chapterId ?? reader.eid;
    final local = LocalManager().find(reader.cid, reader.type);
    if (local != null && local.downloadedChapters.contains(eid)) {
      showToast(message: "Already downloaded".tl, context: context);
      return;
    }
    if (LocalManager().isDownloading(reader.cid, reader.type)) {
      // A task already exists; appending a single chapter to a running task is
      // out of scope here, so point the user at the queue instead of silently
      // doing nothing.
      showToast(message: "The comic is downloading".tl, context: context);
      return;
    }
    if (!await ensureDownloadStorageWritable()) return;
    LocalManager().addTask(
      ImagesDownloadTask(
        source: source,
        comicId: reader.cid,
        comicTitle: reader.widget.name,
        chapters: [eid],
      ),
    );
    if (!mounted) return;
    showToast(message: "Download started".tl, context: context);
  }

  void addImageFavorite({_ReaderImageTarget? target}) async {
    // 章节评论页不是图片页：滑动收藏 / 双击收藏手势在此会被误触发，
    // 既没有可收藏的图片，按页码换算出的索引还会越过图片列表导致崩溃，直接忽略。
    if (target == null &&
        (context.reader.isLoading || context.reader.isOnChapterCommentsPage)) {
      return;
    }
    try {
      final reader = context.reader;
      final images = reader.images;
      final coverKey = target?.coverKey ?? images?.firstOrNull;
      if (coverKey == null) return;
      if ((target?.provider.imageKey ?? coverKey).startsWith('file://')) {
        showToast(
          message: "Local comic collection is not supported at present".tl,
          context: context,
        );
        return;
      }
      String id = context.reader.cid;
      int ep = target?.chapter ?? reader.chapter;
      String eid = target?.provider.eid ?? reader.eid;
      String title = context.reader.history!.title;
      String subTitle = context.reader.history!.subtitle;
      int maxPage = target?.maxPage ?? images!.length;
      int? page = target?.provider.page;
      if (page == null) {
        final selected = await selectImage();
        if (!mounted ||
            selected == null ||
            reader.eid != eid ||
            !identical(reader.images, images)) {
          return;
        }
        page = selected + 1;
      }
      if (page < 1 || page > maxPage) return;
      String sourceKey = context.reader.type.sourceKey;
      String imageKey = target?.provider.imageKey ?? images![page - 1];
      List<String> tags = context.reader.widget.tags;
      String author = context.reader.widget.author;

      var epName =
          context.reader.widget.chapters?.titles.elementAtOrNull(ep - 1) ??
          "E$ep";
      var translatedTags = tags.map((e) => e.translateTagsToCN).toList();

      if (ImageFavoriteManager().has(id, sourceKey, eid, page, ep)) {
        ImageFavoriteManager().deleteImageFavorite([
          ImageFavorite(page, imageKey, null, eid, id, ep, sourceKey, epName),
        ]);
        showToast(
          message: "Uncollected the image".tl,
          context: context,
          seconds: 1,
        );
      } else {
        ImageFavoritesComic loadComic() =>
            ImageFavoriteManager().find(id, sourceKey) ??
            ImageFavoritesComic(
              id,
              [],
              title,
              sourceKey,
              tags,
              translatedTags,
              DateTime.now(),
              author,
              {},
              subTitle,
              maxPage,
            );
        var imageFavoritesComic = loadComic();
        ImageFavorite imageFavorite = ImageFavorite(
          page,
          imageKey,
          null,
          eid,
          id,
          ep,
          sourceKey,
          epName,
        );
        ImageFavoritesEp? savedEp() =>
            imageFavoritesComic.imageFavoritesEp.firstWhereOrNull(
              (e) => e.ep == ep,
            );
        bool otherVersion(ImageFavoritesEp? e) =>
            e != null && e.eid != eid && e.eid != "";
        var imageFavoritesEp = savedEp();
        if (otherVersion(imageFavoritesEp)) {
          // Chapters inserted or reordered: saved images follow their ids.
          final chapters = context.reader.widget.chapters;
          if (chapters != null &&
              imageFavoritesComic.remapChaptersById(
                chapters.ids.toList(),
                chapters.titles.toList(),
              )) {
            ImageFavoriteManager().addOrUpdateOrDelete(imageFavoritesComic);
            imageFavoritesEp = savedEp();
          }
        }
        if (otherVersion(imageFavoritesEp)) {
          if (!await _clearReplacedChapter(
            imageFavoritesComic,
            imageFavoritesEp!,
          )) {
            return;
          }
          imageFavoritesComic = loadComic();
          imageFavoritesEp = savedEp();
        }
        if (imageFavoritesEp == null) {
          if (page != firstPage &&
              context.reader.effectiveSetting('autoFavoriteCover') == true) {
            var copy = imageFavorite.copyWith(
              page: firstPage,
              isAutoFavorite: true,
              imageKey: coverKey,
            );
            // 不是第一页且开启了自动收藏封面, 自动塞一个封面进去
            imageFavoritesEp = ImageFavoritesEp(
              eid,
              ep,
              [copy, imageFavorite],
              epName,
              maxPage,
            );
          } else {
            imageFavoritesEp = ImageFavoritesEp(
              eid,
              ep,
              [imageFavorite],
              epName,
              maxPage,
            );
          }
          imageFavoritesComic.imageFavoritesEp.add(imageFavoritesEp);
        } else {
          // 空字符串说明是从pica导入的, 那我们就手动刷一遍保证一致
          if (imageFavoritesEp.eid == "") imageFavoritesEp.eid = eid;
          imageFavoritesEp.imageFavorites.add(imageFavorite);
        }

        ImageFavoriteManager().addOrUpdateOrDelete(imageFavoritesComic);
        showToast(
          message: "Successfully collected".tl,
          context: context,
          seconds: 1,
        );
      }
      update();
    } catch (e, stackTrace) {
      Log.error("Image Favorite", e, stackTrace);
      if (mounted) {
        showToast(message: e.toString(), context: context, seconds: 1);
      }
    }
  }

  /// The chapter at this position was replaced by another version, and the
  /// images saved for it are of the old one; a chapter's images all come from
  /// one version. True once they are deleted.
  Future<bool> _clearReplacedChapter(
    ImageFavoritesComic comic,
    ImageFavoritesEp old,
  ) async {
    final delete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => ContentDialog(
        title: "This chapter was replaced".tl,
        compact: true,
        tone: DialogTone.danger,
        content: Text(
          "The @n images collected from this chapter are from an earlier version of it. Delete them to collect images from the current version."
              .tlParams({'n': old.imageFavorites.length}),
        ).paddingHorizontal(16).paddingVertical(8),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text("Cancel".tl),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text("View old images".tl),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text("Delete and collect".tl),
          ),
        ],
      ),
    );
    if (!mounted || delete == null) return false;
    if (!delete) {
      context.to(() => SingleComicImageFavoritesPage(comic: comic, ep: old.ep));
      return false;
    }
    ImageFavoriteManager().deleteImageFavorite(old.imageFavorites.toList());
    return true;
  }

  /// Low-frequency actions, folded into the top bar's menu to keep both bars
  /// short: chapter download, desktop fullscreen and share.
  List<MenuEntry> buildMoreMenuEntries() {
    return [
      if (!context.reader.showOriginalPages && _visiblePageHasTranslation())
        MenuEntry(
          icon: Icons.article_outlined,
          text: 'View page translation'.tl,
          onClick: _viewPageTranslation,
        ),
      if (_currentTranslationTargets() != null)
        MenuEntry(
          icon: Icons.g_translate_rounded,
          text: 'Re-translate this page'.tl,
          onClick: _retranslateSelectedPage,
        ),
      if (canDownloadFromReader())
        MenuEntry(
          icon: Icons.download_outlined,
          text: "Download".tl,
          onClick: downloadFromReader,
        ),
      if (App.isDesktop)
        MenuEntry(
          icon: Icons.fullscreen,
          text: AppShortcuts.hint(
            "Full Screen".tl,
            ShortcutAction.toggleFullscreen,
          ),
          onClick: () => context.reader.fullscreen(),
        ),
      MenuEntry(icon: Icons.share, text: "Share".tl, onClick: share),
    ];
  }

  Widget buildBottom() {
    // Use maxPage for display (excluding chapter comments page)
    final displayPage = context.reader.page.clamp(1, context.reader.maxPage);
    var text = "E${context.reader.chapter} : P$displayPage";
    if (context.reader.widget.chapters == null) {
      text = "P$displayPage";
    }

    final buttons = [
      ReaderNightModeButton(
        tooltip: AppShortcuts.hint(
          "Night mode".tl,
          ShortcutAction.toggleNightMode,
        ),
        onPressed: toggleNightMode,
        onChanged: () {
          context.reader.update();
          update();
        },
      ),
      Tooltip(
        message: AppShortcuts.hint(
          "Collect the image".tl,
          ShortcutAction.collectImage,
        ),
        child: IconButton(
          icon: Icon(isLiked() ? Icons.favorite : Icons.favorite_border),
          onPressed: addImageFavorite,
        ),
      ),
      if (App.isMobile)
        Tooltip(
          message: "${"Reading Orientation".tl}: ${switch (rotation) {
            false => "Portrait".tl,
            true => "Landscape".tl,
            _ => "Auto".tl,
          }}",
          child: IconButton(
            icon: Icon(switch (rotation) {
              false => Icons.screen_lock_portrait,
              true => Icons.screen_lock_landscape,
              _ => Icons.screen_rotation,
            }),
            onPressed: toggleReadingOrientation,
          ),
        ),
      ReaderAutoPageTurningButton(
        tooltip: AppShortcuts.hint(
          "Auto Page Turning".tl,
          ShortcutAction.toggleAutoPageTurning,
        ),
        isSelected: context.reader.autoPageTurning,
        readerMode: context.reader.mode.name,
        comicId: context.reader.cid,
        comicSource: context.reader.type.sourceKey,
        onPressed: toggleAutoPageTurning,
        onChanged: () {
          context.reader._syncAutoTurn(restartCountdown: true);
          context.reader.update();
          update();
        },
      ),
      if (context.reader.mode.isGallery && context.reader.imagesPerPage > 1)
        Tooltip(
          message: context.reader.isPairingShifted
              ? "Undo page shift".tl
              : "Shift pages by one".tl,
          child: IconButton(
            isSelected: context.reader.isPairingShifted,
            icon: const Icon(Icons.auto_stories_outlined),
            selectedIcon: const Icon(Icons.auto_stories),
            onPressed: context.reader.canShiftPairing ? shiftPairing : null,
          ),
        ),
      if (context.reader.widget.chapters != null)
        Tooltip(
          message: "Chapters".tl,
          child: IconButton(
            icon: const Icon(Icons.library_books),
            onPressed: openChapterDrawer,
          ),
        ),
      Tooltip(
        message: "Save Image".tl,
        child: IconButton(
          icon: const Icon(Icons.download),
          onPressed: saveCurrentImage,
        ),
      ),
    ];

    void turnChapter(bool forward) {
      final reader = context.reader;
      final target = reader.visibleChapterFrom(
        reader.chapter,
        forward ? 1 : -1,
      );
      if (target != null) {
        reader.toChapter(target);
      } else {
        reader.toPage(forward ? reader.maxPage : 1);
      }
    }

    final prevChapterButton = IconButton.filledTonal(
      onPressed: () => turnChapter(isReversed),
      icon: const Icon(Icons.first_page),
    );

    final nextChapterButton = IconButton.filledTonal(
      onPressed: () => turnChapter(!isReversed),
      icon: const Icon(Icons.last_page),
    );

    final pageIndicator = GestureDetector(
      onTap: showPageJumpDialog,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.tertiaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Center(
          child: Text(
            text,
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ),
    );

    Widget twoRowLayout() => Column(
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            const SizedBox(width: 8),
            prevChapterButton,
            Expanded(child: buildSlider()),
            pageIndicator,
            nextChapterButton,
            const SizedBox(width: 8),
          ],
        ),
        LayoutBuilder(
          builder: (context, constrains) {
            final small = (constrains.maxWidth - buttons.length * 50) < 120;
            return Row(
              children: [
                const Spacer(),
                for (var button in buttons)
                  if (!small)
                    button.paddingHorizontal(4)
                  else ...[
                    button,
                    const Spacer(),
                  ],
                if (!small) const SizedBox(width: 4),
              ],
            );
          },
        ),
      ],
    );

    // Landscape phones have little height to spare: fold the slider row and the
    // action row into one so the bar stops covering a third of the page. Only
    // when the width actually fits everything plus a usable slider, otherwise
    // the single row overflows and the two-row layout is the lesser evil.
    Widget child = compactBars
        ? LayoutBuilder(
            builder: (context, constrains) {
              const kMinSliderWidth = 120.0;
              final fits =
                  constrains.maxWidth -
                      (buttons.length + 2) * 48 -
                      74 -
                      8 >=
                  kMinSliderWidth;
              return SizedBox(
                height: fits ? bottomBarHeight : kBottomBarHeight,
                child: fits
                    ? Row(
                        children: [
                          const SizedBox(width: 4),
                          prevChapterButton,
                          Expanded(child: buildSlider()),
                          pageIndicator,
                          nextChapterButton,
                          ...buttons,
                          const SizedBox(width: 4),
                        ],
                      )
                    : twoRowLayout(),
              );
            },
          )
        : SizedBox(height: bottomBarHeight, child: twoRowLayout());

    if (context.reader.autoPageTurning) {
      child = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [buildAutoTurnBar(), child],
      );
    }

    return BlurEffect(
      child: Container(
        decoration: BoxDecoration(
          color: context.colorScheme.surface.toOpacity(0.92),
          border: isOpen
              ? Border(
                  top: BorderSide(
                    color: Colors.grey.toOpacity(0.5),
                    width: 0.5,
                  ),
                )
              : null,
        ),
        padding: EdgeInsets.only(bottom: context.padding.bottom),
        child: Padding(
          padding: EdgeInsets.only(
            left: context.padding.left,
            right: context.padding.right,
          ),
          child: child,
        ),
      ),
    );
  }

  void toggleNightMode() {
    // Manual toggle takes over: stop following the system theme so the
    // user's explicit choice isn't immediately overridden.
    if (appdata.settings['readerNightModeFollowSystem'] == true) {
      appdata.settings['readerNightModeFollowSystem'] = false;
    }
    appdata.settings['readerNightMode'] =
        !(appdata.settings['readerNightMode'] == true);
    appdata.saveData();
    context.reader.update();
    update();
  }

  void shiftPairing() {
    final view = context.reader._imageViewController;
    if (view is _GalleryModeState) view.shiftPairing();
  }

  void toggleAutoPageTurning() {
    final reader = context.reader;
    reader.toggleAutoPageTurning();
    // Starting means reading on: close the menu so the countdown or the
    // scrolling begins right away.
    if (reader.autoPageTurning && _isOpen) {
      openOrClose();
    } else {
      update();
    }
  }

  /// Speed (scroll) or interval (page) controls, shown above the bottom bar
  /// while auto turning is on, so it can be tuned without leaving the page.
  Widget buildAutoTurnBar() {
    final reader = context.reader;
    final scrolls = reader._autoTurnScrolls;
    final key = scrolls ? 'autoScrollSpeed' : 'autoPageTurningInterval';
    final value = scrolls
        ? autoScrollSpeedOf(reader.effectiveSetting(key))
        : autoTurnIntervalOf(reader.effectiveSetting(key));
    final min = scrolls ? autoScrollSpeedMin : autoTurnIntervalMin;
    final max = scrolls ? autoScrollSpeedMax : autoTurnIntervalMax;

    void set(int next) {
      appdata.settings.setEffectiveReaderSetting(
        reader.cid,
        reader.type.sourceKey,
        key,
        next,
      );
      appdata.saveData();
      update();
    }

    return SizedBox(
      height: 48,
      child: Row(
        children: [
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              (scrolls ? "Auto scroll speed" : "Auto page turning interval").tl,
              style: ts.s14,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            tooltip: "Decrease".tl,
            icon: const Icon(Icons.remove),
            onPressed: value > min ? () => set(value - 1) : null,
          ),
          SizedBox(
            width: 40,
            child: Text(
              scrolls ? '$value' : '${value}s',
              textAlign: TextAlign.center,
              style: ts.s14,
            ),
          ),
          IconButton(
            tooltip: "Increase".tl,
            icon: const Icon(Icons.add),
            onPressed: value < max ? () => set(value + 1) : null,
          ),
          const SizedBox(width: 4),
          TextButton(
            onPressed: () => reader.stopAutoPageTurning(),
            child: Text("Stop".tl),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  var sliderFocus = FocusNode();

  Widget buildSlider() {
    // Clamp page to maxPage (excluding chapter comments page)
    final displayPage = context.reader.page.clamp(1, context.reader.maxPage);
    return CustomSlider(
      focusNode: sliderFocus,
      value: displayPage.toDouble(),
      min: 1,
      max: context.reader.maxPage.clamp(displayPage, 1 << 16).toDouble(),
      reversed: isReversed,
      divisions: (context.reader.maxPage - 1).clamp(2, 1 << 16),
      onChanged: (i) {
        context.reader.toPage(readerPageFromSliderValue(i));
      },
    );
  }

  Widget buildPageInfoText() {
    var epName =
        context.reader.widget.chapters?.titles.elementAtOrNull(
          context.reader.chapter - 1,
        ) ??
        "E${context.reader.chapter}";
    if (epName.length > 8) {
      epName = "${epName.substring(0, 8)}...";
    }
    var pageText = "${context.reader.page}/${context.reader.maxPage}";
    var text = context.reader.widget.chapters != null
        ? "$epName : $pageText"
        : pageText;

    return Positioned(
      bottom: 13,
      left: 25,
      child: Stack(
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: 14,
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.4
                ..color = context.colorScheme.onInverseSurface,
            ),
          ),
          Text(text),
        ],
      ),
    );
  }

  Widget buildStatusInfo() {
    if (appdata.settings['enableClockAndBatteryInfoInReader']) {
      return Positioned(
        bottom: 13,
        right: 25,
        child: Row(
          children: [
            _ClockWidget(),
            const SizedBox(width: 10),
            _BatteryWidget(),
          ],
        ),
      );
    } else {
      return const SizedBox.shrink();
    }
  }

  void openChapterDrawer() {
    _openSideBar(
      context.reader.widget.chapters!.isGrouped
          ? _GroupedChaptersView(context.reader)
          : _ChaptersView(context.reader),
      width: 400,
    );
  }

  void saveCurrentImage() async {
    var result = await selectImageToData();
    if (result == null) {
      return;
    }
    var (imageIndex, data) = result;
    var fileType = detectFileType(data);
    // Save file name: ComicName_EP{chapter}_P{page}.{ext} to avoid conflict.
    // The chapter index of different group is continuous, so we use chapter number is enough.
    var filename =
        "${context.reader.widget.name}_EP${context.reader.chapter}_P${imageIndex + 1}${fileType.ext}";
    saveFile(data: data, filename: filename);
  }

  void share() async {
    var result = await selectImageToData();
    if (result == null) {
      return;
    }
    var (imageIndex, data) = result;
    var fileType = detectFileType(data);
    var filename =
        "${context.reader.widget.name}_EP${context.reader.chapter}_P${imageIndex + 1}${fileType.ext}";
    Share.shareFile(data: data, filename: filename, mime: fileType.mime);
  }

  void openSetting() {
    _openSideBar(
      ReaderSettingsPanel(
        child: ReaderSettings(
          showSearch: true,
          comicId: context.reader.cid,
          comicSource: context.reader.type.sourceKey,
          currentPageImage: _snapshotCurrentPageImage,
          currentReadingMode: () => context.reader.mode.key,
          onChanged: (key) {
            final scopeChanged = key == 'enabled';
            if (key == "readerMode" ||
                key == 'adaptiveReading' ||
                key == 'adaptivePagedMode' ||
                key == 'enableContinuousChapterReading' ||
                scopeChanged) {
              context.reader._refreshReadingMode();
            }
            if (key == "enableTurnPageByVolumeKey" || scopeChanged) {
              if (appdata.settings.getReaderSetting(
                context.reader.cid,
                context.reader.type.sourceKey,
                'enableTurnPageByVolumeKey',
              )) {
                context.reader.handleVolumeEvent();
              } else {
                context.reader.stopVolumeEvent();
              }
            }
            if (key == "quickCollectImage" || scopeChanged) {
              addDragListener();
            }
            if (key == "readerKeepScreenOn" || scopeChanged) {
              context.reader._syncScreenOn();
            }
            if (key == "showSystemStatusBar" || scopeChanged) {
              final showSystemStatusBar =
                  appdata.settings.getReaderSetting(
                    context.reader.cid,
                    context.reader.type.sourceKey,
                    'showSystemStatusBar',
                  ) ==
                  true;
              applyReaderSystemUiMode(showSystemStatusBar);
            }
            if (key == "showChapterComments" ||
                key == "showChapterCommentsAtEnd" ||
                scopeChanged) {
              update();
            }
            // Changing this comic's language pair or text-removal mode addresses a
            // different translation cache generation, but the image providers are
            // keyed on the page identity alone — without dropping them the reader
            // would keep showing the render made with the previous settings.
            if (key == "imageTranslationSource" ||
                key == "imageTranslationTarget" ||
                key == TranslationConfig.scopeKeyName ||
                key == "imageTranslationInpaintMode" ||
                key == "enableImageTranslation" ||
                scopeChanged) {
              PaintingBinding.instance.imageCache.clear();
              PaintingBinding.instance.imageCache.clearLiveImages();
            }
            if (key == "autoPageTurningInterval" ||
                key == "autoPageTurningMode" ||
                key == "readerMode" ||
                scopeChanged) {
              context.reader._syncAutoTurn(restartCountdown: true);
            }
            context.reader.update();
          },
        ),
      ),
      width: 400,
      addBottomPadding: false,
    );
  }

  /// A caller-owned copy of the decoded page nearest the reader's centre, for
  /// the enhancement preview. Null when no page has been decoded yet.
  ImageInfo? _snapshotCurrentPageImage() {
    if (!mounted) return null;
    final readerBox = context.findRenderObject();
    if (readerBox is! RenderBox || !readerBox.hasSize) return null;
    final center = readerBox.localToGlobal(readerBox.size.center(Offset.zero));
    final Iterable<State<ComicImage>> states =
        switch (context.reader._imageViewController) {
          final _GalleryModeState s => s.imageStates,
          final _ContinuousModeState s => s.imageStates,
          _ => const [],
        };
    ImageInfo? best;
    var bestDistance = double.infinity;
    for (final state in states.whereType<_ComicImageState>()) {
      final info = state._imageInfo;
      if (info == null || !state.mounted) continue;
      final box = state.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      // Kept-alive pages that aren't painted get a zero transform; their rect
      // comes out empty or NaN and must not win.
      final rect = MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      );
      if (!rect.isFinite || rect.isEmpty) continue;
      final distance = rect.contains(center)
          ? 0.0
          : (rect.center - center).distance;
      if (distance < bestDistance) {
        bestDistance = distance;
        best = info;
      }
    }
    return best?.clone();
  }

  void _openSideBar(
    Widget widget, {
    double width = 400,
    bool addBottomPadding = true,
  }) {
    _gestureDetectorState?.ignoreNextTap();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showSideBar(
        context,
        widget,
        width: width,
        addBottomPadding: addBottomPadding,
        dismissible: true,
      ).whenComplete(() {
        _gestureDetectorState?.clearIgnoreNextTap();
      });
    });
  }

  bool shouldShowChapterComments() {
    // Check if chapters exist
    if (context.reader.widget.chapters == null) return false;

    // Check if setting is enabled
    var showChapterComments = appdata.settings.getReaderSetting(
      context.reader.cid,
      context.reader.type.sourceKey,
      'showChapterComments',
    );
    if (showChapterComments != true) return false;

    // Check if comic source supports chapter comments
    var source = ComicSource.find(context.reader.type.sourceKey);
    if (source == null || source.chapterCommentsLoader == null) return false;

    return true;
  }

  void openChapterComments() {
    var source = ComicSource.find(context.reader.type.sourceKey);
    if (source == null) return;

    var chapters = context.reader.widget.chapters;
    if (chapters == null) return;

    var chapterIndex = context.reader.chapter - 1;
    var epId = chapters.ids.elementAt(chapterIndex);
    var chapterTitle = chapters.titles.elementAt(chapterIndex);

    showSideBar(
      context,
      ChapterCommentsPage(
        comicId: context.reader.cid,
        epId: epId,
        source: source,
        comicTitle: context.reader.widget.name,
        chapterTitle: chapterTitle,
      ),
    );
  }

  void showPageJumpDialog() {
    final maxPage = context.reader.maxPage;
    final controller = TextEditingController(
      text: context.reader.page.toString(),
    );
    showDialog(
      context: context,
      builder: (context) {
        return ContentDialog(
          title: "Jump to page".tl,
          compact: true,
          tone: DialogTone.confirm,
          icon: Icons.find_in_page_outlined,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "${"Total pages".tl}: $maxPage",
                style: TextStyle(
                  fontSize: 14,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: "Page number".tl,
                  hintText: "1-$maxPage",
                ),
                onSubmitted: (value) {
                  var page = int.tryParse(value);
                  if (page != null) {
                    page = page.clamp(1, maxPage);
                    this.context.reader.toPage(page);
                    Navigator.of(context).pop();
                  }
                },
              ),
            ],
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text("Cancel".tl),
            ),
            FilledButton(
              onPressed: () {
                var page = int.tryParse(controller.text);
                if (page != null) {
                  page = page.clamp(1, maxPage);
                  this.context.reader.toPage(page);
                  Navigator.of(context).pop();
                } else {
                  showToast(
                    message: "Invalid page number".tl,
                    context: this.context,
                  );
                }
              },
              child: Text("Jump".tl),
            ),
          ],
        );
      },
    );
  }

  Widget buildEpChangeButton() {
    final extraWidth = context.padding.left + context.padding.right;
    if (context.reader.widget.chapters == null) return const SizedBox();
    switch (showFloatingButtonValue) {
      case 0:
        return Container(
          width: 58 + extraWidth,
          height: 58,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(
            lastValue == 1
                ? Icons.arrow_forward_ios
                : Icons.arrow_back_ios_outlined,
            size: 24,
            color: Theme.of(context).colorScheme.onPrimaryContainer,
          ),
        );
      case -1:
      case 1:
        return SizedBox(
          width: 58 + extraWidth,
          height: 58,
          child: Material(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
            elevation: 2,
            child: InkWell(
              onTap: () {
                if (showFloatingButtonValue == 1) {
                  context.reader.toNextChapter();
                } else if (showFloatingButtonValue == -1) {
                  context.reader.toPrevChapter();
                }
                setFloatingButton(0);
              },
              borderRadius: BorderRadius.circular(16),
              child: Center(
                child: Icon(
                  _getArrowIcon(isReversed, showFloatingButtonValue),
                  size: 24,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ),
        );
    }
    return const SizedBox();
  }

  IconData _getArrowIcon(bool reversed, int value) {
    if (reversed) {
      return value == 1
          ? Icons.arrow_back_ios_outlined
          : Icons.arrow_forward_ios;
    } else {
      return value == 1
          ? Icons.arrow_forward_ios
          : Icons.arrow_back_ios_outlined;
    }
  }

  /// If there is only one image on screen, return it.
  ///
  /// If there are multiple images on screen,
  /// show an overlay to let the user select an image.
  ///
  /// The return value is the index of the selected image.
  Future<int?> selectImage() async {
    var reader = context.reader;
    var imageViewController = context.reader._imageViewController;

    bool needsSelection = false;
    int? singleImageIndex;

    if (imageViewController is _GalleryModeState) {
      var range = imageViewController.getCurrentPageImageRange();
      if (range != null) {
        var (startIndex, endIndex) = range;
        int actualImageCount = endIndex - startIndex;
        if (actualImageCount == 1) {
          needsSelection = false;
          singleImageIndex = startIndex;
        } else {
          needsSelection = true;
        }
      }
    } else if (imageViewController is _ContinuousModeState) {
      needsSelection = false;
      singleImageIndex = reader.page - 1;
    }

    if (!needsSelection && singleImageIndex != null) {
      return singleImageIndex;
    } else {
      var location = await _showSelectImageOverlay();
      if (location == null) {
        return null;
      }
      final target = imageViewController!.getImageTargetByOffset(location);
      if (target == null || target.provider.eid != reader.eid) {
        return null;
      }
      return target.provider.page - 1;
    }
  }

  /// Same as [selectImage], but return the image data with its index.
  /// Returns (imageIndex, imageData) or null if cancelled.
  Future<(int, Uint8List)?> selectImageToData() async {
    var i = await selectImage();
    if (i == null) {
      return null;
    }
    var imageKey = context.reader.images![i];
    Uint8List data;
    if (imageKey.startsWith("file://")) {
      data = await File(imageKey.substring(7)).readAsBytes();
    } else {
      final cache = await CacheManager().findCache(
        "$imageKey@${context.reader.type.sourceKey}@${context.reader.cid}@${context.reader.eid}",
      );
      if (cache == null) {
        return null;
      }
      data = await cache.readAsBytes();
    }
    return (i, data);
  }

  Future<Offset?> _showSelectImageOverlay() {
    final reader = context.reader;
    // Closing the menu would resume auto turning under the picker.
    reader._autoTurnHeld = true;
    if (_isOpen) {
      openOrClose();
    }

    var completer = Completer<Offset?>();
    completer.future.whenComplete(() => reader._autoTurnHeld = false);

    var overlay = Overlay.of(context);
    OverlayEntry? entry;
    entry = OverlayEntry(
      builder: (context) {
        return Positioned.fill(
          child: _SelectImageOverlayContent(
            onTap: (offset) {
              completer.complete(offset);
              entry!.remove();
            },
            onDispose: () {
              if (!completer.isCompleted) {
                completer.complete(null);
              }
            },
          ),
        );
      },
    );
    overlay.insert(entry);

    return completer.future;
  }
}

class _BatteryWidget extends StatefulWidget {
  @override
  _BatteryWidgetState createState() => _BatteryWidgetState();
}

class _BatteryWidgetState extends State<_BatteryWidget> {
  late Battery _battery;
  late int _batteryLevel = 100;
  Timer? _timer;
  bool _hasBattery = false;
  BatteryState state = BatteryState.unknown;

  @override
  void initState() {
    super.initState();
    _battery = Battery();
    _checkBatteryAvailability();
  }

  void _checkBatteryAvailability() async {
    try {
      _batteryLevel = await _battery.batteryLevel;
      if (!mounted) return;
      state = await _battery.batteryState;
      if (!mounted) return;
      if (_batteryLevel > 0 && state != BatteryState.unknown) {
        setState(() {
          _hasBattery = true;
        });
        _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
          _battery.batteryLevel.then((level) {
            if (!mounted) return;
            if (_batteryLevel != level) {
              setState(() {
                _batteryLevel = level;
              });
            }
          });
        });
      }
    } catch (_) {
      // ignore
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasBattery) {
      return const SizedBox.shrink(); //Empty Widget
    }
    return _batteryInfo(_batteryLevel);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _batteryInfo(int batteryLevel) {
    IconData batteryIcon;
    Color batteryColor = context.colorScheme.onSurface;

    if (state == BatteryState.charging) {
      batteryIcon = Icons.battery_charging_full;
    } else if (batteryLevel >= 96) {
      batteryIcon = Icons.battery_full_sharp;
    } else if (batteryLevel >= 84) {
      batteryIcon = Icons.battery_6_bar_sharp;
    } else if (batteryLevel >= 72) {
      batteryIcon = Icons.battery_5_bar_sharp;
    } else if (batteryLevel >= 60) {
      batteryIcon = Icons.battery_4_bar_sharp;
    } else if (batteryLevel >= 48) {
      batteryIcon = Icons.battery_3_bar_sharp;
    } else if (batteryLevel >= 36) {
      batteryIcon = Icons.battery_2_bar_sharp;
    } else if (batteryLevel >= 24) {
      batteryIcon = Icons.battery_1_bar_sharp;
    } else if (batteryLevel >= 12) {
      batteryIcon = Icons.battery_0_bar_sharp;
    } else {
      batteryIcon = Icons.battery_alert_sharp;
      batteryColor = Colors.red;
    }

    return Row(
      children: [
        Icon(
          batteryIcon,
          size: 16,
          color: batteryColor,
          // Stroke
          shadows: List.generate(9, (index) {
            if (index == 4) {
              return null;
            }
            double offsetX = (index % 3 - 1) * 0.8;
            double offsetY = ((index / 3).floor() - 1) * 0.8;
            return Shadow(
              color: context.colorScheme.onInverseSurface,
              offset: Offset(offsetX, offsetY),
            );
          }).whereType<Shadow>().toList(),
        ),
        Stack(
          children: [
            Text(
              '$batteryLevel%',
              style: TextStyle(
                fontSize: 14,
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 1.4
                  ..color = context.colorScheme.onInverseSurface,
              ),
            ),
            Text('$batteryLevel%'),
          ],
        ),
      ],
    );
  }
}

class _ClockWidget extends StatefulWidget {
  @override
  _ClockWidgetState createState() => _ClockWidgetState();
}

class _ClockWidgetState extends State<_ClockWidget> {
  late String _currentTime;
  late Timer _timer;

  @override
  void initState() {
    super.initState();
    _currentTime = _getCurrentTime();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final time = _getCurrentTime();
      if (!mounted) return;
      if (_currentTime != time) {
        setState(() {
          _currentTime = time;
        });
      }
    });
  }

  String _getCurrentTime() {
    final now = DateTime.now();
    return "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Text(
          _currentTime,
          style: TextStyle(
            fontSize: 14,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..color = context.colorScheme.onInverseSurface,
          ),
        ),
        Text(_currentTime),
      ],
    );
  }
}

class _SelectImageOverlayContent extends StatefulWidget {
  const _SelectImageOverlayContent({
    required this.onTap,
    required this.onDispose,
  });

  final void Function(Offset) onTap;

  final void Function() onDispose;

  @override
  State<_SelectImageOverlayContent> createState() =>
      _SelectImageOverlayContentState();
}

class _SelectImageOverlayContentState
    extends State<_SelectImageOverlayContent> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (details) {
        widget.onTap(details.globalPosition);
      },
      child: Container(
        color: Colors.black.withAlpha(50),
        child: Align(
          alignment: Alignment(0, -0.8),
          child: Container(
            constraints: BoxConstraints(
              maxWidth: math.min(480, context.width - 32),
            ),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.colorScheme.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: context.colorScheme.outlineVariant),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.info_outline),
                const SizedBox(width: 16),
                Flexible(
                  child: Text(
                    "Click to select an image".tl,
                    style: TextStyle(
                      fontSize: 16,
                      color: context.colorScheme.onSurface,
                    ),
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
