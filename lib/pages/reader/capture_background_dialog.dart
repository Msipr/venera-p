part of 'reader.dart';

const double kDefaultWideAspectRatio = 16.0 / 9.0;

enum CropMode { original, wide, square, free }

extension CropModeX on CropMode {
  String get label => switch (this) {
    CropMode.original => 'Original'.tl,
    CropMode.wide => 'Wide'.tl,
    CropMode.square => 'Square'.tl,
    CropMode.free => 'Free'.tl,
  };
}

enum _FreeCorner { topLeft, topRight, bottomLeft, bottomRight }

class CaptureBackgroundDialog extends StatefulWidget {
  const CaptureBackgroundDialog({
    super.key,
    this.imageBytes,
    this.imageFile,
    this.initialScale,
    required this.comicId,
    required this.sourceKey,
    this.title,
    this.cover,
    this.initialCropLeft,
    this.initialCropTop,
    this.initialCropRight,
    this.initialCropBottom,
    this.initialFocalX,
    this.initialFocalY,
    this.persistOnSave = true,
  });

  final Uint8List? imageBytes;
  final File? imageFile;
  final double? initialScale;
  final String comicId;
  final String sourceKey;
  final String? title;
  final String? cover;
  final double? initialCropLeft;
  final double? initialCropTop;
  final double? initialCropRight;
  final double? initialCropBottom;
  final double? initialFocalX;
  final double? initialFocalY;
  final bool persistOnSave;

  @override
  State<CaptureBackgroundDialog> createState() =>
      _CaptureBackgroundDialogState();
}

class _CaptureBackgroundDialogState extends State<CaptureBackgroundDialog> {
  static const double _focusHitRadius = 24.0;

  Size _pixelSize = Size.zero;
  Size _layoutSize = Size.zero;
  Rect _cropBoxRect = Rect.zero;
  Rect _referenceCropBoxRect = Rect.zero;
  Rect? _freeRect;
  Offset _imageOffset = Offset.zero;
  Offset _focusInRawImage = Offset.zero;
  double _scaleMultiplier = 1.0;
  CropMode _cropMode = CropMode.original;
  bool _draggingFocus = false;
  _FreeCorner? _draggingFreeCorner;
  ImageStream? _imageStream;
  ImageStreamListener? _imageStreamListener;
  // store initial normalized values for use during first layout
  Rect? _initialCropRectNorm;
  Offset? _initialFocalNorm;

  @override
  void initState() {
    super.initState();
    if (widget.initialScale != null && widget.initialScale! > 0) {
      _scaleMultiplier = widget.initialScale!.clamp(1.0, 3.0);
    }
    _loadImageSize();
  }

  @override
  void dispose() {
    if (_imageStream != null && _imageStreamListener != null) {
      _imageStream!.removeListener(_imageStreamListener!);
    }
    super.dispose();
  }

  Future<void> _loadImageSize() async {
    if ((widget.imageBytes == null || widget.imageBytes!.isEmpty) &&
        widget.imageFile == null) {
      return;
    }

    final ImageProvider imageProvider = widget.imageFile != null
        ? FileImage(widget.imageFile!)
        : MemoryImage(widget.imageBytes!);
    final configuration = ImageConfiguration.empty;
    _imageStream = imageProvider.resolve(configuration);
    _imageStreamListener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        if (!mounted) {
          _imageStream!.removeListener(_imageStreamListener!);
          return;
        }

        final width = info.image.width.toDouble();
        final height = info.image.height.toDouble();
        final valid =
            width.isFinite && height.isFinite && width > 1 && height > 1;
        if (!valid) {
          debugPrint(
            'CaptureBackgroundDialog invalid resolved size: $width x $height',
          );
          _imageStream!.removeListener(_imageStreamListener!);
          return;
        }

        setState(() {
          _pixelSize = Size(width, height);
          _focusInRawImage = Offset(
            _pixelSize.width / 2,
            _pixelSize.height / 2,
          );
          if (widget.initialCropLeft != null &&
              widget.initialCropTop != null &&
              widget.initialCropRight != null &&
              widget.initialCropBottom != null) {
            _initialCropRectNorm = Rect.fromLTRB(
              widget.initialCropLeft!.clamp(0.0, 1.0),
              widget.initialCropTop!.clamp(0.0, 1.0),
              widget.initialCropRight!.clamp(0.0, 1.0),
              widget.initialCropBottom!.clamp(0.0, 1.0),
            );
          }
          if (widget.initialFocalX != null && widget.initialFocalY != null) {
            _initialFocalNorm = Offset(
              widget.initialFocalX!.clamp(0.0, 1.0),
              widget.initialFocalY!.clamp(0.0, 1.0),
            );
          }
        });
        _imageStream!.removeListener(_imageStreamListener!);
      },
      onError: (Object exception, StackTrace? stackTrace) {
        _imageStream!.removeListener(_imageStreamListener!);
        if (!mounted) {
          return;
        }
        unawaited(() async {
          try {
            final bytes =
                widget.imageBytes ?? (await widget.imageFile!.readAsBytes());
            final codec = await ui.instantiateImageCodec(bytes);
            final frame = await codec.getNextFrame();
            final image = frame.image;
            final width = image.width.toDouble();
            final height = image.height.toDouble();
            if (!mounted) return;
            if (width.isFinite && height.isFinite && width > 1 && height > 1) {
              setState(() {
                _pixelSize = Size(width, height);
                _focusInRawImage = Offset(
                  _pixelSize.width / 2,
                  _pixelSize.height / 2,
                );
              });
            } else {
              debugPrint(
                'CaptureBackgroundDialog fallback decode invalid: $width x $height',
              );
            }
          } catch (_) {
            debugPrint('CaptureBackgroundDialog fallback decode failed');
          }
        }());
      },
    );

    _imageStream!.addListener(_imageStreamListener!);
  }

  Rect _safeViewportRect(double localW, double localH) {
    return Rect.fromLTWH(0, 0, localW, localH).deflate(20.0);
  }

  double _targetRatioForMode(CropMode mode) {
    switch (mode) {
      case CropMode.original:
        return _pixelSize.width > 0
            ? (_pixelSize.width / _pixelSize.height)
            : 1.0;
      case CropMode.wide:
        return kDefaultWideAspectRatio;
      case CropMode.square:
        return 1.0;
      case CropMode.free:
        return _pixelSize.width > 0
            ? (_pixelSize.width / _pixelSize.height)
            : 1.0;
    }
  }

  double _targetRatio() => _targetRatioForMode(_cropMode);

  Rect _computeCropBoxRectForMode({
    required double localW,
    required double localH,
    required CropMode mode,
  }) {
    if (_pixelSize.width <= 1 ||
        _pixelSize.height <= 1 ||
        !(_pixelSize.width.isFinite && _pixelSize.height.isFinite)) {
      return Rect.zero;
    }

    final safeViewport = _safeViewportRect(localW, localH);
    final targetRatio = _targetRatioForMode(mode);
    double boxWidth = safeViewport.width;
    double boxHeight = boxWidth / targetRatio;
    if (boxHeight > safeViewport.height) {
      boxHeight = safeViewport.height;
      boxWidth = boxHeight * targetRatio;
    }

    boxWidth = math.max(boxWidth, 20.0);
    boxHeight = math.max(boxHeight, 20.0);

    final left = safeViewport.left + (safeViewport.width - boxWidth) / 2;
    final top = safeViewport.top + (safeViewport.height - boxHeight) / 2;
    final rect = Rect.fromLTWH(left, top, boxWidth, boxHeight);
    final center = safeViewport.center;
    final dx = center.dx - rect.center.dx;
    final dy = center.dy - rect.center.dy;
    return rect.translate(dx, dy);
  }

  Rect _clampFreeRect(Rect rect) {
    if (_layoutSize.width <= 0 || _layoutSize.height <= 0) {
      return rect;
    }

    final maxRect = _referenceCropBoxRect == Rect.zero
        ? _computeCropBoxRectForMode(
            localW: _layoutSize.width,
            localH: _layoutSize.height,
            mode: CropMode.original,
          )
        : _referenceCropBoxRect;

    const minSize = 60.0;
    final clampedLeft = rect.left.clamp(maxRect.left, maxRect.right - minSize);
    final clampedTop = rect.top.clamp(maxRect.top, maxRect.bottom - minSize);
    final clampedRight = rect.right.clamp(clampedLeft + minSize, maxRect.right);
    final clampedBottom = rect.bottom.clamp(
      clampedTop + minSize,
      maxRect.bottom,
    );
    return Rect.fromLTRB(clampedLeft, clampedTop, clampedRight, clampedBottom);
  }

  void _computeCropBoxRect({required double localW, required double localH}) {
    if (_cropMode == CropMode.free) {
      if (_referenceCropBoxRect == Rect.zero ||
          _referenceCropBoxRect.width <= 0 ||
          _referenceCropBoxRect.height <= 0) {
        _referenceCropBoxRect = _computeCropBoxRectForMode(
          localW: localW,
          localH: localH,
          mode: CropMode.original,
        );
      }
      if (_freeRect == null ||
          _freeRect!.width <= 0 ||
          _freeRect!.height <= 0 ||
          _freeRect!.left < _safeViewportRect(localW, localH).left ||
          _freeRect!.right > _safeViewportRect(localW, localH).right ||
          _freeRect!.top < _safeViewportRect(localW, localH).top ||
          _freeRect!.bottom > _safeViewportRect(localW, localH).bottom) {
        _freeRect = _referenceCropBoxRect;
      }
      _cropBoxRect = _freeRect!;
      return;
    }

    _cropBoxRect = _computeCropBoxRectForMode(
      localW: localW,
      localH: localH,
      mode: _cropMode,
    );
  }

  double _minScale() {
    final referenceRect = _cropMode == CropMode.free
        ? (_referenceCropBoxRect == Rect.zero
              ? _computeCropBoxRectForMode(
                  localW: _layoutSize.width,
                  localH: _layoutSize.height,
                  mode: CropMode.original,
                )
              : _referenceCropBoxRect)
        : _cropBoxRect;

    if (_pixelSize.width <= 0 ||
        _pixelSize.height <= 0 ||
        referenceRect == Rect.zero) {
      return 1.0;
    }

    return math.max(
      referenceRect.width / _pixelSize.width,
      referenceRect.height / _pixelSize.height,
    );
  }

  double _currentScale() => _minScale() * _scaleMultiplier;

  Offset _rawToScreen(Offset rawPoint) {
    return _imageOffset +
        Offset(rawPoint.dx * _currentScale(), rawPoint.dy * _currentScale());
  }

  Offset _screenToRaw(Offset screenPoint) {
    return Offset(
      (screenPoint.dx - _imageOffset.dx) / _currentScale(),
      (screenPoint.dy - _imageOffset.dy) / _currentScale(),
    );
  }

  Offset _focusScreenPoint() {
    if (_pixelSize.width <= 0 || _pixelSize.height <= 0) {
      return _cropBoxRect.center;
    }
    final screenPoint = _rawToScreen(_focusInRawImage);
    return Offset(
      screenPoint.dx.clamp(_cropBoxRect.left, _cropBoxRect.right),
      screenPoint.dy.clamp(_cropBoxRect.top, _cropBoxRect.bottom),
    );
  }

  void _resetImageToCropBox() {
    if (_pixelSize.width <= 0 ||
        _pixelSize.height <= 0 ||
        _cropBoxRect == Rect.zero) {
      return;
    }

    final anchorRaw = Offset(_pixelSize.width / 2, _pixelSize.height / 2);
    final scale = _currentScale();
    _imageOffset =
        _cropBoxRect.center -
        Offset(anchorRaw.dx * scale, anchorRaw.dy * scale);
    _clampImageOffset();
    _focusInRawImage = anchorRaw;
  }

  void _clampImageOffset() {
    if (_pixelSize.width <= 0 ||
        _pixelSize.height <= 0 ||
        _cropBoxRect == Rect.zero) {
      return;
    }

    final currentScale = _currentScale();
    final renderedWidth = _pixelSize.width * currentScale;
    final renderedHeight = _pixelSize.height * currentScale;

    final minX = _cropBoxRect.right - renderedWidth;
    final maxX = _cropBoxRect.left;
    final minY = _cropBoxRect.bottom - renderedHeight;
    final maxY = _cropBoxRect.top;

    final safeX = minX <= maxX
        ? _imageOffset.dx.clamp(minX, maxX)
        : (_cropBoxRect.left + _cropBoxRect.right - renderedWidth) / 2;
    final safeY = minY <= maxY
        ? _imageOffset.dy.clamp(minY, maxY)
        : (_cropBoxRect.top + _cropBoxRect.bottom - renderedHeight) / 2;

    _imageOffset = Offset(safeX, safeY);
  }

  _FreeCorner? _hitFreeHandle(Offset point) {
    if (_cropMode != CropMode.free || _freeRect == null) {
      return null;
    }

    final corners = {
      _FreeCorner.topLeft: _freeRect!.topLeft,
      _FreeCorner.topRight: _freeRect!.topRight,
      _FreeCorner.bottomLeft: _freeRect!.bottomLeft,
      _FreeCorner.bottomRight: _freeRect!.bottomRight,
    };

    for (final entry in corners.entries) {
      if ((entry.value - point).distance <= 24.0) {
        return entry.key;
      }
    }
    return null;
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (_pixelSize.width <= 0 ||
        _pixelSize.height <= 0 ||
        _cropBoxRect == Rect.zero) {
      return;
    }

    setState(() {
      if (_cropMode == CropMode.free &&
          _draggingFreeCorner != null &&
          _freeRect != null) {
        final freeRect = _freeRect!;
        final maxRect = _referenceCropBoxRect == Rect.zero
            ? _computeCropBoxRectForMode(
                localW: _layoutSize.width,
                localH: _layoutSize.height,
                mode: CropMode.original,
              )
            : _referenceCropBoxRect;
        late Rect nextRect;

        switch (_draggingFreeCorner!) {
          case _FreeCorner.topLeft:
            final left = (freeRect.left + details.delta.dx).clamp(
              maxRect.left,
              freeRect.right - 60.0,
            );
            final top = (freeRect.top + details.delta.dy).clamp(
              maxRect.top,
              freeRect.bottom - 60.0,
            );
            nextRect = Rect.fromLTRB(
              left,
              top,
              freeRect.right,
              freeRect.bottom,
            );
            break;
          case _FreeCorner.topRight:
            final right = (freeRect.right + details.delta.dx).clamp(
              freeRect.left + 60.0,
              maxRect.right,
            );
            final top = (freeRect.top + details.delta.dy).clamp(
              maxRect.top,
              freeRect.bottom - 60.0,
            );
            nextRect = Rect.fromLTRB(
              freeRect.left,
              top,
              right,
              freeRect.bottom,
            );
            break;
          case _FreeCorner.bottomLeft:
            final left = (freeRect.left + details.delta.dx).clamp(
              maxRect.left,
              freeRect.right - 60.0,
            );
            final bottom = (freeRect.bottom + details.delta.dy).clamp(
              freeRect.top + 60.0,
              maxRect.bottom,
            );
            nextRect = Rect.fromLTRB(
              left,
              freeRect.top,
              freeRect.right,
              bottom,
            );
            break;
          case _FreeCorner.bottomRight:
            final right = (freeRect.right + details.delta.dx).clamp(
              freeRect.left + 60.0,
              maxRect.right,
            );
            final bottom = (freeRect.bottom + details.delta.dy).clamp(
              freeRect.top + 60.0,
              maxRect.bottom,
            );
            nextRect = Rect.fromLTRB(
              freeRect.left,
              freeRect.top,
              right,
              bottom,
            );
            break;
        }

        _freeRect = _clampFreeRect(nextRect);
        _cropBoxRect = _freeRect!;
        return;
      }

      if (_draggingFocus) {
        final currentFocus = _focusScreenPoint();
        final nextFocus = currentFocus + details.delta;
        final clamped = Offset(
          nextFocus.dx.clamp(_cropBoxRect.left, _cropBoxRect.right),
          nextFocus.dy.clamp(_cropBoxRect.top, _cropBoxRect.bottom),
        );
        _focusInRawImage = _screenToRaw(clamped);
        _focusInRawImage = Offset(
          _focusInRawImage.dx.clamp(0.0, _pixelSize.width),
          _focusInRawImage.dy.clamp(0.0, _pixelSize.height),
        );
        return;
      }

      _imageOffset = Offset(
        _imageOffset.dx + details.delta.dx,
        _imageOffset.dy + details.delta.dy,
      );
      _clampImageOffset();
    });
  }

  void _handlePanStart(DragStartDetails details) {
    if (_pixelSize.width <= 0 ||
        _pixelSize.height <= 0 ||
        _cropBoxRect == Rect.zero) {
      _draggingFocus = false;
      _draggingFreeCorner = null;
      return;
    }

    if (_cropMode == CropMode.free && _freeRect != null) {
      final hitCorner = _hitFreeHandle(details.localPosition);
      if (hitCorner != null) {
        _draggingFreeCorner = hitCorner;
        _draggingFocus = false;
        return;
      }
    }

    final focusScreen = _focusScreenPoint();
    final distance = (details.localPosition - focusScreen).distance;
    _draggingFocus = distance <= _focusHitRadius;
    _draggingFreeCorner = null;
  }

  void _handlePanEnd(DragEndDetails details) {
    _draggingFocus = false;
    _draggingFreeCorner = null;
  }

  void _setScaleMultiplier(double value) {
    final next = value.clamp(1.0, 4.0);
    if ((next - _scaleMultiplier).abs() < 1e-6) {
      return;
    }

    setState(() {
      final oldScale = _currentScale();
      final anchorRaw = (_cropBoxRect.center - _imageOffset) / oldScale;
      _scaleMultiplier = next;
      final newScale = _currentScale();
      _imageOffset =
          _cropBoxRect.center -
          Offset(anchorRaw.dx * newScale, anchorRaw.dy * newScale);
      _clampImageOffset();
    });
  }

  void _adjustScaleMultiplier(double delta) {
    _setScaleMultiplier(_scaleMultiplier + delta);
  }

  void _handleModeChanged(CropMode mode) {
    setState(() {
      _cropMode = mode;
      _scaleMultiplier = 1.0;
      _cropBoxRect = Rect.zero;
      _draggingFocus = false;
      _draggingFreeCorner = null;
      _referenceCropBoxRect = Rect.zero;
      _freeRect = null;
      if (mode == CropMode.free &&
          _layoutSize.width > 0 &&
          _layoutSize.height > 0) {
        _referenceCropBoxRect = _computeCropBoxRectForMode(
          localW: _layoutSize.width,
          localH: _layoutSize.height,
          mode: CropMode.original,
        );
        _freeRect = _referenceCropBoxRect;
        _cropBoxRect = _referenceCropBoxRect;
      }
    });
  }

  Rect _calculateSourceRect() {
    if (_pixelSize.width <= 0 ||
        _pixelSize.height <= 0 ||
        _cropBoxRect == Rect.zero) {
      return Rect.zero;
    }

    final currentScale = _currentScale();
    final left = ((_cropBoxRect.left - _imageOffset.dx) / currentScale).clamp(
      0.0,
      _pixelSize.width,
    );
    final top = ((_cropBoxRect.top - _imageOffset.dy) / currentScale).clamp(
      0.0,
      _pixelSize.height,
    );
    final right = ((_cropBoxRect.right - _imageOffset.dx) / currentScale).clamp(
      0.0,
      _pixelSize.width,
    );
    final bottom = ((_cropBoxRect.bottom - _imageOffset.dy) / currentScale)
        .clamp(0.0, _pixelSize.height);

    if (right <= left || bottom <= top) {
      return Rect.zero;
    }

    return Rect.fromLTRB(left, top, right, bottom);
  }

  Future<Uint8List?> _renderSliceBytes(Rect sourceRect) async {
    if (sourceRect.width <= 1 || sourceRect.height <= 1) {
      return null;
    }

    final int width = sourceRect.width.round();
    final int height = sourceRect.height.round();
    final bytes = widget.imageBytes ?? (await widget.imageFile!.readAsBytes());
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final destinationRect = Rect.fromLTWH(
      0,
      0,
      width.toDouble(),
      height.toDouble(),
    );
    canvas.drawImageRect(image, sourceRect, destinationRect, Paint());
    final picture = recorder.endRecording();
    final rendered = await picture.toImage(width, height);
    final byteData = await rendered.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _confirmCapture() async {
    final sourceRect = _calculateSourceRect();
    if (sourceRect.width <= 1 || sourceRect.height <= 1) {
      return;
    }

    final rawW = _pixelSize.width;
    final rawH = _pixelSize.height;
    final cropLeft = (sourceRect.left / rawW).clamp(0.0, 1.0);
    final cropTop = (sourceRect.top / rawH).clamp(0.0, 1.0);
    final cropRight = (sourceRect.right / rawW).clamp(0.0, 1.0);
    final cropBottom = (sourceRect.bottom / rawH).clamp(0.0, 1.0);
    final focalX = ((_focusInRawImage.dx - sourceRect.left) / sourceRect.width)
        .clamp(0.0, 1.0);
    final focalY = ((_focusInRawImage.dy - sourceRect.top) / sourceRect.height)
        .clamp(0.0, 1.0);
    final bytes = await _renderSliceBytes(sourceRect);
    if (bytes == null || bytes.isEmpty) {
      return;
    }

    if (widget.persistOnSave) {
      final rawBytes =
          widget.imageBytes ?? await widget.imageFile!.readAsBytes();
      final savedBackground = await ComicBackgroundManager()
          .addBackgroundFromCapturedImage(
            comicId: widget.comicId,
            sourceKey: widget.sourceKey,
            rawImageBytes: rawBytes,
            cropLeft: cropLeft,
            cropTop: cropTop,
            cropRight: cropRight,
            cropBottom: cropBottom,
            focalX: focalX,
            focalY: focalY,
            scale: _scaleMultiplier,
            cachedSliceBytes: bytes,
          );

      if (appdata.settings['eventsEnabled'] != false) {
        EventManager().recordEvent(
          'IMAGE_CAPTURE',
          comicId: widget.comicId,
          comicType: ComicType.fromKey(widget.sourceKey).value,
          metadata: {
            'sourceKey': widget.sourceKey,
            'imagePath': savedBackground.getFilePath(),
            'fileName': savedBackground.fileName,
            'cacheFileName': savedBackground.cacheFileName,
            'cropLeft': savedBackground.cropLeft,
            'cropTop': savedBackground.cropTop,
            'cropRight': savedBackground.cropRight,
            'cropBottom': savedBackground.cropBottom,
            'scale': savedBackground.scale,
            if (widget.title != null && widget.title!.isNotEmpty)
              'title': widget.title,
            if (widget.cover != null && widget.cover!.isNotEmpty)
              'cover': widget.cover,
          },
        );
      }

      if (!mounted) return;
      showToast(
        message: 'Background split captured successfully'.tl,
        context: context,
      );
      Navigator.of(context).pop();
    } else {
      // return the crop/focal via Navigator pop so caller can persist
      if (!mounted) return;
      Navigator.of(context).pop({
        'cropLeft': cropLeft,
        'cropTop': cropTop,
        'cropRight': cropRight,
        'cropBottom': cropBottom,
        'focalX': focalX,
        'focalY': focalY,
        'scale': _scaleMultiplier,
        'cachedSliceBytes': bytes,
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog.fullscreen(
      backgroundColor: Colors.black.withAlpha((0.8 * 255).round()),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back),
                    tooltip: 'Back'.tl,
                  ),
                  Expanded(
                    child: Center(
                      child: Text(
                        'Crop media'.tl,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: _confirmCapture,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    child: Text('Save'.tl),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (_pixelSize.width > 1 &&
                      _pixelSize.height > 1 &&
                      _pixelSize.width.isFinite &&
                      _pixelSize.height.isFinite &&
                      constraints.maxWidth > 0 &&
                      constraints.maxHeight > 0) {
                    final localW = constraints.maxWidth;
                    final localH = constraints.maxHeight;
                    _layoutSize = Size(localW, localH);
                    final safeViewport = _safeViewportRect(localW, localH);
                    final needsReflow =
                        _cropBoxRect == Rect.zero ||
                        _cropBoxRect.left < safeViewport.left ||
                        _cropBoxRect.right > safeViewport.right ||
                        _cropBoxRect.top < safeViewport.top ||
                        _cropBoxRect.bottom > safeViewport.bottom;
                    if (_cropMode == CropMode.free) {
                      if (_freeRect == null ||
                          _freeRect!.width <= 0 ||
                          _freeRect!.height <= 0 ||
                          _freeRect!.left < safeViewport.left ||
                          _freeRect!.right > safeViewport.right ||
                          _freeRect!.top < safeViewport.top ||
                          _freeRect!.bottom > safeViewport.bottom) {
                        _freeRect = _computeCropBoxRectForMode(
                          localW: localW,
                          localH: localH,
                          mode: CropMode.original,
                        );
                      }
                      _cropBoxRect = _freeRect!;
                    } else if (needsReflow) {
                      if (_initialCropRectNorm != null &&
                          _initialFocalNorm != null) {
                        final rawW = _pixelSize.width;
                        final rawH = _pixelSize.height;
                        final norm = _initialCropRectNorm!;
                        final rawLeft = norm.left * rawW;
                        final rawTop = norm.top * rawH;
                        final rawRight = norm.right * rawW;
                        final rawBottom = norm.bottom * rawH;
                        final cropRawW = (rawRight - rawLeft).clamp(1.0, rawW);
                        final cropRawH = (rawBottom - rawTop).clamp(1.0, rawH);
                        final ratio = (cropRawW / cropRawH).isFinite
                            ? (cropRawW / cropRawH)
                            : _targetRatio();
                        // infer crop mode from raw crop aspect ratio
                        if (ratio >= 1.65 && ratio <= 1.90) {
                          _cropMode = CropMode.wide;
                        } else if (ratio >= 0.90 && ratio <= 1.10) {
                          _cropMode = CropMode.square;
                        } else {
                          _cropMode = CropMode.original;
                        }

                        double boxW = safeViewport.width;
                        double boxH = boxW / ratio;
                        if (boxH > safeViewport.height) {
                          boxH = safeViewport.height;
                          boxW = boxH * ratio;
                        }
                        final left =
                            safeViewport.left + (safeViewport.width - boxW) / 2;
                        final top =
                            safeViewport.top + (safeViewport.height - boxH) / 2;
                        _cropBoxRect = Rect.fromLTWH(left, top, boxW, boxH);

                        if (widget.initialScale != null &&
                            widget.initialScale! > 0) {
                          _scaleMultiplier = widget.initialScale!.clamp(
                            1.0,
                            8.0,
                          );
                        } else {
                          final scaleX = _pixelSize.width / cropRawW;
                          final scaleY = _pixelSize.height / cropRawH;
                          _scaleMultiplier = math
                              .max(scaleX, scaleY)
                              .clamp(1.0, 8.0);
                        }
                        final finalScale = _currentScale();

                        _imageOffset =
                            _cropBoxRect.topLeft -
                            Offset(rawLeft * finalScale, rawTop * finalScale);
                        _clampImageOffset();

                        final focalNorm = _initialFocalNorm!;
                        final focusRawX =
                            rawLeft + (rawRight - rawLeft) * focalNorm.dx;
                        final focusRawY =
                            rawTop + (rawBottom - rawTop) * focalNorm.dy;
                        _focusInRawImage = Offset(focusRawX, focusRawY);

                        _initialCropRectNorm = null;
                        _initialFocalNorm = null;
                      } else {
                        _computeCropBoxRect(localW: localW, localH: localH);
                        _resetImageToCropBox();
                      }
                    }
                  }

                  final currentScale = _currentScale();
                  final renderedWidth = _pixelSize.width * currentScale;
                  final renderedHeight = _pixelSize.height * currentScale;
                  final imageRect = Rect.fromLTWH(
                    _imageOffset.dx,
                    _imageOffset.dy,
                    renderedWidth,
                    renderedHeight,
                  );
                  final focusScreen = _focusScreenPoint();

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onPanStart: _handlePanStart,
                          onPanUpdate: _handlePanUpdate,
                          onPanEnd: _handlePanEnd,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Positioned.fromRect(
                        rect: imageRect,
                        child: IgnorePointer(
                          child: widget.imageFile != null
                              ? Image.file(
                                  widget.imageFile!,
                                  fit: BoxFit.fill,
                                  gaplessPlayback: true,
                                )
                              : Image.memory(
                                  widget.imageBytes!,
                                  fit: BoxFit.fill,
                                  gaplessPlayback: true,
                                ),
                        ),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _CaptureMaskPainter(
                              cropBoxRect: _cropBoxRect,
                              borderColor: Theme.of(
                                context,
                              ).colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                      if (_cropMode == CropMode.free)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _CaptureFreeHandlePainter(
                                cropBoxRect: _cropBoxRect,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                        ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _CaptureFocusPainter(
                              cropBoxRect: _cropBoxRect,
                              focusPoint: focusScreen,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 8,
                children: [
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: const Color(0xCC111111),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0x1FFFFFFF)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: CropMode.values.map((mode) {
                        final selected = mode == _cropMode;
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: InkWell(
                            onTap: () => _handleModeChanged(mode),
                            borderRadius: BorderRadius.circular(999),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: selected
                                    ? Theme.of(context).colorScheme.primary
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                mode.label,
                                style: TextStyle(
                                  color: selected
                                      ? Theme.of(context).colorScheme.onPrimary
                                      : Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  Container(
                    constraints: const BoxConstraints(maxWidth: 320),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: const Color(0xCC111111),
                      border: Border.all(color: const Color(0x1FFFFFFF)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          onPressed: () => _adjustScaleMultiplier(-0.1),
                          icon: const Icon(Icons.remove, size: 18),
                          tooltip: 'Zoom out'.tl,
                          splashRadius: 18,
                        ),
                        SizedBox(
                          width: 160,
                          child: Slider(
                            min: 1.0,
                            max: 4.0,
                            value: _scaleMultiplier.clamp(1.0, 4.0),
                            onChanged: _setScaleMultiplier,
                          ),
                        ),
                        IconButton(
                          onPressed: () => _adjustScaleMultiplier(0.1),
                          icon: const Icon(Icons.add, size: 18),
                          tooltip: 'Zoom in'.tl,
                          splashRadius: 18,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CaptureMaskPainter extends CustomPainter {
  const _CaptureMaskPainter({
    required this.cropBoxRect,
    required this.borderColor,
  });

  final Rect cropBoxRect;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final outer = Path()..addRect(Offset.zero & size);
    final hole = Path()..addRect(cropBoxRect);
    final mask = Path.combine(PathOperation.difference, outer, hole);

    canvas.drawPath(
      mask,
      Paint()..color = Colors.black.withAlpha((0.38 * 255).round()),
    );

    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawRect(cropBoxRect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _CaptureMaskPainter oldDelegate) => true;
}

class _CaptureFocusPainter extends CustomPainter {
  const _CaptureFocusPainter({
    required this.cropBoxRect,
    required this.focusPoint,
    required this.color,
  });

  final Rect cropBoxRect;
  final Offset focusPoint;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(
      focusPoint.dx.clamp(cropBoxRect.left, cropBoxRect.right),
      focusPoint.dy.clamp(cropBoxRect.top, cropBoxRect.bottom),
    );

    final ringPaint = Paint()
      ..color = color.withAlpha((0.9 * 255).round())
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    final corePaint = Paint()..color = color;
    final crossPaint = Paint()
      ..color = color.withAlpha((0.85 * 255).round())
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;

    canvas.drawCircle(center, 18, ringPaint);
    canvas.drawCircle(center, 5, corePaint);

    canvas.drawLine(
      Offset(center.dx - 12, center.dy),
      Offset(center.dx + 12, center.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - 12),
      Offset(center.dx, center.dy + 12),
      crossPaint,
    );

    canvas.drawCircle(
      center,
      24,
      Paint()..color = color.withAlpha((0.08 * 255).round()),
    );
  }

  @override
  bool shouldRepaint(covariant _CaptureFocusPainter oldDelegate) => true;
}

class _CaptureFreeHandlePainter extends CustomPainter {
  const _CaptureFreeHandlePainter({
    required this.cropBoxRect,
    required this.color,
  });

  final Rect cropBoxRect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const handleRadius = 6.0;
    final points = [
      cropBoxRect.topLeft,
      cropBoxRect.topRight,
      cropBoxRect.bottomLeft,
      cropBoxRect.bottomRight,
    ];

    for (final point in points) {
      canvas.drawCircle(
        point,
        handleRadius + 4,
        Paint()..color = Colors.white.withAlpha((0.9 * 255).round()),
      );
      canvas.drawCircle(point, handleRadius, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _CaptureFreeHandlePainter oldDelegate) => true;
}
