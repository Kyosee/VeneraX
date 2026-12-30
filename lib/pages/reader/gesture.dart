part of 'reader.dart';

class _ReaderGestureDetector extends StatefulWidget {
  const _ReaderGestureDetector({required this.child});

  final Widget child;

  @override
  State<_ReaderGestureDetector> createState() => _ReaderGestureDetectorState();
}

class _ReaderGestureDetectorState
    extends AutomaticGlobalState<_ReaderGestureDetector> {
  late TapGestureRecognizer _tapGestureRecognizer;

  static const _kDoubleTapMaxTime = Duration(milliseconds: 200);

  static const _kLongPressMinTime = Duration(milliseconds: 250);
  static const _kImageMenuDelay = Duration(milliseconds: 700);
  static const _kImageMenuSlopSquared = 10.0 * 10.0;

  Timer? _longPressTimer;

  Offset? _imageMenuOrigin;
  bool _imageMenuReady = false;
  bool _imageActionsOpen = false;

  static const _kDoubleTapMaxDistanceSquared = 20.0 * 20.0;

  static const _kTapToTurnPagePercent = 0.3;

  /// 手指移动超过此距离(平方, 逻辑像素)即判定为拖动, 而非点按/长按。
  /// 这样滑动收藏等手势无需等长按计时器 250ms 就能触发, 快速滑动也能识别 (#96)。
  static const _kDragStartThresholdSquared = 20.0 * 20.0;

  final _dragListeners = <_DragListener>[];

  int fingers = 0;

  late _ReaderState reader;

  bool ignoreNextTag = false;

  void ignoreNextTap() {
    ignoreNextTag = true;
  }

  void clearIgnoreNextTap() {
    ignoreNextTag = false;
  }

  @override
  void initState() {
    _tapGestureRecognizer = TapGestureRecognizer()
      ..onTapUp = onTapUp
      ..onSecondaryTapUp = (details) {
        onSecondaryTapUp(details.globalPosition);
      };
    super.initState();
    context.readerScaffold._gestureDetectorState = this;
    reader = context.reader;
  }

  @override
  void dispose() {
    _longPressTimer?.cancel();
    _tapGestureRecognizer.dispose();
    _dragListeners.clear();
    _previousEvent = null;
    _lastTapPointer = null;
    _lastTapMoveDistance = null;
    _lastTapImageTarget = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        _cancelImageMenu();
        if (event.position == Offset.zero) {
          _previousEvent = null;
          return;
        }
        _increaseFingers();
        _longPressTimer?.cancel();
        if (ignoreNextTag) {
          ignoreNextTag = false;
          return;
        }
        _tapGestureRecognizer.addPointer(event);
        if (fingers != 1 || event.buttons != kPrimaryButton) {
          _lastTapPointer = null;
          _lastTapMoveDistance = null;
          _lastTapImageTarget = null;
          _previousEvent = null;
          _dragInProgress = false;
          return;
        }
        _suppressNextTapUp = false;
        _lastTapPointer = event.pointer;
        _lastTapMoveDistance = Offset.zero;
        final target = reader._imageViewController?.getImageTargetByOffset(
          event.position,
        );
        _lastTapImageTarget = target;
        if (_dragInProgress) {
          for (var dragListener in _dragListeners) {
            dragListener.onStart?.call(event.position, target);
          }
          _dragInProgress = false;
        }
        final action = reader.effectiveSetting('longPressAction');
        if (action == 'none' ||
            (action == 'menu' && event.kind == PointerDeviceKind.mouse)) {
          return;
        }
        if (action == 'menu') _imageMenuOrigin = event.position;
        _longPressTimer = Timer(
          action == 'menu' ? _kImageMenuDelay : _kLongPressMinTime,
          () {
            if (!mounted || _lastTapPointer != event.pointer || fingers != 1) {
              return;
            }
            // 拖动可能已在 onPointerMove 里提前判定, 此处不再重复启动, 否则会二次 onStart。
            if (_dragInProgress) {
              return;
            }
            if (action == 'menu') {
              // A held finger can still start a swipe. Only commit on release.
              _previousEvent = null;
              _suppressNextTapUp = true;
              _imageMenuReady = _canOpenImageMenu(
                event.position + _lastTapMoveDistance!,
              );
              if (_imageMenuReady &&
                  App.isMobile &&
                  reader.effectiveSetting('imageMenuHaptics') == true) {
                // Optional feedback must never delay or prevent the menu.
                HapticFeedback.lightImpact().ignore();
              }
              return;
            }
            final moveDistance = _lastTapMoveDistance;
            if (moveDistance != null) {
              if (moveDistance.distanceSquared < 20.0 * 20.0) {
                _longPressInProgress = true;
                _previousEvent = null;
                reader._imageViewController?.handleLongPressDown(
                  event.position,
                );
              } else {
                _dragInProgress = true;
                for (var dragListener in _dragListeners) {
                  dragListener.onStart?.call(event.position, target);
                  dragListener.onMove?.call(moveDistance);
                }
              }
            }
          },
        );
      },
      onPointerMove: (event) {
        if (event.pointer == _lastTapPointer && _lastTapMoveDistance != null) {
          _lastTapMoveDistance = event.delta + _lastTapMoveDistance!;
          if (_imageMenuOrigin != null &&
              _lastTapMoveDistance!.distanceSquared > _kImageMenuSlopSquared) {
            _cancelImageMenu();
          }
          if (_lastTapMoveDistance!.distanceSquared >
              _kDragStartThresholdSquared) {
            _longPressTimer?.cancel();
          }
          // 移动越过阈值即立即判定为拖动, 无需等长按计时器 250ms, 使快速滑动
          // 手势 (如滑动收藏) 也能被识别, 不再要求缓慢长划 (#96)。
          if (!_dragInProgress &&
              !_longPressInProgress &&
              fingers == 1 &&
              _lastTapMoveDistance!.distanceSquared >
                  _kDragStartThresholdSquared) {
            _dragInProgress = true;
            for (var dragListener in _dragListeners) {
              // Edge exclusion must use the pointer-down position.
              dragListener.onStart?.call(
                event.position - _lastTapMoveDistance!,
                _lastTapImageTarget,
              );
              dragListener.onMove?.call(_lastTapMoveDistance!);
            }
            // 本次事件的位移已在上面随累计值一起下发, 不再重复下发。
            return;
          }
        }
        if (_dragInProgress) {
          for (var dragListener in _dragListeners) {
            dragListener.onMove?.call(event.delta);
          }
        }
      },
      onPointerUp: (event) {
        _longPressTimer?.cancel();
        _decreaseFingers();
        if (_imageMenuReady &&
            event.pointer == _lastTapPointer &&
            _canOpenImageMenu(event.position)) {
          _showImageActions(_imageMenuOrigin!, _lastTapImageTarget);
        }
        _finishActivePointer(event.position);
      },
      onPointerCancel: (event) {
        _longPressTimer?.cancel();
        _decreaseFingers();
        _finishActivePointer(event.position, canceled: true);
      },
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          onMouseWheel(event.scrollDelta.dy > 0);
        }
      },
      child: widget.child,
    );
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

  void _cancelImageMenu() {
    _imageMenuOrigin = null;
    _imageMenuReady = false;
  }

  bool _canOpenImageMenu(Offset position) {
    final origin = _imageMenuOrigin;
    final target = _lastTapImageTarget;
    if (origin == null ||
        target == null ||
        (position - origin).distanceSquared > _kImageMenuSlopSquared ||
        !reader._readerRouteVisible ||
        !reader._appIsForeground ||
        reader.effectiveSetting('longPressAction') != 'menu') {
      return false;
    }
    // Auto-turning can replace the image without moving the pointer.
    final current = reader._imageViewController?.getImageTargetByOffset(
      position,
    );
    return current != null &&
        current.provider == target.provider &&
        current.provider.page == target.provider.page;
  }

  void _finishActivePointer(Offset position, {bool canceled = false}) {
    _cancelImageMenu();
    if (_longPressInProgress) {
      reader._imageViewController?.handleLongPressUp(position);
      _longPressInProgress = false;
      _suppressNextTapUp = !canceled;
    }
    if (_dragInProgress) {
      for (var dragListener in _dragListeners) {
        if (!canceled) dragListener.onEnd?.call();
      }
      _dragInProgress = false;
    }
    _lastTapPointer = null;
    _lastTapMoveDistance = null;
    _lastTapImageTarget = null;
    if (canceled) {
      _previousEvent = null;
      _suppressNextTapUp = false;
    }
  }

  void onMouseWheel(bool forward) {
    if (HardwareKeyboard.instance.isControlPressed) {
      return;
    }
    if (context.reader.mode.key.startsWith('gallery')) {
      if (forward) {
        if (!context.reader.toNextPage() &&
            !context.reader.isLastChapterOfGroup) {
          context.reader.toNextChapter();
        }
      } else {
        if (!context.reader.toPrevPage() &&
            !context.reader.isFirstChapterOfGroup) {
          context.reader.toPrevChapter(toLastPage: true);
        }
      }
    }
  }

  TapUpDetails? _previousEvent;

  int? _lastTapPointer;

  Offset? _lastTapMoveDistance;

  _ReaderImageTarget? _lastTapImageTarget;

  bool _longPressInProgress = false;

  bool _suppressNextTapUp = false;

  bool _dragInProgress = false;

  bool get _enableDoubleTapToZoom => appdata.settings.getReaderSetting(
    reader.cid,
    reader.type.sourceKey,
    'enableDoubleTapToZoom',
  );

  void onTapUp(TapUpDetails event) {
    if (event.globalPosition == Offset.zero &&
        event.localPosition == Offset.zero) {
      _previousEvent = null;
      return;
    }
    if (_suppressNextTapUp || _longPressInProgress) {
      _suppressNextTapUp = false;
      _longPressInProgress = false;
      _previousEvent = null;
      return;
    }
    final location = event.globalPosition;
    if (!_enableDoubleTapToZoom) {
      onTap(location);
      return;
    }
    final previousLocation = _previousEvent?.globalPosition;
    if (previousLocation != null) {
      if ((location - previousLocation).distanceSquared <
          _kDoubleTapMaxDistanceSquared) {
        onDoubleTap(location);
        _previousEvent = null;
        return;
      } else {
        onTap(previousLocation);
      }
    }
    _previousEvent = event;
    Future.delayed(_kDoubleTapMaxTime, () {
      if (mounted && _previousEvent == event) {
        onTap(location);
        _previousEvent = null;
      }
    });
  }

  void onTap(Offset location) {
    if (reader._imageViewController!.handleOnTap(location)) {
      return;
    } else if (_handleTapGrid(
      location,
      onComments: reader.isOnChapterCommentsPage,
    )) {
      return;
    } else if (context.readerScaffold.isOpen) {
      context.readerScaffold.openOrClose();
    } else if (reader.isOnChapterCommentsPage) {
      // The toolbar doesn't open from the chapter comments page.
      _turnPageByTap(location);
    } else if (!_turnPageByTap(location)) {
      context.readerScaffold.openOrClose();
    }
  }

  /// A tap on the chapter comments that none of their controls took: hides
  /// the toolbar, or turns the page from the tap zones. Never opens the
  /// toolbar.
  void onChapterCommentsTap(Offset location) {
    if (!mounted) return;
    if (reader._imageViewController?.handleOnTap(location) ?? false) return;
    if (_handleTapGrid(location, onComments: true)) return;
    if (context.readerScaffold.isOpen) {
      context.readerScaffold.openOrClose();
    } else {
      _turnPageByTap(location);
    }
  }

  /// A valid, enabled grid consumes every single tap, including no-op cells.
  /// The image controller gets first refusal (e.g. while scrolling).
  bool _handleTapGrid(Offset location, {required bool onComments}) {
    final profile = TapGridProfile.parse(
      reader.effectiveSetting(TapGridProfile.settingKey),
    );
    if (profile == null || !profile.enabled) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return true;
    final index = tapGridIndex(box.globalToLocal(location), box.size);
    if (index == null) return true;
    final action = profile.actions[index];
    if (action == TapGridAction.none) return true;
    final scaffold = context.readerScaffold;
    // A tap capable of doing something still dismisses open chrome first.
    // Comments never open the toolbar; their controls keep their own gestures.
    if (scaffold.isOpen) {
      scaffold.openOrClose();
    } else {
      switch (action) {
        case TapGridAction.prev:
          _tapBackward();
        case TapGridAction.next:
          _tapForward();
        case TapGridAction.toolbar:
          if (!onComments) scaffold.openOrClose();
        case TapGridAction.none:
          break;
      }
    }
    return true;
  }

  // Past either end of a chapter, like a swipe: into the neighbouring
  // chapter, at its last page (its comments, when shown) going back.
  bool _tapBackward() =>
      reader.toPrevPage() ||
      (!reader.isFirstChapterOfGroup && reader.toPrevChapter(toLastPage: true));

  bool _tapForward() =>
      reader.toNextPage() ||
      (!reader.isLastChapterOfGroup && reader.toNextChapter());

  /// Turns the page when tap to turn is on and [location] falls in a tap
  /// zone; false otherwise.
  bool _turnPageByTap(Offset location) {
    if (!appdata.settings.getReaderSetting(
      reader.cid,
      reader.type.sourceKey,
      'enableTapToTurnPages',
    )) {
      return false;
    }
    bool isLeft = false, isRight = false, isTop = false, isBottom = false;
    final width = context.width;
    final height = context.height;
    final x = location.dx;
    final y = location.dy;
    if (x < width * _kTapToTurnPagePercent) {
      isLeft = true;
    } else if (x > width * (1 - _kTapToTurnPagePercent)) {
      isRight = true;
    }
    if (y < height * _kTapToTurnPagePercent) {
      isTop = true;
    } else if (y > height * (1 - _kTapToTurnPagePercent)) {
      isBottom = true;
    }
    var prev = _tapBackward;
    var next = _tapForward;
    final customZones = appdata.settings.getReaderSetting(
      reader.cid,
      reader.type.sourceKey,
      'enableCustomTapZones',
    );
    if (customZones == true) {
      // 自定义翻页区域：由用户为四条边缘各自指定动作。角落同属两条边时
      // 上下优先于左右；若命中边动作为 'none' 则回退到相邻边的非 none 动作。
      String action = 'none';
      String? zone(String key) => appdata.settings.getReaderSetting(
        reader.cid,
        reader.type.sourceKey,
        key,
      );
      for (final a in <String?>[
        if (isTop) zone('tapZoneTop'),
        if (isBottom) zone('tapZoneBottom'),
        if (isLeft) zone('tapZoneLeft'),
        if (isRight) zone('tapZoneRight'),
      ]) {
        if (a != null && a != 'none') {
          action = a;
          break;
        }
      }
      if (action == 'prev') {
        prev();
        return true;
      } else if (action == 'next') {
        next();
        return true;
      }
      // 'none' 或点在中心区域：落到打开/关闭工具栏
      return false;
    }
    if (appdata.settings.getReaderSetting(
      reader.cid,
      reader.type.sourceKey,
      'reverseTapToTurnPages',
    )) {
      prev = _tapForward;
      next = _tapBackward;
    }
    switch (reader.mode) {
      case ReaderMode.galleryLeftToRight:
      case ReaderMode.continuousLeftToRight:
        if (isLeft) {
          prev();
        } else if (isRight) {
          next();
        } else {
          return false;
        }
      case ReaderMode.galleryRightToLeft:
      case ReaderMode.continuousRightToLeft:
        if (isLeft) {
          next();
        } else if (isRight) {
          prev();
        } else {
          return false;
        }
      case ReaderMode.galleryTopToBottom:
      case ReaderMode.continuousTopToBottom:
        if (isTop) {
          prev();
        } else if (isBottom) {
          next();
        } else {
          return false;
        }
    }
    return true;
  }

  /// Chapter comments whose page taps go to [onChapterCommentsTap]: their
  /// touches skip the reader's long press, drags and double tap, while the
  /// right-click menu still works.
  Widget wrapChapterComments(Widget comments) {
    return Listener(
      onPointerDown: (event) {
        if ((event.buttons & kSecondaryButton) == 0) ignoreNextTap();
      },
      child: comments,
    );
  }

  void onDoubleTap(Offset location) {
    context.reader._imageViewController?.handleDoubleTap(location);
  }

  void onSecondaryTapUp(Offset location) {
    _showImageActions(
      location,
      reader._imageViewController?.getImageTargetByOffset(location),
      includeReaderActions: true,
    );
  }

  Future<void> _showImageActions(
    Offset location,
    _ReaderImageTarget? target, {
    bool includeReaderActions = false,
  }) async {
    if (_imageActionsOpen || !mounted) return;
    if (target == null && !includeReaderActions) return;
    final scaffold = context.readerScaffold;
    final sourceKey = reader.type.sourceKey;
    final liked =
        target != null &&
        ImageFavoriteManager().has(
          reader.cid,
          sourceKey,
          target.provider.eid,
          target.provider.page,
          target.chapter,
        );
    _imageActionsOpen = true;
    try {
      await showMenuX(
        context,
        location,
        [
          if (target != null) ...[
            if (!target.provider.imageKey.startsWith('file://'))
              MenuEntry(
                icon: liked ? Icons.favorite : Icons.favorite_border,
                text: liked ? 'Uncollect image'.tl : 'Collect the image'.tl,
                onClick: () {
                  if (mounted) scaffold.addImageFavorite(target: target);
                },
              ),
            MenuEntry(
              icon: Icons.save_alt,
              text: 'Save Image'.tl,
              onClick: () => saveImage(target),
            ),
            if (App.isDesktop)
              MenuEntry(
                icon: Icons.copy,
                text: 'Copy Image'.tl,
                onClick: () => copyImage(target),
              ),
            MenuEntry(
              icon: Icons.photo_album_outlined,
              text: 'Set as cover'.tl,
              onClick: () => _setAsCover(sourceKey, target.provider),
            ),
            MenuEntry(
              icon: Icons.bookmark_add_outlined,
              text: 'Favorite comic'.tl,
              onClick: () {
                if (mounted) addFavorite([reader.widget.history]);
              },
            ),
            if (scaffold.canDownloadFromReader(target: target))
              MenuEntry(
                icon: Icons.download_outlined,
                text: 'Download chapter'.tl,
                onClick: () {
                  if (mounted) {
                    scaffold.downloadFromReader(chapterId: target.provider.eid);
                  }
                },
              ),
          ],
          if (includeReaderActions) ...[
            MenuEntry(
              icon: Icons.settings,
              text: "Settings".tl,
              onClick: () {
                context.readerScaffold.openSetting();
              },
            ),
            MenuEntry(
              icon: Icons.menu,
              text: "Chapters".tl,
              onClick: () {
                context.readerScaffold.openChapterDrawer();
              },
            ),
            MenuEntry(
              icon: Icons.fullscreen,
              text: AppShortcuts.hint(
                "Fullscreen".tl,
                ShortcutAction.toggleFullscreen,
              ),
              onClick: () {
                context.reader.fullscreen();
              },
            ),
            MenuEntry(
              icon: Icons.exit_to_app,
              text: "Exit".tl,
              onClick: () {
                context.pop();
              },
            ),
          ],
        ],
        title: 'Image actions'.tl,
        subtitle: target == null
            ? null
            : 'Chapter @chapter · Page @page'.tlParams({
                'chapter': target.chapter,
                'page': target.provider.page,
              }),
      );
    } finally {
      _imageActionsOpen = false;
    }
  }

  void addDragListener(_DragListener listener) {
    _dragListeners.add(listener);
  }

  void removeDragListener(_DragListener listener) {
    _dragListeners.remove(listener);
  }

  @override
  Object? get key => "reader_gesture";

  Future<void> _setAsCover(
    String sourceKey,
    ReaderImageProvider provider,
  ) async {
    try {
      final image = await provider.loadOriginal();
      await ComicCoverStore.setBytes(sourceKey, provider.cid, image);
      if (mounted) context.showMessage(message: 'Cover updated'.tl);
    } catch (e, stackTrace) {
      Log.error('Comic cover', e, stackTrace);
      if (mounted) context.showMessage(message: 'Failed to set the cover'.tl);
    }
  }

  void copyImage(_ReaderImageTarget target) async {
    try {
      final image = await target.provider.loadOriginal();
      if (!mounted) return;
      await writeImageToClipboard(image);
    } catch (e, stackTrace) {
      Log.error('Reader image', e, stackTrace);
      if (mounted) context.showMessage(message: 'No Image'.tl);
    }
  }

  void saveImage(_ReaderImageTarget target) async {
    try {
      final image = await target.provider.loadOriginal();
      if (!mounted) return;
      final filetype = detectFileType(image);
      await saveFile(filename: 'image${filetype.ext}', data: image);
    } catch (e, stackTrace) {
      Log.error('Reader image', e, stackTrace);
      if (mounted) context.showMessage(message: 'No Image'.tl);
    }
  }
}

class _DragListener {
  void Function(Offset point, _ReaderImageTarget? target)? onStart;
  void Function(Offset offset)? onMove;
  void Function()? onEnd;

  _DragListener({this.onStart, this.onMove, this.onEnd});
}
