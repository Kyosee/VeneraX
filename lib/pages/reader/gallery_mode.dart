part of 'reader.dart';

class _GalleryMode extends StatefulWidget {
  const _GalleryMode({super.key});

  @override
  State<_GalleryMode> createState() => _GalleryModeState();
}

class _GalleryModeState extends State<_GalleryMode>
    implements _ImageViewController {
  late PageController controller;

  int get preCacheCount =>
      isTvApp ? reader.tvPreloadCount : appdata.settings["preloadImageCount"];

  var photoViewControllers = <int, PhotoViewController>{};

  late _ReaderState reader;

  bool get showChapterCommentsAtEnd => reader._shouldShowChapterCommentsAtEnd;

  int get totalImagePages => reader.maxPage;

  int get totalPages => reader.totalPages;

  bool isChapterCommentsPage(int pageIndex) {
    return showChapterCommentsAtEnd && pageIndex == totalImagePages + 1;
  }

  var imageStates = <State<ComicImage>>{};

  bool isLongPressing = false;

  int fingers = 0;

  @override
  void initState() {
    reader = context.reader;
    controller = PageController(initialPage: reader.page);
    reader._imageViewController = this;
    Future.microtask(() {
      if (!mounted) {
        return;
      }
      context.readerScaffold.setFloatingButton(0);
    });
    // A chapter entered by turning past the edge opens here, not through a
    // pager settle, and still counts as a turn for the e-ink refresh.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) reader._onGallerySettled(reader.page);
    });
    _schedulePrecache(reader.page);
    super.initState();
  }

  @override
  void dispose() {
    if (identical(reader._imageViewController, this)) {
      reader._imageViewController = null;
    }
    keyRepeatTimer?.cancel();
    _precacheTimer?.cancel();
    for (final watch in _watching.values.toList()) {
      watch.cancel();
    }
    controller.dispose();
    for (final controller in photoViewControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Timer? _precacheTimer;

  /// Defers neighbor precaching until the page has settled. [cache] used to be
  /// invoked from the page builder — i.e. exactly while the page-turn
  /// animation was running — so full-resolution decodes and texture uploads
  /// competed with the animation frames and read as dropped frames (#107).
  /// The delay also coalesces rapid flips into a single cache pass.
  void _schedulePrecache(int page) {
    _precacheTimer?.cancel();
    final chapter = reader.chapter;
    _precacheTimer = Timer(const Duration(milliseconds: 200), () {
      // A chapter switch keeps this view until the next frame, with the old
      // images but the new chapter's id.
      if (!mounted || reader.page != page || reader.chapter != chapter) return;
      // On the comments page this warms up the last image, the page a turn
      // back from there shows.
      cache(page);
    });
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
    if (fingers == 0) _scheduleRegroup();
  }

  /// Get the range of images for the given page. [page] is 1-based.
  (int start, int end) getPageImagesRange(int page) =>
      reader.galleryLayout.imagesOf(page);

  /// Get the image indices for current page. Returns null if no images.
  /// Returns a single index if only one image, or a range if multiple images.
  (int, int)? getCurrentPageImageRange() {
    if (reader.images == null || reader.images!.isEmpty) {
      return null;
    }
    // 评论页没有图片，按页码算出的起始索引会越过图片列表，提前排除以免越界
    if (reader.isOnChapterCommentsPage) {
      return null;
    }
    var (startIndex, endIndex) = getPageImagesRange(reader.page);
    if (startIndex >= reader.images!.length) {
      return null;
    }
    return (startIndex, endIndex);
  }

  void cache(int startPage) {
    // 向前"解码"预取的页数（不含仅下载）。只有解码进内存的页在滑入视口时
    // 才是现成纹理、不会临场解码掉帧；但 gallery 图为支持 pinch-zoom 保留全
    // 分辨率，解码占内存较大，故解码窗口远小于下载窗口 [preCacheCount] 并封顶
    // 到 2。向后保留 1 页（返回上一页时同样流畅）。超出解码窗口的页仍只下载，
    // 由 [_cachePage] 走 _preDownloadImage。
    if (isTvApp) {
      if (preCacheCount > 0) {
        final maxPre = math.min(totalPages, startPage + preCacheCount);
        for (var p = startPage + 1; p <= maxPre; p++) {
          if (isChapterCommentsPage(p)) continue;
          final (s, e) = getPageImagesRange(p);
          for (var img = s; img < e; img++) {
            _precacheImage(img + 1, context);
          }
        }
      }
      return;
    }
    final decodeAhead = preCacheCount.clamp(1, 2);
    final (shownStart, shownEnd) = getPageImagesRange(startPage);
    for (var i = shownStart; i < shownEnd; i++) {
      _probeImageSize(i);
      _measureImage(i);
    }
    for (int i = startPage - 1; i <= startPage + preCacheCount; i++) {
      if (i == startPage ||
          i <= 0 ||
          i > totalPages ||
          isChapterCommentsPage(i)) {
        continue;
      }
      final shouldPreCache =
          i == startPage - 1 || (i > startPage && i <= startPage + decodeAhead);
      _cachePage(i, shouldPreCache);
    }
  }

  void _cachePage(int page, bool shouldPreCache) {
    if (isChapterCommentsPage(page)) return;
    var (startIndex, endIndex) = getPageImagesRange(page);
    for (int i = startIndex; i < endIndex; i++) {
      _probeImageSize(i);
      if (shouldPreCache) {
        _precacheImage(i + 1, context);
        _measureImage(i);
      } else {
        _preDownloadImage(i + 1, context);
      }
    }
  }

  // ----- Decoded images -----
  // An image's size is only known once it has decoded: whether it is
  // landscape (a page to itself on multi-image pages, or cut in two when wide
  // pages are split), and the size a single image is drawn at. Images are
  // measured off the decodes the reader does anyway (the page on screen and
  // the precache window), and the pages regroup once the pager is at rest.

  /// Providers with a decoded frame from their latest load.
  final _decoded = <ImageProvider, Size>{};

  /// Size listeners retained until visible image widgets take over.
  final _watching = <ImageProvider, ({Set<int> indices, VoidCallback cancel})>{};

  /// Images whose loading placeholders need rebuilding after decode.
  final _awaitingDecode = <int>{};

  final _decodeErrors = <ImageProvider, Object>{};

  bool _regroupPending = false;

  bool _regroupScheduled = false;

  /// Swaps in a fresh pager on the next build, at the page being read.
  bool _remountPager = false;

  int _pagerGeneration = 0;

  void _measureImage(int index) {
    final images = reader.images;
    if (images == null || index < 0 || index >= images.length) return;
    _watchImage(_createImageProvider(index + 1, context), index);
  }

  /// Local pages whose file headers are being read.
  final _probing = <String>{};

  /// A local page's size from its file header, ahead of any decode, so the
  /// pages it lands on are grouped before the reader turns to them. A turn
  /// onto a still provisional page waited for its decode and a regroup that
  /// rebuilt the pager (#352).
  void _probeImageSize(int index) {
    final images = reader.images;
    if (!reader._layoutUsesWideImages ||
        images == null ||
        index < 0 ||
        index >= images.length) {
      return;
    }
    final imageKey = images[index];
    // A processing script may change the size; decodes measure those.
    if (!imageKey.startsWith('file://') ||
        appdata.settings['enableCustomImageProcessing'] == true ||
        reader.imageSizeOf(index) != null ||
        !_probing.add(imageKey)) {
      return;
    }
    readLocalImageSize(imageKey).then((size) {
      _probing.remove(imageKey);
      if (size == null || !mounted || !identical(reader.images, images)) return;
      if (reader.imageSizeOf(index) != null) return;
      if (reader.noteImageSize(index, size)) {
        _regroupPending = true;
        _scheduleRegroup();
      }
    });
  }

  /// Resolve the visible grouping before drawing images into provisional slots.
  bool _preparePageLayout(int page) {
    if (!reader._layoutUsesWideImages) return true;
    final (start, end) = getPageImagesRange(page);
    var ready = true;
    for (var index = start; index < end; index++) {
      final provider = _createImageProvider(index + 1, context);
      if (!_isDecoded(provider)) _awaitingDecode.add(index);
      final cached = PaintingBinding.instance.imageCache.statusForKey(provider);
      // A neighbor is built once a turn starts showing it; start its decode
      // then rather than once the turn passes halfway.
      if ((page - reader.page).abs() <= 1 ||
          cached.keepAlive ||
          (cached.live && !cached.pending)) {
        _watchImage(provider, index);
      }
      final size = reader.imageSizeOf(index);
      if (size == null || !_isDecoded(provider)) {
        ready = false;
      } else if (size.width > size.height &&
          (end - start > 1 ||
              (reader.galleryLayout.splitWide &&
                  reader.galleryLayout.halfOf(page) == null))) {
        ready = false;
      }
    }
    return ready;
  }

  PhotoViewGalleryPageOptions _buildPendingLayout(int page) {
    final (start, end) = getPageImagesRange(page);
    final error = [
      for (var index = start; index < end; index++)
        _decodeErrors[_createImageProvider(index + 1, context)],
    ].whereType<Object>().firstOrNull;
    return PhotoViewGalleryPageOptions.customChild(
      childSize: MediaQuery.sizeOf(context),
      disableGestures: true,
      child: error == null
          ? const Center(child: CircularProgressIndicator())
          : NetworkError(
              message: error.toString(),
              withAppbar: false,
              retry: () {
                setState(() {
                  for (var index = start; index < end; index++) {
                    _decodeErrors.remove(
                      _createImageProvider(index + 1, context),
                    );
                  }
                });
              },
            ),
    );
  }

  bool _isCurrentImage(ImageProvider provider, int index) =>
      index >= 0 &&
      index < (reader.images?.length ?? 0) &&
      _createImageProvider(index + 1, context) == provider;

  void _noteImageSizes(Iterable<int> indices, Size size) {
    var needsBuild = false;
    for (final index in indices) {
      if (reader.noteImageSize(index, size)) _regroupPending = true;
      if (_awaitingDecode.remove(index)) needsBuild = true;
    }
    _scheduleRegroup();
    if (needsBuild) {
      scheduleMicrotask(() {
        if (mounted) setState(() {});
      });
    }
  }

  void _releaseAfterBuild(ImageProvider provider) {
    final cancel = _watching[provider]?.cancel;
    if (cancel == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_watching[provider]?.cancel == cancel) cancel();
    });
  }

  void _releaseUnusedWatches() {
    final (start, end) = getPageImagesRange(reader.page);
    for (final entry in _watching.entries.toList()) {
      entry.value.indices.removeWhere(
        (index) => !_isCurrentImage(entry.key, index),
      );
      if (entry.value.indices.isEmpty ||
          (_decoded.containsKey(entry.key) &&
              !entry.value.indices.any(
                (index) => index >= start && index < end,
              ))) {
        entry.value.cancel();
      }
    }
  }

  /// Whether [provider]'s image has decoded and is still in memory, so a
  /// [ComicImage] shows it at once. Reader providers are their own cache key.
  bool _isDecoded(ImageProvider provider) {
    if (!_decoded.containsKey(provider)) return false;
    final status = PaintingBinding.instance.imageCache.statusForKey(provider);
    return !status.pending && (status.keepAlive || status.live);
  }

  /// Records image [index]'s size once [provider] has decoded, and rebuilds
  /// its page if that was built before.
  void _watchImage(ImageProvider provider, int index) {
    if (!_isCurrentImage(provider, index) ||
        _decodeErrors.containsKey(provider)) {
      return;
    }
    final watching = _watching[provider];
    if (watching != null) {
      final size = _decoded[provider];
      if (size != null && !_isDecoded(provider)) {
        watching.cancel();
      } else {
        watching.indices.add(index);
        if (size != null) _noteImageSizes([index], size);
        return;
      }
    }
    final size = _decoded[provider];
    if (size != null && _isDecoded(provider)) {
      _noteImageSizes([index], size);
      return;
    }
    _decoded.remove(provider);
    final indices = <int>{index};
    final stream = provider.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    late final VoidCallback cancel;
    cancel = () {
      stream.removeListener(listener);
      if (_watching[provider]?.cancel == cancel) _watching.remove(provider);
    };
    listener = ImageStreamListener(
      (info, _) {
        final size = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        info.dispose();
        if (!mounted || _watching[provider]?.cancel != cancel) {
          cancel();
          return;
        }
        indices.removeWhere((index) => !_isCurrentImage(provider, index));
        if (indices.isEmpty) {
          cancel();
          return;
        }
        _decoded[provider] = size;
        _decodeErrors.remove(provider);
        _noteImageSizes(indices, size);
        // Keep visible frames alive until image widgets subscribe.
        final (start, end) = getPageImagesRange(reader.page);
        if (!indices.any((index) => index >= start && index < end)) {
          cancel();
        }
      },
      onError: (error, _) {
        if (!mounted || _watching[provider]?.cancel != cancel) {
          cancel();
          return;
        }
        indices.removeWhere((index) => !_isCurrentImage(provider, index));
        cancel();
        _decoded.remove(provider);
        if (indices.isEmpty) return;
        _decodeErrors[provider] = error;
        var needsBuild = false;
        for (final index in indices) {
          if (_awaitingDecode.remove(index)) needsBuild = true;
        }
        if (needsBuild) {
          scheduleMicrotask(() {
            if (mounted) setState(() {});
          });
        }
      },
    );
    _watching[provider] = (indices: indices, cancel: cancel);
    stream.addListener(listener);
  }

  void _scheduleRegroup({bool wakeFrame = true}) {
    if (!_regroupPending || _regroupScheduled) return;
    _regroupScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _regroupScheduled = false;
      _regroup();
    });
    if (wakeFrame) WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Applies a pending regroup unless something is moving or the page is
  /// zoomed; the pager settling, fingers lifting and later builds retry.
  void _regroup() {
    if (!mounted || !_regroupPending) return;
    if (fingers > 0 ||
        reader.isPageAnimating ||
        reader._rippleTurnPending ||
        !controller.hasClients ||
        controller.position.isScrollingNotifier.value ||
        isImageZoomed ||
        reader.isOnChapterCommentsPage) {
      return;
    }
    _regroupPending = false;
    final oldPage = reader.page;
    final oldImages = getPageImagesRange(oldPage);
    final oldHalf = reader.galleryLayout.halfOf(oldPage);
    final newPage = reader.regroupGallery(backward: reader._turnedBack);
    if (newPage == null) return;
    // The page can keep its number with fewer images on it, or with half of
    // its image; the pager is rebuilt whenever the page being read changed
    // in any way.
    final remount =
        newPage != oldPage ||
        getPageImagesRange(newPage) != oldImages ||
        reader.galleryLayout.halfOf(newPage) != oldHalf;
    if (newPage != oldPage) {
      // Same images under a new number: not a turn for the e-ink refresh.
      if (reader._settledPosition == (reader.chapter, oldPage)) {
        reader._settledPosition = (reader.chapter, newPage);
      }
      reader.page = newPage;
    }
    setState(() {
      if (remount) {
        _remountPager = true;
      } else {
        photoViewControllers.removeWhere((key, _) => key != newPage);
      }
    });
    _releaseUnusedWatches();
    context.readerScaffold.update();
    _schedulePrecache(newPage);
  }

  /// Moves the pairing on by one image at the page being read, or undoes the
  /// shift there, and shows the page the pairing now starts on.
  void shiftPairing() {
    if (!mounted ||
        !reader.canShiftPairing ||
        reader.isPageAnimating ||
        reader._rippleTurnPending ||
        (controller.hasClients &&
            controller.position.isScrollingNotifier.value)) {
      return;
    }
    final oldPage = reader.page;
    final newPage = reader.shiftGalleryPairing();
    if (newPage == null) return;
    if (reader._settledPosition == (reader.chapter, oldPage)) {
      reader._settledPosition = (reader.chapter, newPage);
    }
    if (newPage != oldPage) reader.page = newPage;
    setState(() => _remountPager = true);
    _releaseUnusedWatches();
    context.readerScaffold.update();
    _schedulePrecache(newPage);
  }

  Widget _buildChapterCommentsPage() {
    var source = ComicSource.find(reader.type.sourceKey);
    var chapters = reader.widget.chapters;
    if (source == null || chapters == null) return const SizedBox();
    var chapterIndex = reader.chapter - 1;
    final gestures = context.readerScaffold._gestureDetectorState;
    final comments = EmbeddedChapterCommentsPage(
      comicId: reader.cid,
      epId: chapters.ids.elementAt(chapterIndex),
      source: source,
      comicTitle: reader.widget.name,
      chapterTitle: chapters.titles.elementAt(chapterIndex),
      onPageTap: gestures?.onChapterCommentsTap,
    );
    return gestures?.wrapChapterComments(comments) ?? comments;
  }

  /// Fires once the pager stops moving, whether it got there by swipe, jump or
  /// animated turn — the point where the page on screen is final.
  bool _onPagerSettled(ScrollEndNotification notification) {
    // Scrollables inside a page (the comments list) bubble up here too.
    if (notification.depth != 0 || !controller.hasClients) return false;
    _scheduleRegroup();
    final position = controller.page;
    if (position == null) return false;
    final settled = position.round();
    // Caught mid-flight by a new drag; the real settle follows.
    if ((position - settled).abs() > 0.01) return false;
    // Placeholder pages before the first and after the last page.
    if (settled < 1 || settled > totalPages) return false;
    // The neighbour hop that precedes a long animated jump.
    final pending = reader._pendingPage;
    if (pending != null && pending != settled) return false;
    reader._onGallerySettled(settled);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    _releaseUnusedWatches();
    if (_remountPager) {
      _remountPager = false;
      // The page being read changed number or images: a fresh pager there,
      // with fresh zoom controllers, instead of reusing the old index's.
      final old = controller;
      controller = PageController(initialPage: reader.page);
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      photoViewControllers.clear();
      _pagerGeneration++;
    }
    // A regroup held back by an animation or a zoom tries again after this
    // frame; whatever cleared it is what caused the rebuild.
    _scheduleRegroup(wakeFrame: false);
    final gallery = Listener(
      onPointerDown: (event) {
        _increaseFingers();
      },
      onPointerUp: (event) {
        _decreaseFingers();
      },
      onPointerCancel: (event) {
        _decreaseFingers();
      },
      onPointerMove: (event) {
        if (isLongPressing) {
          // No controller on the comments page; guard against a null deref.
          var controller = photoViewControllers[reader.page];
          if (controller != null) {
            controller.updateMultiple(
              position: controller.position + event.delta,
            );
          }
        }
      },
      child: PhotoViewGallery.builder(
        key: ValueKey(_pagerGeneration),
        backgroundDecoration: BoxDecoration(
          color: reader.readerBackgroundColor,
        ),
        reverse: reader.mode == ReaderMode.galleryRightToLeft,
        scrollDirection: reader.mode == ReaderMode.galleryTopToBottom
            ? Axis.vertical
            : Axis.horizontal,
        itemCount: totalPages + 2,
        builder: (BuildContext context, int index) {
          if (index == 0 || index == totalPages + 1) {
            return PhotoViewGalleryPageOptions.customChild(
              child: const SizedBox(),
            );
          } else if (isChapterCommentsPage(index)) {
            return PhotoViewGalleryPageOptions.customChild(
              child: _buildChapterCommentsPage(),
              // 评论页是普通可滚动列表，关闭 PhotoView 手势，避免被双指缩放整页放大
              disableGestures: true,
            );
          } else {
            if (!_preparePageLayout(index)) {
              return _buildPendingLayout(index);
            }
            var (startIndex, endIndex) = getPageImagesRange(index);
            List<String> pageImages = reader.images!.sublist(
              startIndex,
              endIndex,
            );

            photoViewControllers[index] ??= PhotoViewController();

            if (reader.imagesPerPage == 1 || pageImages.length == 1) {
              return _buildSingleImagePage(
                index,
                pageImages[0],
                startIndex,
                photoViewControllers[index],
              );
            }

            // Size-only dependency: MediaQuery.of would also subscribe to
            // viewInsets, rebuilding every live gallery page on each frame of
            // the IME animation while typing in the embedded comments (#107).
            final viewportSize = MediaQuery.sizeOf(context);
            for (var image = startIndex; image < endIndex; image++) {
              _releaseAfterBuild(_createImageProvider(image + 1, context));
            }
            return PhotoViewGalleryPageOptions.customChild(
              childSize: viewportSize,
              disableGestures: isTvApp,
              controller: isTvApp ? null : photoViewControllers[index],
              minScale: PhotoViewComputedScale.contained * 1.0,
              maxScale: PhotoViewComputedScale.covered * 10.0,
              child: buildPageImages(pageImages, startIndex),
            );
          }
        },
        pageController: controller,
        loadingBuilder: (context, event) {
          return PhotoView.customChild(
            childSize: MediaQuery.sizeOf(context),
            initialScale: PhotoViewComputedScale.contained,
            minScale: PhotoViewComputedScale.contained * 1.0,
            maxScale: PhotoViewComputedScale.covered * 10.0,
            backgroundDecoration: BoxDecoration(
              color: reader.readerBackgroundColor,
            ),
            child: Center(
              child: SizedBox(
                width: 20.0,
                height: 20.0,
                child: CircularProgressIndicator(
                  backgroundColor: context.colorScheme.surfaceContainerHigh,
                  value: event == null || event.expectedTotalBytes == null
                      ? null
                      : event.cumulativeBytesLoaded / event.expectedTotalBytes!,
                ),
              ),
            ),
          );
        },
        onPageChanged: (i) {
          if (i == 0) {
            if (reader.isFirstChapterOfGroup ||
                !reader.toPrevChapter(toLastPage: true)) {
              controller.jumpToPage(1);
            }
          } else if (i == totalPages + 1) {
            if (isTvApp) {
              controller.jumpToPage(totalPages);
              reader.toNextChapter();
            } else if (reader.isLastChapterOfGroup || !reader.toNextChapter()) {
              controller.jumpToPage(totalPages);
            }
          } else {
            reader.setPage(i);
            _preparePageLayout(i);
            _releaseUnusedWatches();
            _schedulePrecache(i);
            context.readerScaffold.update();
            // Auto close toolbar when entering chapter comments page
            if (isChapterCommentsPage(i) && context.readerScaffold.isOpen) {
              context.readerScaffold.openOrClose();
            }
          }
          // Remove other pages' controllers to reset their state.
          var keys = photoViewControllers.keys.toList();
          for (var key in keys) {
            if (key != i) {
              photoViewControllers.remove(key);
            }
          }
        },
      ),
    );
    return NotificationListener<ScrollEndNotification>(
      onNotification: _onPagerSettled,
      child: gallery,
    );
  }

  /// A page with one image, or one half of a cut landscape image. Once
  /// decoded, a [ComicImage] draws it, so the enhancement applies and copying,
  /// saving and the enhancement preview find it. Until then PhotoView loads
  /// it, since a custom child is scaled with the page and would shrink the
  /// loading and error views. The child keeps the image's pixel size, so the
  /// zoom steps (fit, fill, one image pixel per pixel) are unchanged.
  PhotoViewGalleryPageOptions _buildSingleImagePage(
    int page,
    String imageKey,
    int imageIndex,
    PhotoViewController? controller,
  ) {
    final provider = _createImageProviderFromKey(
      imageKey,
      context,
      imageIndex + 1,
    );
    if (isTvApp) {
      final size = reader.size;
      return PhotoViewGalleryPageOptions.customChild(
        childSize: size,
        disableGestures: true,
        child: _tvPageImage(provider, size, reader.tvFitWidth, imageStates),
      );
    }
    final fillScreen = reader.effectiveSetting('galleryFillScreen') == true;
    final initialScale = fillScreen
        ? PhotoViewComputedScale.covered
        : PhotoViewComputedScale.contained;
    final minScale = fillScreen ? PhotoViewComputedScale.contained * 1.0 : null;
    final maxScale = PhotoViewComputedScale.covered * 10.0;
    // Watched first: a cached image reports its size right away.
    _watchImage(provider, imageIndex);
    final size = reader.imageSizeOf(imageIndex);
    if (size == null || !_isDecoded(provider)) {
      _awaitingDecode.add(imageIndex);
      return PhotoViewGalleryPageOptions(
        filterQuality: FilterQuality.medium,
        controller: controller,
        imageProvider: provider,
        initialScale: initialScale,
        minScale: minScale,
        maxScale: maxScale,
        errorBuilder: (_, error, s, retry) {
          return NetworkError(
            message: error.toString(),
            retry: () {
              _decodeErrors.remove(provider);
              retry();
              _watchImage(provider, imageIndex);
            },
          );
        },
      );
    }
    final half = reader.galleryLayout.halfOf(page);
    final childSize = half == null ? size : Size(size.width / 2, size.height);
    final rightFirst = reader.galleryWidePageSplit == WidePageSplit.rightFirst;
    final showsRight = rightFirst == (half == GalleryHalf.first);
    _releaseAfterBuild(provider);
    return PhotoViewGalleryPageOptions.customChild(
      controller: controller,
      childSize: childSize,
      initialScale: initialScale,
      minScale: minScale,
      maxScale: maxScale,
      // A box of the image's (or the half's) shape: `cover` draws the image
      // whole, or crops it to the half the alignment picks.
      child: ComicImage(
        image: provider,
        width: childSize.width,
        height: childSize.height,
        fit: BoxFit.cover,
        alignment: half == null
            ? Alignment.center
            : showsRight
            ? Alignment.centerRight
            : Alignment.centerLeft,
        onInit: (state) => imageStates.add(state),
        onDispose: (state) => imageStates.remove(state),
      ),
    );
  }

  Widget buildPageImages(List<String> images, int startIndex) {
    Axis axis = (reader.mode == ReaderMode.galleryTopToBottom)
        ? Axis.vertical
        : Axis.horizontal;

    final order = galleryPageOrder(
      images,
      startIndex,
      rightToLeft: reader.mode == ReaderMode.galleryRightToLeft,
    );

    List<Widget> imageWidgets;

    if (order.length == 2) {
      imageWidgets = [
        Expanded(
          child: ComicImage(
            width: double.infinity,
            height: double.infinity,
            image: _createImageProviderFromKey(
              order[0].$1,
              context,
              order[0].$2,
            ),
            fit: BoxFit.contain,
            alignment: axis == Axis.vertical
                ? Alignment.bottomCenter
                : Alignment.centerRight,
            onInit: (state) => imageStates.add(state),
            onDispose: (state) => imageStates.remove(state),
          ),
        ),
        Expanded(
          child: ComicImage(
            width: double.infinity,
            height: double.infinity,
            image: _createImageProviderFromKey(
              order[1].$1,
              context,
              order[1].$2,
            ),
            fit: BoxFit.contain,
            alignment: axis == Axis.vertical
                ? Alignment.topCenter
                : Alignment.centerLeft,
            onInit: (state) => imageStates.add(state),
            onDispose: (state) => imageStates.remove(state),
          ),
        ),
      ];
    } else {
      imageWidgets = order.map((entry) {
        final (imageKey, number) = entry;
        ImageProvider imageProvider = _createImageProviderFromKey(
          imageKey,
          context,
          number,
        );
        return Expanded(
          child: ComicImage(
            image: imageProvider,
            fit: BoxFit.contain,
            onInit: (state) => imageStates.add(state),
            onDispose: (state) => imageStates.remove(state),
          ),
        );
      }).toList();
    }

    return axis == Axis.vertical
        ? Column(children: imageWidgets)
        : Row(children: imageWidgets);
  }

  @override
  Future<void> animateToPage(int page) {
    // Unmounted pager, e.g. while a chapter that failed to load shows its error.
    if (!controller.hasClients) return Future.value();
    if ((page - controller.page!.round()).abs() > 1) {
      controller.jumpToPage(page > controller.page! ? page - 1 : page + 1);
    }
    return controller.animateToPage(
      page,
      duration: const Duration(milliseconds: 200),
      curve: Curves.ease,
    );
  }

  @override
  void toPage(int page) {
    if (!controller.hasClients) return;
    controller.jumpToPage(page);
  }

  @override
  bool turnPage(bool forward) => false; // gallery 用默认按页码翻页

  @override
  bool jumpToChapter(int chapter, {bool toLastPage = false}) => false; // gallery keyed by chapter; uses the default remount path

  @override
  void syncAutoScroll() {} // gallery always turns pages on the reader's countdown

  @override
  bool get isImageZoomed {
    // 每页各自一个 PhotoViewController，取当前页的判断缩放；评论页等无控制器视为未缩放。
    final controller = photoViewControllers[reader.page];
    final scale = controller?.scale;
    if (scale == null) return false;
    // 与本页的初始缩放（fit/铺满屏幕时为 covered，非 1.0）比较，铺满屏幕模式下
    // 静止态就大于 1 也不误判为放大。
    final initial = controller!.getInitialScale?.call() ?? 1.0;
    return scale > initial * 1.01;
  }

  @override
  void handleDoubleTap(Offset location) {
    if (reader.effectiveSetting('quickCollectImage') == 'DoubleTap') {
      context.readerScaffold.addImageFavorite();
      return;
    }
    // 评论页等非图片页没有对应的 PhotoViewController，置空保护避免空指针
    var controller = photoViewControllers[reader.page];
    controller?.onDoubleClick?.call();
  }

  @override
  void handleLongPressDown(Offset location) {
    if (!reader.effectiveSetting('enableLongPressToZoom') || fingers != 1) {
      return;
    }
    var photoViewController = photoViewControllers[reader.page];
    if (photoViewController == null) return;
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
    isLongPressing = true;
  }

  @override
  void handleLongPressUp(Offset location) {
    if (!reader.effectiveSetting('enableLongPressToZoom') || !isLongPressing) {
      return;
    }
    var photoViewController = photoViewControllers[reader.page];
    if (photoViewController == null) {
      isLongPressing = false;
      return;
    }
    double target = photoViewController.getInitialScale!.call()!;
    photoViewController.animateScale?.call(target);
    isLongPressing = false;
  }

  Timer? keyRepeatTimer;

  @override
  void handleKeyEvent(KeyEvent event) {
    if (isTvApp) {
      if (event is KeyUpEvent || reader.isPageAnimating) return;
      final key = event.logicalKey;
      final down = key == LogicalKeyboardKey.arrowDown;
      if (down || key == LogicalKeyboardKey.arrowUp) {
        if (reader.tvFitWidth && _tvPanImage(reader, imageStates, down)) return;
        if (reader.mode != ReaderMode.galleryTopToBottom) return;
      }
      final forward =
          down ||
          (reader.mode == ReaderMode.galleryRightToLeft
              ? key == LogicalKeyboardKey.arrowLeft
              : key == LogicalKeyboardKey.arrowRight);
      _tvTurn(reader, forward, event);
      return;
    }
    bool? forward;
    if (reader.mode == ReaderMode.galleryLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = true;
    } else if (reader.mode == ReaderMode.galleryRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = true;
    } else if (reader.mode == ReaderMode.galleryTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      forward = true;
    } else if (reader.mode == ReaderMode.galleryTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      forward = false;
    } else if (reader.mode == ReaderMode.galleryLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = false;
    } else if (reader.mode == ReaderMode.galleryRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = false;
    }
    if (event is KeyDownEvent) {
      if (keyRepeatTimer != null) {
        keyRepeatTimer!.cancel();
        keyRepeatTimer = null;
      }
      if (forward == true) {
        reader.toPage(reader.page + 1);
      } else if (forward == false) {
        reader.toPage(reader.page - 1);
      }
    }
    if (event is KeyRepeatEvent && keyRepeatTimer == null) {
      keyRepeatTimer = Timer.periodic(
        reader.enablePageAnimation(reader.cid, reader.type)
            ? const Duration(milliseconds: 200)
            : const Duration(milliseconds: 50),
        (timer) {
          if (!mounted) {
            timer.cancel();
            return;
          } else if (forward == true) {
            reader.toPage(reader.page + 1);
          } else if (forward == false) {
            reader.toPage(reader.page - 1);
          }
        },
      );
    }
    if (event is KeyUpEvent && keyRepeatTimer != null) {
      keyRepeatTimer!.cancel();
      keyRepeatTimer = null;
    }
  }

  @override
  bool handleOnTap(Offset location) {
    return false;
  }

  @override
  Future<Uint8List?> getImageByOffset(Offset offset) async {
    ReaderImageProvider? provider;
    for (var imageState in imageStates) {
      if ((imageState as _ComicImageState).containsPoint(offset)) {
        provider = imageState.widget.image as ReaderImageProvider;
      }
    }
    if (provider == null) return null;
    if (provider.imageKey.startsWith("file://")) {
      return await File(provider.imageKey.substring(7)).readAsBytes();
    } else {
      final cache = await CacheManager().findCache(
        "${provider.imageKey}@${provider.sourceKey}@${provider.cid}@${provider.eid}",
      );
      return cache?.readAsBytes();
    }
  }

  @override
  String? getImageKeyByOffset(Offset offset) {
    var range = getCurrentPageImageRange();
    if (range == null) return null;

    var (startIndex, endIndex) = range;
    int actualImageCount = endIndex - startIndex;

    if (actualImageCount == 1) {
      return reader.images![startIndex];
    }

    for (var imageState in imageStates) {
      if ((imageState as _ComicImageState).containsPoint(offset)) {
        var imageKey =
            (imageState.widget.image as ReaderImageProvider).imageKey;
        int index = reader.images!.indexOf(imageKey);
        if (index >= startIndex && index < endIndex) {
          return imageKey;
        }
      }
    }

    return reader.images![startIndex];
  }
}

/// The images of a multi-image gallery page in the order they are laid out,
/// each with its 1-based number in the chapter. Right-to-left reading lays
/// them out reversed, but every image keeps its own number: translations
/// and custom image processing are addressed by it.
List<(String, int)> galleryPageOrder(
  List<String> imageKeys,
  int startIndex, {
  required bool rightToLeft,
}) {
  final order = [
    for (var i = 0; i < imageKeys.length; i++)
      (imageKeys[i], startIndex + i + 1),
  ];
  return rightToLeft ? order.reversed.toList() : order;
}
