part of 'reader.dart';

class ComicImage extends StatefulWidget {
  /// Modified from flutter Image
  ComicImage({
    required ImageProvider image,
    super.key,
    double scale = 1.0,
    this.semanticLabel,
    this.excludeFromSemantics = false,
    this.width,
    this.height,
    this.color,
    this.opacity,
    this.colorBlendMode,
    this.fit,
    this.alignment = Alignment.center,
    this.repeat = ImageRepeat.noRepeat,
    this.centerSlice,
    this.matchTextDirection = false,
    this.gaplessPlayback = false,
    this.filterQuality = FilterQuality.medium,
    this.preferCrispDither = false,
    this.isAntiAlias = false,
    Map<String, String>? headers,
    int? cacheWidth,
    int? cacheHeight,
    this.onInit,
    this.onDispose,
    this.cropRect,
    this.rawIndex,
    this.diagContext,
    this.debugOcrPage,
    this.debugOverlayMode,
    this.debugTranslationDocument,
    this.debugTranslationEnabled,
    this.debugTranslationOrientationMode,
    this.debugTranslationLayoutDiagnostics = false,
    this.debugSamplingService,
    this.debugImageKey,
    this.debugSourceKey,
    this.debugCid,
    this.debugEid,
    this.debugOcrSelectChapter,
  }) : image = ResizeImage.resizeIfNeeded(cacheWidth, cacheHeight, image),
       assert(cacheWidth == null || cacheWidth > 0),
       assert(cacheHeight == null || cacheHeight > 0);

  final ImageProvider image;

  final String? semanticLabel;

  final bool excludeFromSemantics;

  final double? width;

  final double? height;

  final bool gaplessPlayback;

  final bool matchTextDirection;

  final Rect? centerSlice;

  final ImageRepeat repeat;

  final AlignmentGeometry alignment;

  final BoxFit? fit;

  final BlendMode? colorBlendMode;

  final FilterQuality filterQuality;

  /// When `true` and the resolved [_imageInfo] is a [LogicalPageImageInfo]
  /// with an active dithering/halftone output ([LogicalPageImageInfo.isEffectiveDithered]),
  /// renders using [FilterQuality.none] to avoid interpolation blur on halftone dots.
  /// Raw fallbacks and non-dithered outputs always keep [filterQuality].
  final bool preferCrispDither;

  final Animation<double>? opacity;

  final Color? color;

  final bool isAntiAlias;

  final void Function(State<ComicImage> state)? onInit;

  final void Function(State<ComicImage> state)? onDispose;

  /// Normalized crop rectangle in `[0, 1] x [0, 1]` coordinates relative to the
  /// decoded image. When `null` (or invalid), the full image is rendered via
  /// [RawImage].
  final Rect? cropRect;

  /// 0-based index into ReaderState.images, used to bind OCR overlays to the
  /// original physical manga page rather than a display screen or crop fragment.
  final int? rawIndex;

  /// Stage A diagnostics context (null unless VENERA_OCR_DIAG build).
  final OcrDiagContext? diagContext;

  @visibleForTesting
  final OcrPage? debugOcrPage;

  @visibleForTesting
  final int? debugOverlayMode;

  /// Used for testing translation document feature.
  @visibleForTesting
  final TranslationDocument? debugTranslationDocument;

  /// Used for testing translation document feature.
  @visibleForTesting
  final bool? debugTranslationEnabled;

  @visibleForTesting
  final TranslationTextOrientationMode? debugTranslationOrientationMode;

  @visibleForTesting
  final bool debugTranslationLayoutDiagnostics;

  @visibleForTesting
  final TranslationSamplingService? debugSamplingService;

  @visibleForTesting
  final String? debugImageKey;

  @visibleForTesting
  final String? debugSourceKey;

  @visibleForTesting
  final String? debugCid;

  @visibleForTesting
  final String? debugEid;

  @visibleForTesting
  final OcrSheetSelectChapter? debugOcrSelectChapter;

  static bool isValidCropRect(Rect rect) {
    if (!rect.left.isFinite ||
        !rect.top.isFinite ||
        !rect.right.isFinite ||
        !rect.bottom.isFinite) {
      return false;
    }
    if (rect.width <= 0 || rect.height <= 0) {
      return false;
    }
    if (rect.left < 0.0 ||
        rect.top < 0.0 ||
        rect.right > 1.0 ||
        rect.bottom > 1.0) {
      return false;
    }
    return true;
  }

  static void clear() => _ComicImageState.clear();

  @override
  State<ComicImage> createState() => _ComicImageState();
}

class _ComicImageState extends State<ComicImage> with WidgetsBindingObserver {
  ImageStream? _imageStream;
  ImageInfo? _imageInfo;
  ImageChunkEvent? _loadingProgress;
  bool _isListeningToStream = false;
  late bool _invertColors;
  int? _frameNumber;
  bool _wasSynchronouslyLoaded = false;
  late DisposableBuildContext<State<ComicImage>> _scrollAwareContext;
  Object? _lastException;
  ImageStreamCompleterHandle? _completerHandle;

  static final Map<int, Size> _cache = {};

  OcrPage? _ocrPage;
  int _ocrLoadVersion = 0;
  ValueNotifier<int>? _ocrContextNotifier;
  ValueNotifier<int>? _ocrLocalResetNotifier;
  TranslationDocument? _translationDocument;
  int _translationLoadVersion = 0;
  Map<String, TranslationRegionStyle> _translationRegionStyles = const {};
  Map<String, Rect> _translationSpatialLimitsNorm = const {};
  bool _isSamplingTranslationStyles = false;
  final OcrSamplingHideTracker _diagSamplingHide = OcrSamplingHideTracker();
  final OcrDiagPaintAggregate _diagPaintAggregate = OcrDiagPaintAggregate();
  String? _diagPageId;
  int _diagHExpandedCount = 0;
  int _diagVCandidateTotal = 0;
  int _diagVExpandedClusterCount = 0;
  int _translationStyleVersion = 0;
  String? _translationSamplingKey;

  static clear() => _cache.clear();

  Future<void> _loadOcrOverlay() async {
    final version = ++_ocrLoadVersion;
    if (!mounted) return;
    if (!App.isInitialized || widget.rawIndex == null) {
      if (_ocrPage != null && mounted) setState(() => _ocrPage = null);
      return;
    }
    final reader = context.findAncestorStateOfType<_ReaderState>();
    if (reader == null) {
      if (_ocrPage != null && mounted) setState(() => _ocrPage = null);
      return;
    }
    final initialOverlayMode = readEffectiveOcrOverlayMode(
      reader.cid,
      reader.type.sourceKey,
    );
    if (!shouldLoadOcrOverlay(
      initialized: App.isInitialized,
      mode: initialOverlayMode,
      rawIndex: widget.rawIndex,
    )) {
      if (_ocrPage != null && mounted) setState(() => _ocrPage = null);
      return;
    }

    final rawIndexAtRequest = widget.rawIndex!;
    final sourceKeyAtRequest = reader.type.sourceKey;
    final cidAtRequest = reader.cid;
    final eidAtRequest = reader.eid;
    final paramHashAtRequest = buildOcrParamHashFromOptions(
      readReaderOcrOptions(cid: cidAtRequest, sourceKey: sourceKeyAtRequest),
    );
    final globalEpochAtRequest = OcrStorage.globalCacheEpoch;
    final chapterEpochAtRequest = OcrStorage.chapterEpochFor(
      sourceKeyAtRequest,
      cidAtRequest,
      eidAtRequest,
    );
    if (OcrStorage.hasPendingClearFor(
      sourceKeyAtRequest,
      cidAtRequest,
      eidAtRequest,
    )) {
      if (_ocrPage != null && mounted) {
        setState(() => _ocrPage = null);
      }
      return;
    }

    await Future<void>.delayed(Duration.zero);
    if (!mounted ||
        version != _ocrLoadVersion ||
        widget.rawIndex != rawIndexAtRequest) {
      return;
    }
    final midReader = context.findAncestorStateOfType<_ReaderState>();
    if (midReader == null ||
        midReader.type.sourceKey != sourceKeyAtRequest ||
        midReader.cid != cidAtRequest ||
        midReader.eid != eidAtRequest) {
      return;
    }
    final midParamHash = buildOcrParamHashFromOptions(
      readReaderOcrOptions(cid: cidAtRequest, sourceKey: sourceKeyAtRequest),
    );
    if (midParamHash != paramHashAtRequest) {
      return;
    }
    if (OcrStorage.globalCacheEpoch != globalEpochAtRequest ||
        OcrStorage.chapterEpochFor(
              sourceKeyAtRequest,
              cidAtRequest,
              eidAtRequest,
            ) !=
            chapterEpochAtRequest ||
        OcrStorage.hasPendingClearFor(
          sourceKeyAtRequest,
          cidAtRequest,
          eidAtRequest,
        )) {
      if (_ocrPage != null && mounted) {
        setState(() => _ocrPage = null);
      }
      return;
    }
    if (readEffectiveOcrOverlayMode(cidAtRequest, sourceKeyAtRequest) == 0) {
      if (_ocrPage != null) setState(() => _ocrPage = null);
      return;
    }

    final selector = widget.debugOcrSelectChapter ?? OcrStorage.selectChapter;
    final selection = await selector(
      sourceKey: sourceKeyAtRequest,
      cid: cidAtRequest,
      eid: eidAtRequest,
      paramHash: paramHashAtRequest,
    );
    if (!mounted ||
        version != _ocrLoadVersion ||
        widget.rawIndex != rawIndexAtRequest) {
      return;
    }
    final currentReader = context.findAncestorStateOfType<_ReaderState>();
    if (currentReader == null ||
        currentReader.type.sourceKey != sourceKeyAtRequest ||
        currentReader.cid != cidAtRequest ||
        currentReader.eid != eidAtRequest) {
      return;
    }
    final currentParamHash = buildOcrParamHashFromOptions(
      readReaderOcrOptions(cid: cidAtRequest, sourceKey: sourceKeyAtRequest),
    );
    if (currentParamHash != paramHashAtRequest) {
      return;
    }
    if (OcrStorage.globalCacheEpoch != globalEpochAtRequest ||
        OcrStorage.chapterEpochFor(
              sourceKeyAtRequest,
              cidAtRequest,
              eidAtRequest,
            ) !=
            chapterEpochAtRequest ||
        OcrStorage.hasPendingClearFor(
          sourceKeyAtRequest,
          cidAtRequest,
          eidAtRequest,
        )) {
      if (_ocrPage != null && mounted) {
        setState(() => _ocrPage = null);
      }
      return;
    }
    final currentMode = readEffectiveOcrOverlayMode(
      cidAtRequest,
      sourceKeyAtRequest,
    );
    if (currentMode == 0) {
      if (_ocrPage != null) setState(() => _ocrPage = null);
      return;
    }
    final page = selection?.document.chapters
        .where((chapter) => chapter.eid == eidAtRequest)
        .expand((chapter) => chapter.pages)
        .cast<OcrPage?>()
        .firstWhere(
          (p) => p?.rawIndex == rawIndexAtRequest,
          orElse: () => null,
        );
    setState(() {
      _ocrPage = page;
    });
  }

  Future<void> _loadTranslationOverlay() async {
    final version = ++_translationLoadVersion;
    if (widget.debugTranslationDocument != null) {
      if (mounted) {
        setState(() {});
      }
      _synchronizeTranslationSampling();
      return;
    }
    if (!mounted || !App.isInitialized || widget.rawIndex == null) {
      if (_translationDocument != null && mounted) {
        setState(() => _translationDocument = null);
      }
      _synchronizeTranslationSampling();
      return;
    }
    final reader = context.findAncestorStateOfType<_ReaderState>();
    if (reader == null) {
      if (_translationDocument != null && mounted) {
        setState(() => _translationDocument = null);
      }
      _synchronizeTranslationSampling();
      return;
    }
    final enabled = readTranslationOverlayEnabled(
      reader.cid,
      reader.type.sourceKey,
    );
    if (!enabled) {
      if (_translationDocument != null && mounted) {
        setState(() => _translationDocument = null);
      }
      _synchronizeTranslationSampling();
      return;
    }
    final sourceKeyAtRequest = reader.type.sourceKey;
    final cidAtRequest = reader.cid;
    final eidAtRequest = reader.eid;
    final ocrOptions = readReaderOcrOptions(
      cid: cidAtRequest,
      sourceKey: sourceKeyAtRequest,
    );
    final configuredParamHash = buildOcrParamHashFromOptions(ocrOptions);
    final selector = widget.debugOcrSelectChapter ?? OcrStorage.selectChapter;
    final selection = await selector(
      sourceKey: sourceKeyAtRequest,
      cid: cidAtRequest,
      eid: eidAtRequest,
      paramHash: configuredParamHash,
    );
    if (!mounted || version != _translationLoadVersion) return;
    final midReader = context.findAncestorStateOfType<_ReaderState>();
    if (midReader == null ||
        midReader.type.sourceKey != sourceKeyAtRequest ||
        midReader.cid != cidAtRequest ||
        midReader.eid != eidAtRequest) {
      return;
    }
    final hasValidSelection =
        selection != null &&
        selection.paramHash.trim().isNotEmpty &&
        selection.document.sourceKey == sourceKeyAtRequest &&
        selection.document.cid == cidAtRequest &&
        selection.document.chapters.any(
          (chapter) => chapter.eid == eidAtRequest,
        );
    final effectiveParamHash = hasValidSelection
        ? selection.paramHash
        : configuredParamHash;
    final document = await TranslationStorage.readDocument(
      sourceKey: sourceKeyAtRequest,
      cid: cidAtRequest,
      eid: eidAtRequest,
      ocrParamHash: effectiveParamHash,
    );
    if (!mounted || version != _translationLoadVersion) return;
    final currentReader = context.findAncestorStateOfType<_ReaderState>();
    if (currentReader == null ||
        currentReader.type.sourceKey != sourceKeyAtRequest ||
        currentReader.cid != cidAtRequest ||
        currentReader.eid != eidAtRequest) {
      return;
    }
    setState(() => _translationDocument = document);
    _synchronizeTranslationSampling();
  }

  bool _translationEnabled() {
    if (widget.debugTranslationEnabled != null) {
      return widget.debugTranslationEnabled!;
    }
    if (!App.isInitialized) return false;
    final reader = context.findAncestorStateOfType<_ReaderState>();
    return reader != null &&
        readTranslationOverlayEnabled(reader.cid, reader.type.sourceKey);
  }

  List<TranslationRegion> _translationRegionsForRawIndex(
    TranslationDocument? document,
  ) {
    final rawIndex = widget.rawIndex;
    if (document == null || rawIndex == null) return const [];
    return document.pages
        .where((page) => page.rawIndex == rawIndex)
        .expand((page) => page.regions)
        .where(
          (region) =>
              region.isTrackADialogueRenderable ||
              region.isTrackBFootnoteRenderable,
        )
        .toList(growable: false);
  }

  List<TranslationRegion> _allTranslationRegionsForRawIndex(
    TranslationDocument? document,
  ) {
    final rawIndex = widget.rawIndex;
    if (document == null || rawIndex == null) return const [];
    return document.pages
        .where((page) => page.rawIndex == rawIndex)
        .expand((page) => page.regions)
        .toList(growable: false);
  }

  String _translationRegionsKey(List<TranslationRegion> regions) {
    final values =
        regions
            .map(
              (region) =>
                  '${region.regionId}:${region.status}:${region.type ?? ''}:'
                  '${region.displayText}:'
                  '${region.bounds.left},${region.bounds.top},'
                  '${region.bounds.right},${region.bounds.bottom}',
            )
            .toList()
          ..sort();
    return values.join('|');
  }

  bool _hasReliableTranslationIdentity() {
    final hasDebugIdentity =
        widget.debugSamplingService != null ||
        widget.debugImageKey != null ||
        widget.debugSourceKey != null ||
        widget.debugCid != null ||
        widget.debugEid != null;
    if (hasDebugIdentity) {
      return widget.debugImageKey != null &&
          widget.debugSourceKey != null &&
          widget.debugCid != null &&
          widget.debugEid != null;
    }
    final rawIndex = widget.rawIndex;
    final reader = context.findAncestorStateOfType<_ReaderState>();
    final images = reader?._images;
    return rawIndex != null &&
        reader != null &&
        images != null &&
        rawIndex >= 0 &&
        rawIndex < images.length;
  }

  // Flush any unflushed paint aggregate under the old page id before
  // clearing per-page diag state, so it never leaks into the next page.
  void _diagFlushAndResetPageState() {
    _diagSamplingHide.reset();
    if (_diagPaintAggregate.paintCount > 0) {
      OcrPerfDiag.recordEvent(
        'reset_snapshot',
        _diagPaintAggregate.snapshot(pageDiagId: _diagPageId),
      );
      OcrPerfDiag.flush();
    }
    _diagPaintAggregate.reset();
    _diagPageId = null;
    _diagHExpandedCount = 0;
    _diagVCandidateTotal = 0;
    _diagVExpandedClusterCount = 0;
  }

  void _resetTranslationSampling({String? key}) {
    if (kVeneraOcrDiag) _diagFlushAndResetPageState();
    _translationStyleVersion++;
    _translationSamplingKey = key;
    if (_translationRegionStyles.isEmpty &&
        _translationSpatialLimitsNorm.isEmpty &&
        !_isSamplingTranslationStyles) {
      return;
    }
    setState(() {
      _translationRegionStyles = const {};
      _translationSpatialLimitsNorm = const {};
      _isSamplingTranslationStyles = false;
    });
  }

  void _synchronizeTranslationSampling() {
    final document = widget.debugTranslationDocument ?? _translationDocument;
    final rawIndex = widget.rawIndex;
    final trackARegions = _translationRegionsForRawIndex(document)
        .where((region) => region.isTrackADialogueRenderable)
        .toList(growable: false);
    final allPageRegions = _allTranslationRegionsForRawIndex(document);
    if (!_translationEnabled() || rawIndex == null || trackARegions.isEmpty) {
      _resetTranslationSampling();
      return;
    }

    if (!_hasReliableTranslationIdentity()) {
      _resetTranslationSampling();
      return;
    }
    String? sourceKey = widget.debugSourceKey;
    String? cid = widget.debugCid;
    String? eid = widget.debugEid;
    String? imageKey = widget.debugImageKey;
    if (sourceKey == null || cid == null || eid == null || imageKey == null) {
      // Keep the Reader's physical-page mapping identical to the OCR path:
      // rawIndex is 0-based and is validated against the original image list.
      final reader = context.findAncestorStateOfType<_ReaderState>();
      final images = reader?._images;
      if (reader != null &&
          images != null &&
          rawIndex >= 0 &&
          rawIndex < images.length) {
        sourceKey = reader.type.sourceKey;
        cid = reader.cid;
        eid = reader.eid;
        imageKey = images[rawIndex];
      }
    }
    if (sourceKey == null || cid == null || eid == null || imageKey == null) {
      _resetTranslationSampling();
      return;
    }

    final ocrPage = _ocrPage;
    final expectedWidth = ocrPage?.rawIndex == rawIndex
        ? ocrPage?.imageWidth
        : null;
    final expectedHeight = ocrPage?.rawIndex == rawIndex
        ? ocrPage?.imageHeight
        : null;
    final key =
        '$sourceKey/$cid/$eid/$rawIndex/$imageKey/'
        '${_translationRegionsKey(trackARegions)}/'
        '${_translationRegionsKey(allPageRegions)}/'
        '$expectedWidth/$expectedHeight';
    if (_translationSamplingKey == key) return;

    _translationStyleVersion++;
    _translationSamplingKey = key;
    final requestVersion = _translationStyleVersion;
    if (kVeneraOcrDiag) {
      _diagFlushAndResetPageState();
      _diagSamplingHide.start(requestVersion);
      _diagPageId = ocrDiagPageId(
        rawIndex: rawIndex,
        fingerprintSource: imageKey,
        ocrWidth: expectedWidth,
        ocrHeight: expectedHeight,
      );
    }
    setState(() {
      _translationRegionStyles = const {};
      _translationSpatialLimitsNorm = const {};
      _isSamplingTranslationStyles = true;
    });
    // Capture this request's page id; _diagPageId may be reassigned or
    // cleared by a newer request before this one completes.
    final reqDiagPageId = _diagPageId;

    final service = widget.debugSamplingService ?? translationSamplingService;
    service
        .samplePageWithExpandLimits(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          rawIndex: rawIndex,
          imageKey: imageKey,
          regions: trackARegions,
          obstacleRegions: allPageRegions,
          expectedWidth: expectedWidth,
          expectedHeight: expectedHeight,
        )
        .then(
          (result) {
            if (kVeneraOcrDiag &&
                mounted &&
                requestVersion == _translationStyleVersion) {
              final vCounts = ocrDiagCountVCandidates([
                if (result != null)
                  for (final c in result.expandLimitCandidates.values)
                    [
                      for (final v in c.vertical)
                        v.result.status.name == 'expanded',
                    ],
              ]);
              _diagVCandidateTotal = vCounts.total;
              _diagVExpandedClusterCount = vCounts.expandedClusters;
              _diagHExpandedCount = result == null
                  ? 0
                  : result.expandLimits.keys
                        .where(result.isExpandedLimit)
                        .length;
              OcrPerfDiag.recordEvent('sampling_hide', {
                'pageDiagId': reqDiagPageId ?? 'na',
                'samplingHideUs': _diagSamplingHide.finish(requestVersion),
                'hExpandedCount': _diagHExpandedCount,
                'vCandidateTotal': _diagVCandidateTotal,
                'vExpandedClusterCount': _diagVExpandedClusterCount,
                'vConsumedCount': 0,
              });
              OcrPerfDiag.flush();
            }
            if (!mounted || requestVersion != _translationStyleVersion) return;
            final spatialLimits = <String, Rect>{
              if (result != null)
                for (final entry in result.expandLimits.entries)
                  if (result.isExpandedLimit(entry.key))
                    entry.key: entry.value.limitRectNorm,
            };
            setState(() {
              _translationRegionStyles = result == null || result.styles.isEmpty
                  ? const {}
                  : result.styles;
              _translationSpatialLimitsNorm = spatialLimits.isEmpty
                  ? const {}
                  : Map<String, Rect>.unmodifiable(spatialLimits);
              _isSamplingTranslationStyles = false;
            });
          },
          onError: (_, __) {
            if (kVeneraOcrDiag) {
              OcrPerfDiag.recordEvent('sampling_hide', {
                'pageDiagId': reqDiagPageId ?? 'na',
                'samplingHideUs': _diagSamplingHide.finish(requestVersion),
                'error': true,
                'stale': !mounted || requestVersion != _translationStyleVersion,
              });
              OcrPerfDiag.flush();
            }
            if (!mounted || requestVersion != _translationStyleVersion) return;
            setState(() {
              _translationRegionStyles = const {};
              _translationSpatialLimitsNorm = const {};
              _isSamplingTranslationStyles = false;
            });
          },
        );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollAwareContext = DisposableBuildContext<State<ComicImage>>(this);
    widget.onInit?.call(this);
    ocrOverlayChangedNotifier.addListener(_handleOcrModeChanged);
    translationOverlayChangedNotifier.addListener(_handleTranslationChanged);
    translationLayoutDiagnosticsChangedNotifier.addListener(
      _handleTranslationLayoutDiagnosticsChanged,
    );
    _loadOcrOverlay();
    _loadTranslationOverlay();
  }

  @override
  void dispose() {
    if (kVeneraOcrDiag) {
      // Plain-value snapshot only; no Widget/State/context access after.
      final snapshot = <String, Object?>{
        ..._diagPaintAggregate.snapshot(pageDiagId: _diagPageId),
        'rawIndex': widget.rawIndex,
      };
      _diagPaintAggregate.reset();
      _diagSamplingHide.reset();
      OcrPerfDiag.recordEvent('dispose_snapshot', snapshot);
      OcrPerfDiag.flush();
    }
    assert(_imageStream != null);
    WidgetsBinding.instance.removeObserver(this);
    _ocrLoadVersion++;
    _ocrContextNotifier?.removeListener(_handleOcrContextChanged);
    _ocrContextNotifier = null;
    _ocrLocalResetNotifier?.removeListener(_handleOcrLocalReset);
    _ocrLocalResetNotifier = null;
    ocrOverlayChangedNotifier.removeListener(_handleOcrModeChanged);
    translationOverlayChangedNotifier.removeListener(_handleTranslationChanged);
    translationLayoutDiagnosticsChangedNotifier.removeListener(
      _handleTranslationLayoutDiagnosticsChanged,
    );
    _translationLoadVersion++;
    _translationStyleVersion++;
    _stopListeningToStream();
    _completerHandle?.dispose();
    _scrollAwareContext.dispose();
    _replaceImage(info: null);
    widget.onDispose?.call(this);
    super.dispose();
  }

  void _syncOcrContextSubscription() {
    final readerState = context.findAncestorStateOfType<_ReaderState>();
    final nextNotifier = readerState?.ocrContextChangedNotifier;
    if (!identical(_ocrContextNotifier, nextNotifier)) {
      _ocrContextNotifier?.removeListener(_handleOcrContextChanged);
      _ocrContextNotifier = nextNotifier;
      _ocrContextNotifier?.addListener(_handleOcrContextChanged);
    }
    final nextLocalResetNotifier = readerState?.ocrLocalOverlayResetNotifier;
    if (!identical(_ocrLocalResetNotifier, nextLocalResetNotifier)) {
      _ocrLocalResetNotifier?.removeListener(_handleOcrLocalReset);
      _ocrLocalResetNotifier = nextLocalResetNotifier;
      _ocrLocalResetNotifier?.addListener(_handleOcrLocalReset);
    }
  }

  @override
  void didChangeDependencies() {
    _syncOcrContextSubscription();
    _updateInvertColors();
    _resolveImage();

    if (TickerMode.of(context)) {
      _listenToStream();
    } else {
      _stopListeningToStream(keepStreamAlive: true);
    }

    super.didChangeDependencies();
  }

  @override
  void didUpdateWidget(ComicImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.image != oldWidget.image) {
      _resolveImage();
    } else if (widget.cropRect != oldWidget.cropRect) {
      // Re-run LayoutBuilder sizing for a changed source rectangle. This is
      // presentation-only and does not reload or re-analyze the image.
      setState(() {});
    }
    if (widget.rawIndex != oldWidget.rawIndex) {
      _ocrPage = null;
      _loadOcrOverlay();
    } else if (widget.cropRect != oldWidget.cropRect ||
        widget.image != oldWidget.image ||
        widget.debugOcrSelectChapter != oldWidget.debugOcrSelectChapter ||
        widget.debugOverlayMode != oldWidget.debugOverlayMode) {
      _loadOcrOverlay();
    }
    if (!identical(
          widget.debugTranslationDocument,
          oldWidget.debugTranslationDocument,
        ) ||
        widget.debugTranslationEnabled != oldWidget.debugTranslationEnabled) {
      _loadTranslationOverlay();
    } else if (widget.rawIndex != oldWidget.rawIndex ||
        widget.image != oldWidget.image ||
        widget.debugImageKey != oldWidget.debugImageKey ||
        widget.debugSourceKey != oldWidget.debugSourceKey ||
        widget.debugCid != oldWidget.debugCid ||
        widget.debugEid != oldWidget.debugEid ||
        widget.debugSamplingService != oldWidget.debugSamplingService) {
      _synchronizeTranslationSampling();
    }
  }

  @override
  void didChangeAccessibilityFeatures() {
    super.didChangeAccessibilityFeatures();
    setState(() {
      _updateInvertColors();
    });
  }

  @override
  void reassemble() {
    _resolveImage(); // in case the image cache was flushed
    super.reassemble();
  }

  bool containsPoint(Offset point) {
    if (!mounted) {
      return false;
    }
    var renderBox = context.findRenderObject() as RenderBox;
    var localPoint = renderBox.globalToLocal(point);
    return renderBox.paintBounds.contains(localPoint);
  }

  void _updateInvertColors() {
    _invertColors =
        MediaQuery.maybeInvertColorsOf(context) ??
        SemanticsBinding.instance.accessibilityFeatures.invertColors;
  }

  void _resolveImage() {
    final ScrollAwareImageProvider provider = ScrollAwareImageProvider<Object>(
      context: _scrollAwareContext,
      imageProvider: widget.image,
    );
    final ImageStream newStream = provider.resolve(
      createLocalImageConfiguration(
        context,
        size: widget.width != null && widget.height != null
            ? Size(widget.width!, widget.height!)
            : null,
      ),
    );
    _updateSourceStream(newStream);
  }

  ImageStreamListener? _imageStreamListener;

  ImageStreamListener _getListener({bool recreateListener = false}) {
    if (_imageStreamListener == null || recreateListener) {
      _lastException = null;
      _imageStreamListener = ImageStreamListener(
        _handleImageFrame,
        onChunk: _handleImageChunk,
        onError: (Object error, StackTrace? stackTrace) {
          setState(() {
            _lastException = error;
          });
        },
      );
    }
    return _imageStreamListener!;
  }

  void _handleImageFrame(ImageInfo imageInfo, bool synchronousCall) {
    setState(() {
      _replaceImage(info: imageInfo);
      _loadingProgress = null;
      _lastException = null;
      _frameNumber = _frameNumber == null ? 0 : _frameNumber! + 1;
      _wasSynchronouslyLoaded = _wasSynchronouslyLoaded | synchronousCall;
    });
  }

  void _handleImageChunk(ImageChunkEvent event) {
    setState(() {
      _loadingProgress = event;
      _lastException = null;
    });
  }

  void _replaceImage({required ImageInfo? info}) {
    final ImageInfo? oldImageInfo = _imageInfo;
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => oldImageInfo?.dispose(),
    );
    _imageInfo = info;
  }

  // Updates _imageStream to newStream, and moves the stream listener
  // registration from the old stream to the new stream (if a listener was
  // registered).
  void _updateSourceStream(ImageStream newStream) {
    if (_imageStream?.key == newStream.key) {
      return;
    }

    if (_isListeningToStream) {
      _imageStream!.removeListener(_getListener());
    }

    if (!widget.gaplessPlayback) {
      setState(() {
        _replaceImage(info: null);
      });
    }

    setState(() {
      _loadingProgress = null;
      _frameNumber = null;
      _wasSynchronouslyLoaded = false;
    });

    _imageStream = newStream;
    if (_isListeningToStream) {
      _imageStream!.addListener(_getListener());
    }
  }

  void _listenToStream() {
    if (_isListeningToStream) {
      return;
    }

    _imageStream!.addListener(_getListener());
    _completerHandle?.dispose();
    _completerHandle = null;

    _isListeningToStream = true;
  }

  /// Stops listening to the image stream, if this state object has attached a
  /// listener.
  ///
  /// If the listener from this state is the last listener on the stream, the
  /// stream will be disposed. To keep the stream alive, set `keepStreamAlive`
  /// to true, which create [ImageStreamCompleterHandle] to keep the completer
  /// alive and is compatible with the [TickerMode] being off.
  void _stopListeningToStream({bool keepStreamAlive = false}) {
    if (!_isListeningToStream) {
      return;
    }

    if (keepStreamAlive &&
        _completerHandle == null &&
        _imageStream?.completer != null) {
      _completerHandle = _imageStream!.completer!.keepAlive();
    }

    _imageStream!.removeListener(_getListener());
    _isListeningToStream = false;
  }

  void _handleOcrModeChanged() {
    if (!mounted) return;
    _loadOcrOverlay();
  }

  void _handleOcrContextChanged() {
    if (!mounted) return;
    _loadOcrOverlay();
    _loadTranslationOverlay();
  }

  void _handleOcrLocalReset() {
    if (!mounted) return;
    _ocrLoadVersion++;
    _translationLoadVersion++;
    if (_ocrPage != null || _translationDocument != null) {
      setState(() {
        _ocrPage = null;
        _translationDocument = null;
      });
      _synchronizeTranslationSampling();
    }
  }

  void _handleTranslationChanged() {
    if (!mounted) return;
    _loadTranslationOverlay();
  }

  void _handleTranslationLayoutDiagnosticsChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final translationDocument =
        widget.debugTranslationDocument ?? _translationDocument;
    final translationRegions = <TranslationRegion>[];
    if (translationDocument != null && widget.rawIndex != null) {
      for (final page in translationDocument.pages) {
        if (page.rawIndex == widget.rawIndex) {
          translationRegions.addAll(page.regions);
        }
      }
    }

    if (_lastException != null) {
      // display error and retry button on screen
      return SizedBox(
        height: widget.height == null ? 300 : null,
        width: widget.width == null ? 300 : null,
        child: Center(
          child: SizedBox(
            height: 300,
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: Text(_lastException.toString(), maxLines: 3),
                  ),
                ),
                const SizedBox(height: 4),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Listener(
                    onPointerDown: (details) {
                      GlobalState.find<_ReaderGestureDetectorState>()
                          .ignoreNextTap();
                      setState(() {
                        _loadingProgress = null;
                        _lastException = null;
                      });
                      _resolveImage();
                    },
                    child: SizedBox(
                      width: 84,
                      height: 36,
                      child: Center(
                        child: Text(
                          "Retry".tl,
                          style: TextStyle(color: Colors.blue),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constrains) {
        var width = widget.width;
        var height = widget.height;

        if (_imageInfo != null) {
          // Record the height and the width of the image
          _cache[widget.image.hashCode] = Size(
            _imageInfo!.image.width.toDouble(),
            _imageInfo!.image.height.toDouble(),
          );
        }

        final bool alreadyCroppedByEngine =
            _imageInfo is LogicalPageImageInfo &&
            (_imageInfo as LogicalPageImageInfo).isCropped;
        final Rect? effectiveCropRect =
            !alreadyCroppedByEngine &&
                widget.cropRect != null &&
                ComicImage.isValidCropRect(widget.cropRect!)
            ? widget.cropRect
            : null;

        Size? cacheSize = _cache[widget.image.hashCode];
        if (cacheSize != null) {
          final double effectiveWidth = effectiveCropRect != null
              ? cacheSize.width * effectiveCropRect.width
              : cacheSize.width;
          final double effectiveHeight = effectiveCropRect != null
              ? cacheSize.height * effectiveCropRect.height
              : cacheSize.height;
          if (width == double.infinity) {
            width = constrains.maxWidth;
            height = width * effectiveHeight / effectiveWidth;
          } else if (height == double.infinity) {
            height = constrains.maxHeight;
            width = height * effectiveWidth / effectiveHeight;
          }
        } else {
          if (width == double.infinity) {
            width = constrains.maxWidth;
            height = 300;
          } else if (height == double.infinity) {
            height = constrains.maxHeight;
            width = 300;
          }
        }

        if (_imageInfo != null) {
          final bool isActualDithered =
              _imageInfo is LogicalPageImageInfo &&
              (_imageInfo! as LogicalPageImageInfo).isEffectiveDithered;
          final FilterQuality effectiveFilterQuality =
              (widget.preferCrispDither && isActualDithered)
              ? FilterQuality.none
              : widget.filterQuality;
          // build image
          Widget result;
          if (effectiveCropRect == null) {
            result = RawImage(
              // Do not clone the image, because RawImage is a stateless wrapper.
              // The image will be disposed by this state object when it is not needed
              // anymore, such as when it is unmounted or when the image stream pushes
              // a new image.
              image: _imageInfo?.image,
              debugImageLabel: _imageInfo?.debugLabel,
              width: width,
              height: height,
              scale: _imageInfo?.scale ?? 1.0,
              color: widget.color,
              opacity: widget.opacity,
              colorBlendMode: widget.colorBlendMode,
              fit: widget.fit,
              alignment: widget.alignment,
              repeat: widget.repeat,
              centerSlice: widget.centerSlice,
              matchTextDirection: widget.matchTextDirection,
              invertColors: _invertColors,
              isAntiAlias: widget.isAntiAlias,
              filterQuality: effectiveFilterQuality,
            );
          } else {
            final double scale = _imageInfo!.scale;
            final Size naturalSize = Size(
              (_imageInfo!.image.width * effectiveCropRect.width) / scale,
              (_imageInfo!.image.height * effectiveCropRect.height) / scale,
            );
            final Size paintSize;
            if (width != null && height != null) {
              paintSize = Size(width, height);
            } else if (width != null) {
              paintSize = Size(
                width,
                width * naturalSize.height / naturalSize.width,
              );
            } else if (height != null) {
              paintSize = Size(
                height * naturalSize.width / naturalSize.height,
                height,
              );
            } else {
              final Size maxSize = Size(
                constrains.hasBoundedWidth
                    ? constrains.maxWidth
                    : naturalSize.width,
                constrains.hasBoundedHeight
                    ? constrains.maxHeight
                    : naturalSize.height,
              );
              paintSize = applyBoxFit(
                widget.fit ?? BoxFit.scaleDown,
                naturalSize,
                maxSize,
              ).destination;
            }
            result = CustomPaint(
              size: paintSize,
              painter: _CroppedComicImagePainter(
                imageInfo: _imageInfo!,
                cropRect: effectiveCropRect,
                fit: widget.fit,
                alignment: widget.alignment,
                textDirection: widget.matchTextDirection
                    ? Directionality.maybeOf(context)
                    : null,
                color: widget.color,
                opacity: widget.opacity,
                colorBlendMode: widget.colorBlendMode,
                filterQuality: effectiveFilterQuality,
                isAntiAlias: widget.isAntiAlias,
                invertColors: _invertColors,
              ),
            );
          }

          if (!widget.excludeFromSemantics) {
            result = Semantics(
              container: widget.semanticLabel != null,
              image: true,
              label: widget.semanticLabel ?? '',
              child: result,
            );
          }
          result = SizedBox(
            width: width,
            height: height,
            child: Center(child: result),
          );

          var translationEnabled = false;
          if (translationRegions.isNotEmpty) {
            if (widget.debugTranslationEnabled != null) {
              translationEnabled = widget.debugTranslationEnabled!;
            } else if (App.isInitialized) {
              final reader = context.findAncestorStateOfType<_ReaderState>();
              if (reader != null) {
                translationEnabled = readTranslationOverlayEnabled(
                  reader.cid,
                  reader.type.sourceKey,
                );
              }
            }
          }
          final shouldRenderTranslationOverlay =
              translationEnabled &&
              !_isSamplingTranslationStyles &&
              shouldDrawTranslationOverlay(
                enabled: true,
                regions: translationRegions,
              );

          Widget? ocrOverlay;
          if (widget.rawIndex != null || widget.debugOcrPage != null) {
            final readerState = App.isInitialized
                ? context.findAncestorStateOfType<_ReaderState>()
                : null;
            final overlayMode =
                widget.debugOverlayMode ??
                ((widget.rawIndex != null && readerState != null)
                    ? readEffectiveOcrOverlayMode(
                        readerState.cid,
                        readerState.type.sourceKey,
                      )
                    : 0);
            if (overlayMode > 0 && (widget.debugOcrPage ?? _ocrPage) != null) {
              final naturalSize = alreadyCroppedByEngine
                  ? Size(
                      _imageInfo!.image.width.toDouble(),
                      _imageInfo!.image.height.toDouble(),
                    )
                  : effectiveCropRect == null
                  ? (cacheSize ??
                        Size(
                          _imageInfo!.image.width.toDouble(),
                          _imageInfo!.image.height.toDouble(),
                        ))
                  : Size(
                      cacheSize!.width * effectiveCropRect.width,
                      cacheSize.height * effectiveCropRect.height,
                    );
              final outputSize = Size(
                width ?? constrains.maxWidth,
                height ?? constrains.maxHeight,
              );
              ocrOverlay = IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: OcrOverlayPainter(
                      page: (widget.debugOcrPage ?? _ocrPage)!,
                      naturalSize: naturalSize,
                      outputSize: outputSize,
                      fit: widget.fit ?? BoxFit.contain,
                      cropRect:
                          (widget.cropRect != null &&
                              ComicImage.isValidCropRect(widget.cropRect!))
                          ? widget.cropRect
                          : null,
                      fillBackground:
                          overlayMode == 2 && !shouldRenderTranslationOverlay,
                      alignment: widget.alignment,
                    ),
                  ),
                ),
              );
            }
          }

          Widget? translationOverlay;
          if (shouldRenderTranslationOverlay) {
            final naturalSize = alreadyCroppedByEngine
                ? Size(
                    _imageInfo!.image.width.toDouble(),
                    _imageInfo!.image.height.toDouble(),
                  )
                : effectiveCropRect == null
                ? (cacheSize ??
                      Size(
                        _imageInfo!.image.width.toDouble(),
                        _imageInfo!.image.height.toDouble(),
                      ))
                : Size(
                    cacheSize!.width * effectiveCropRect.width,
                    cacheSize.height * effectiveCropRect.height,
                  );
            final outputSize = Size(
              width ?? constrains.maxWidth,
              height ?? constrains.maxHeight,
            );
            final cropRect =
                (widget.cropRect != null &&
                    ComicImage.isValidCropRect(widget.cropRect!))
                ? widget.cropRect
                : null;
            final readerState = App.isInitialized
                ? context.findAncestorStateOfType<_ReaderState>()
                : null;
            final textOrientationMode =
                widget.debugTranslationOrientationMode ??
                (readerState != null
                    ? readTranslationTextOrientationMode(
                        readerState.cid,
                        readerState.type.sourceKey,
                      )
                    : TranslationTextOrientationMode.auto);
            final diagnosticOcrOverlayMode =
                widget.debugOverlayMode ??
                (widget.rawIndex != null && readerState != null
                    ? readEffectiveOcrOverlayMode(
                        readerState.cid,
                        readerState.type.sourceKey,
                      )
                    : 0);
            translationOverlay = IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: TranslationOverlayPainter(
                    regions: translationRegions,
                    naturalSize: naturalSize,
                    outputSize: outputSize,
                    fit: widget.fit ?? BoxFit.contain,
                    cropRect: cropRect,
                    alignment: widget.alignment,
                    isDark: Theme.of(context).brightness == Brightness.dark,
                    regionStyles: _translationRegionStyles,
                    spatialLimitsNorm: _translationSpatialLimitsNorm,
                    textOrientationMode: textOrientationMode,
                    showTranslationCoverageRegions:
                        readShowTranslationCoverageRegions(),
                    debugLayoutDiagnostics:
                        widget.debugTranslationLayoutDiagnostics,
                    drawDiagnosticOcrBounds: diagnosticOcrOverlayMode == 0,
                    diagPageId: kVeneraOcrDiag ? _diagPageId : null,
                    diagPaintCallback: kVeneraOcrDiag
                        ? (clusterUs, footnoteUs, footnoteCalls) {
                            if (_diagPaintAggregate.add(
                              clusterLayoutUs: clusterUs,
                              footnoteLayoutUs: footnoteUs,
                              footnoteLayoutCalls: footnoteCalls,
                            )) {
                              OcrPerfDiag.recordEvent(
                                'paint_aggregate',
                                _diagPaintAggregate.snapshot(
                                  pageDiagId: _diagPageId,
                                ),
                              );
                              _diagPaintAggregate.reset();
                              OcrPerfDiag.flush();
                            }
                          }
                        : null,
                    diagFields: kVeneraOcrDiag
                        ? <String, Object?>{
                            'pageDiagId': _diagPageId ?? 'na',
                            'rawIndex': widget.rawIndex,
                            'ocrImageWidth': _ocrPage?.imageWidth,
                            'ocrImageHeight': _ocrPage?.imageHeight,
                            'dimensionMismatch': _ocrPage?.dimensionMismatch,
                            'ocrFlutterDecodedWidth':
                                _ocrPage?.flutterDecodedWidth,
                            'ocrFlutterDecodedHeight':
                                _ocrPage?.flutterDecodedHeight,
                            'displayDecodedWidth': _imageInfo?.image.width,
                            'displayDecodedHeight': _imageInfo?.image.height,
                            'isLogicalPageImageInfo':
                                _imageInfo is LogicalPageImageInfo,
                            'resultWidth': _imageInfo is LogicalPageImageInfo
                                ? (_imageInfo as LogicalPageImageInfo)
                                      .result
                                      ?.width
                                : null,
                            'resultHeight': _imageInfo is LogicalPageImageInfo
                                ? (_imageInfo as LogicalPageImageInfo)
                                      .result
                                      ?.height
                                : null,
                            'isCropped': alreadyCroppedByEngine,
                            'orientationOverride':
                                widget.diagContext?.orientationOverride ?? 'na',
                            'imagesPerPage': widget.diagContext?.imagesPerPage,
                            'isSplit': widget.diagContext?.isSplit,
                            'pageImagesLength':
                                widget.diagContext?.pageImagesLength,
                            'photoScale': widget.diagContext?.photoScale,
                            'photoPositionX':
                                widget.diagContext?.photoPositionX,
                            'photoPositionY':
                                widget.diagContext?.photoPositionY,
                            'childWidth': widget.diagContext?.childWidth,
                            'childHeight': widget.diagContext?.childHeight,
                            'basePositionX': widget.diagContext?.basePositionX,
                            'basePositionY': widget.diagContext?.basePositionY,
                            'viewportWidth': widget.diagContext?.viewportWidth,
                            'viewportHeight':
                                widget.diagContext?.viewportHeight,
                            'hExpandedCount': _diagHExpandedCount,
                            'vCandidateTotal': _diagVCandidateTotal,
                            'vExpandedClusterCount': _diagVExpandedClusterCount,
                            'vConsumedCount': 0,
                          }
                        : null,
                  ),
                ),
              ),
            );
          }
          if (translationOverlay != null || ocrOverlay != null) {
            result = Stack(
              fit: StackFit.passthrough,
              children: [
                result,
                if (translationOverlay != null)
                  Positioned.fill(child: translationOverlay),
                if (ocrOverlay != null) Positioned.fill(child: ocrOverlay),
              ],
            );
          }
          return result;
        } else {
          // build progress
          return SizedBox(
            width: width,
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Single progress indicator: the carousel owns it
                // (determinate when byte progress is known).
                ThemeLoadingCarousel(
                  fullscreen: true,
                  progressValue:
                      (_loadingProgress != null &&
                          _loadingProgress!.expectedTotalBytes != null &&
                          _loadingProgress!.expectedTotalBytes! != 0)
                      ? _loadingProgress!.cumulativeBytesLoaded /
                            _loadingProgress!.expectedTotalBytes!
                      : null,
                ),
              ],
            ),
          );
        }
      },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder description) {
    super.debugFillProperties(description);
    description.add(DiagnosticsProperty<ImageStream>('stream', _imageStream));
    description.add(DiagnosticsProperty<ImageInfo>('pixels', _imageInfo));
    description.add(
      DiagnosticsProperty<ImageChunkEvent>('loadingProgress', _loadingProgress),
    );
    description.add(DiagnosticsProperty<int>('frameNumber', _frameNumber));
    description.add(
      DiagnosticsProperty<bool>(
        'wasSynchronouslyLoaded',
        _wasSynchronouslyLoaded,
      ),
    );
  }
}

class _CroppedComicImagePainter extends CustomPainter {
  _CroppedComicImagePainter({
    required this.imageInfo,
    required this.cropRect,
    required this.fit,
    required this.alignment,
    required this.textDirection,
    required this.color,
    required this.opacity,
    required this.colorBlendMode,
    required this.filterQuality,
    required this.isAntiAlias,
    required this.invertColors,
  }) : super(repaint: opacity);

  final ImageInfo imageInfo;
  final Rect cropRect;
  final BoxFit? fit;
  final AlignmentGeometry alignment;
  final TextDirection? textDirection;
  final Color? color;
  final Animation<double>? opacity;
  final BlendMode? colorBlendMode;
  final FilterQuality filterQuality;
  final bool isAntiAlias;
  final bool invertColors;

  static Rect computeSourceRect(ui.Image image, Rect cropRect) {
    final double imgW = image.width.toDouble();
    final double imgH = image.height.toDouble();
    if (imgW <= 0 || imgH <= 0) {
      return Rect.zero;
    }
    final double left = (cropRect.left * imgW).clamp(0.0, imgW);
    final double top = (cropRect.top * imgH).clamp(0.0, imgH);
    final double right = (cropRect.right * imgW).clamp(left, imgW);
    final double bottom = (cropRect.bottom * imgH).clamp(top, imgH);
    return Rect.fromLTRB(left, top, right, bottom);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || !ComicImage.isValidCropRect(cropRect)) {
      return;
    }
    final ui.Image image = imageInfo.image;
    final Rect srcRect = computeSourceRect(image, cropRect);
    if (srcRect.isEmpty) {
      return;
    }

    final double scale = imageInfo.scale <= 0 ? 1.0 : imageInfo.scale;
    final Size srcLogicalSize = Size(
      srcRect.width / scale,
      srcRect.height / scale,
    );
    final FittedSizes fittedSizes = applyBoxFit(
      fit ?? BoxFit.scaleDown,
      srcLogicalSize,
      size,
    );
    final Alignment resolvedAlignment = alignment.resolve(textDirection);
    final Rect outputSubrect = resolvedAlignment.inscribe(
      fittedSizes.destination,
      Offset.zero & size,
    );
    final Rect inputSubrect = resolvedAlignment.inscribe(
      fittedSizes.source * scale,
      srcRect,
    );

    final Paint paint = Paint()
      ..isAntiAlias = isAntiAlias
      ..filterQuality = filterQuality;
    if (color != null) {
      paint.colorFilter = ColorFilter.mode(
        color!,
        colorBlendMode ?? BlendMode.srcIn,
      );
    }
    if (opacity != null) {
      paint.color = Color.fromRGBO(
        255,
        255,
        255,
        opacity!.value.clamp(0.0, 1.0),
      );
    }
    if (invertColors) {
      paint.invertColors = true;
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawImageRect(image, inputSubrect, outputSubrect, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CroppedComicImagePainter oldDelegate) {
    return imageInfo != oldDelegate.imageInfo ||
        cropRect != oldDelegate.cropRect ||
        fit != oldDelegate.fit ||
        alignment != oldDelegate.alignment ||
        textDirection != oldDelegate.textDirection ||
        color != oldDelegate.color ||
        opacity != oldDelegate.opacity ||
        colorBlendMode != oldDelegate.colorBlendMode ||
        filterQuality != oldDelegate.filterQuality ||
        isAntiAlias != oldDelegate.isAntiAlias ||
        invertColors != oldDelegate.invertColors;
  }
}

TextPainter _buildVerticalClusterGlyphPainter({
  required String glyph,
  required double fontSize,
  required Color color,
  required double strokeWidth,
  required bool isStroke,
}) {
  final style = isStroke
      ? TextStyle(
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..strokeWidth = strokeWidth
            ..color = color,
          fontSize: fontSize,
          height: 1.0,
        )
      : TextStyle(color: color, fontSize: fontSize, height: 1.0);
  return TextPainter(
    text: TextSpan(text: glyph, style: style),
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
    maxLines: 1,
  )..layout();
}

class TranslationOverlayPainter extends CustomPainter {
  const TranslationOverlayPainter({
    required this.regions,
    required this.naturalSize,
    required this.outputSize,
    required this.fit,
    required this.cropRect,
    required this.alignment,
    required this.isDark,
    this.regionStyles = const {},
    this.spatialLimitsNorm = const {},
    this.erasurePadding = kTranslationErasureDefaultPaddingPx,
    this.clusterPadding = kTranslationClusterBoxPaddingPx,
    this.minFontSize = 10,
    this.maxFontSize = 18,
    this.forceHorizontal = false,
    this.textOrientationMode,
    this.bubbleBoundaryInputs =
        const <String, TranslationBubbleBoundaryInput>{},
    this.enableTextStroke = true,
    this.showTranslationCoverageRegions = false,
    this.debugLayoutDiagnostics = false,
    this.drawDiagnosticOcrBounds = true,
    this.diagFields,
    this.diagPageId,
    this.diagPaintCallback,
  });

  final List<TranslationRegion> regions;
  final Size naturalSize;
  final Size outputSize;
  final BoxFit fit;
  final Rect? cropRect;
  final AlignmentGeometry alignment;
  final bool isDark;
  final Map<String, TranslationRegionStyle> regionStyles;
  final Map<String, Rect> spatialLimitsNorm;
  final double erasurePadding;
  final double clusterPadding;
  final double minFontSize;
  final double maxFontSize;
  final bool forceHorizontal;
  final TranslationTextOrientationMode? textOrientationMode;
  final Map<String, TranslationBubbleBoundaryInput> bubbleBoundaryInputs;
  final bool enableTextStroke;
  final bool showTranslationCoverageRegions;
  final bool debugLayoutDiagnostics;
  final bool drawDiagnosticOcrBounds;

  /// Stage A plain-value diagnostics (null unless VENERA_OCR_DIAG build).
  final Map<String, Object?>? diagFields;

  /// Page correlation id for layout records (null unless diag build and
  /// sampling established one; records then output pageDiagId=na).
  final String? diagPageId;

  /// Reports per-paint layout timings to the owning ComicImage state,
  /// which aggregates per page instance. Null unless diag build.
  final void Function(
    int clusterLayoutUs,
    int footnoteLayoutUs,
    int footnoteLayoutCalls,
  )?
  diagPaintCallback;

  static final Set<String> _diagCoordSignatures = <String>{};

  @override
  void paint(Canvas canvas, Size size) {
    final alignment = this.alignment.resolve(TextDirection.ltr);
    final dest = computeOcrDestRect(
      naturalSize: naturalSize,
      outputSize: size,
      fit: fit,
      alignment: alignment,
    );
    final cropWidthFactor = (cropRect != null && cropRect!.width > 0)
        ? cropRect!.width
        : 1.0;
    final cropHeightFactor = (cropRect != null && cropRect!.height > 0)
        ? cropRect!.height
        : 1.0;
    final fullPageWidth = naturalSize.width / cropWidthFactor;
    final fullPageHeight = naturalSize.height / cropHeightFactor;
    final pageAspectRatio = (fullPageWidth > 0 && fullPageHeight > 0)
        ? fullPageWidth / fullPageHeight
        : 1.0;
    final diagPaintSw = kVeneraOcrDiag ? (Stopwatch()..start()) : null;
    final layout = computeTranslationClusterLayouts(
      regions: regions,
      destRect: dest,
      cropRect: cropRect,
      pageAspectRatio: pageAspectRatio,
      forceHorizontal: forceHorizontal,
      textOrientationMode: textOrientationMode,
      bubbleBoundaryInputs: bubbleBoundaryInputs,
      spatialLimitsNorm: spatialLimitsNorm,
      erasurePadding: erasurePadding,
      clusterPadding: clusterPadding,
      minFontSize: minFontSize,
      maxFontSize: maxFontSize,
      enableTextStroke: enableTextStroke,
      diagPageId: diagPageId,
    );
    final diagClusterLayoutUs = kVeneraOcrDiag
        ? diagPaintSw!.elapsedMicroseconds
        : 0;
    if (kVeneraOcrDiag) diagPaintSw!.reset();
    final diagFootnoteCallsBefore = kVeneraOcrDiag
        ? OcrDiagCounters.footnoteLayoutCalls
        : 0;
    final footnotes = computeTranslationFootnoteLayouts(
      regions: regions,
      destRect: dest,
      cropRect: cropRect,
      erasureRects: layout.erasureRects,
      textBoxes: layout.textBoxes,
    );
    if (kVeneraOcrDiag) {
      final diagFootnoteLayoutUs = diagPaintSw!.elapsedMicroseconds;
      _diagRecordCoord(size, dest, cropWidthFactor, cropHeightFactor);
      diagPaintCallback?.call(
        diagClusterLayoutUs,
        diagFootnoteLayoutUs,
        OcrDiagCounters.footnoteLayoutCalls - diagFootnoteCallsBefore,
      );
    }

    canvas.save();
    canvas.clipRect(dest);

    // Layer 1: tightly erase only the original OCR member line rectangles.
    for (final erasure in layout.erasureRects) {
      final style =
          regionStyles[erasure.regionId] ??
          defaultTranslationRegionStyle(isDark: isDark);
      canvas.drawRRect(
        RRect.fromRectAndRadius(erasure.rect, const Radius.circular(2.0)),
        Paint()..color = resolveTranslationErasureFill(style.backgroundColor),
      );
    }

    // Layer 2: centered cluster text without a background bubble plate.
    for (final box in layout.textBoxes) {
      var style = regionStyles[box.primaryRegionId];
      if (style == null) {
        for (final regionId in box.regionIds) {
          style = regionStyles[regionId];
          if (style != null) break;
        }
      }
      style ??= defaultTranslationRegionStyle(isDark: isDark);

      final innerRect = computeClusterTextInnerRect(box.rect);
      if (innerRect.width <= 0 || innerRect.height <= 0) continue;
      final strokeWidth = resolveEffectiveClusterStrokeWidth(
        fontSize: box.fontSize,
        availableWidth: innerRect.width,
        availableHeight: innerRect.height,
        enableStroke: enableTextStroke,
      );

      canvas.save();
      canvas.clipRect(box.rect);
      if (box.orientation == TranslationTextOrientation.vertical) {
        final resolvedStyle = style;
        final vGlyphLayout = layoutVerticalClusterGlyphs(
          text: box.text,
          fontSize: box.fontSize,
          innerRect: innerRect,
          strokeWidth: strokeWidth,
        );
        final glyphPainters = <(String, bool), TextPainter>{};
        for (final slot in vGlyphLayout.placements) {
          final fillGlyph = glyphPainters.putIfAbsent(
            (slot.glyph, false),
            () => _buildVerticalClusterGlyphPainter(
              glyph: slot.glyph,
              fontSize: box.fontSize,
              color: resolvedStyle.textColor,
              strokeWidth: strokeWidth,
              isStroke: false,
            ),
          );
          final strokeGlyph = strokeWidth > 0
              ? glyphPainters.putIfAbsent(
                  (slot.glyph, true),
                  () => _buildVerticalClusterGlyphPainter(
                    glyph: slot.glyph,
                    fontSize: box.fontSize,
                    color: resolvedStyle.effectiveStrokeColor,
                    strokeWidth: strokeWidth,
                    isStroke: true,
                  ),
                )
              : null;
          final gx = slot.x + (slot.width - fillGlyph.width) / 2.0;
          final gy = slot.y + (slot.height - fillGlyph.height) / 2.0;
          final glyphOffset = Offset(gx, gy);
          strokeGlyph?.paint(canvas, glyphOffset);
          fillGlyph.paint(canvas, glyphOffset);
        }
      } else {
        final fillPainter = buildClusterTextPainter(
          text: box.text,
          fontSize: box.fontSize,
          color: style.textColor,
          maxWidth: innerRect.width,
          strokeWidth: strokeWidth,
          isStroke: false,
        );
        final strokePainter = strokeWidth > 0
            ? buildClusterTextPainter(
                text: box.text,
                fontSize: box.fontSize,
                color: style.effectiveStrokeColor,
                maxWidth: innerRect.width,
                strokeWidth: strokeWidth,
                isStroke: true,
              )
            : null;
        final totalHeight = fillPainter.height + strokeWidth;
        final dx = innerRect.left + strokeWidth / 2.0;
        final dy =
            innerRect.top +
            math.max(0.0, (innerRect.height - totalHeight) / 2.0) +
            strokeWidth / 2.0;
        final textOffset = Offset(dx, dy);
        strokePainter?.paint(canvas, textOffset);
        fillPainter.paint(canvas, textOffset);
      }
      if (box.overflowed) {
        canvas.drawCircle(
          Offset(box.rect.right - 3, box.rect.bottom - 3),
          1.2,
          Paint()..color = style.indicatorColor,
        );
      }
      canvas.restore();
    }

    // Layer 3 (Track B): non-destructive translucent PS: footnote pills.
    final footnoteFillColor = isDark
        ? const Color(0xE6222222)
        : const Color(0xD9181818);
    final footnoteBorderColor = isDark
        ? const Color(0xAAFFFFFF)
        : const Color(0x8CFFFFFF);
    final footnoteTextColor = isDark
        ? const Color(0xFFF5F5F5)
        : const Color(0xFFFFFFFF);
    for (final footnote in footnotes) {
      final pillRRect = RRect.fromRectAndRadius(
        footnote.rect,
        const Radius.circular(kTranslationFootnoteBorderRadius),
      );
      canvas.drawRRect(pillRRect, Paint()..color = footnoteFillColor);
      canvas.drawRRect(
        pillRRect,
        Paint()
          ..color = footnoteBorderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
      final padX = footnote.rect.width > 1.0
          ? math.min(
              kTranslationFootnoteHorizontalPadding,
              (footnote.rect.width - 1.0) / 2.0,
            )
          : 0.0;
      final padY = footnote.rect.height > 1.0
          ? math.min(
              kTranslationFootnoteVerticalPadding,
              (footnote.rect.height - 1.0) / 2.0,
            )
          : 0.0;
      final innerWidth = math.max(1.0, footnote.rect.width - padX * 2);
      final innerHeight = math.max(1.0, footnote.rect.height - padY * 2);
      final painter = buildTranslationFootnoteTextPainter(
        text: footnote.text,
        fontSize: footnote.fontSize,
        color: footnoteTextColor,
        maxWidth: innerWidth,
      );
      final dx =
          footnote.rect.left +
          padX +
          math.max(0.0, (innerWidth - painter.width) / 2.0);
      final dy =
          footnote.rect.top +
          padY +
          math.max(0.0, (innerHeight - painter.height) / 2.0);
      canvas.save();
      canvas.clipRRect(pillRRect);
      painter.paint(canvas, Offset(dx, dy));
      canvas.restore();
    }

    if (showTranslationCoverageRegions || debugLayoutDiagnostics) {
      _paintTranslationLayoutDiagnostics(
        canvas,
        layout,
        dest,
        cropRect,
        compact: showTranslationCoverageRegions,
        development: debugLayoutDiagnostics,
        drawOcrBounds: drawDiagnosticOcrBounds,
      );
    }

    canvas.restore();
  }

  void _paintTranslationLayoutDiagnostics(
    Canvas canvas,
    TranslationClusterLayoutResult layout,
    Rect dest,
    Rect? cropRect, {
    required bool compact,
    required bool development,
    required bool drawOcrBounds,
  }) {
    canvas.save();
    try {
      if (dest.width <= 0 || dest.height <= 0) return;
      if (compact) {
        _paintCompactTranslationLayoutDiagnostics(
          canvas,
          layout,
          dest,
          cropRect,
          drawOcrBounds: drawOcrBounds,
        );
        if (development) {
          _paintTranslationDevelopmentCandidates(canvas, layout);
        }
      } else if (development) {
        _paintFullTranslationLayoutDiagnostics(
          canvas,
          layout,
          dest,
          cropRect,
          drawOcrBounds: drawOcrBounds,
        );
      }
    } finally {
      canvas.restore();
    }
  }

  void _paintCompactTranslationLayoutDiagnostics(
    Canvas canvas,
    TranslationClusterLayoutResult layout,
    Rect dest,
    Rect? cropRect, {
    required bool drawOcrBounds,
  }) {
    final regionPaint = Paint()
      ..color = const Color(0xFFFF3B30)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final erasurePaint = Paint()
      ..color = const Color(0xFFFF9800)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final limitPaint = Paint()
      ..color = const Color(0xFF00E5FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final selectedPaint = Paint()
      ..color = const Color(0xFF76FF03)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final textBoxesByClusterId = <String, TranslationClusterTextBox>{
      for (final box in layout.textBoxes) box.clusterId: box,
    };

    final regionLinePattern = RegExp(r'(?:^|_)l(\d+)');
    for (final diagnostic in layout.diagnostics) {
      if (drawOcrBounds) {
        for (final bounds in diagnostic.ocrBounds) {
          canvas.drawRect(
            _mapDiagnosticBoundsToDest(bounds, dest, cropRect),
            regionPaint,
          );
        }
      }
    }
    for (final erasure in layout.erasureRects) {
      _drawDashedDiagnosticRect(canvas, erasure.rect, erasurePaint);
    }
    for (
      var diagnosticIndex = 0;
      diagnosticIndex < layout.diagnostics.length;
      diagnosticIndex++
    ) {
      final diagnostic = layout.diagnostics[diagnosticIndex];
      final textBox = textBoxesByClusterId[diagnostic.clusterId];
      if (textBox != null) {
        canvas.drawRect(textBox.rect, selectedPaint);
      }
      final validLimit = diagnostic.validLimit;
      if (validLimit != null) {
        final visibleLimit = validLimit.inflate(1.75).intersect(dest);
        if (visibleLimit.width > 0 && visibleLimit.height > 0) {
          _drawDashedDiagnosticRect(canvas, visibleLimit, limitPaint);
        }
      }
      if (textBox == null) continue;

      final columnText =
          diagnostic.orientation == TranslationTextOrientation.vertical &&
              diagnostic.verticalColumnCapacity > 0
          ? ' c${diagnostic.verticalColumns.length}/${diagnostic.verticalColumnCapacity}x${diagnostic.verticalRowsPerColumn}'
          : '';
      final fontSize = textBox.fontSize.toStringAsFixed(1);
      final fontSizeText =
          ' fs=${fontSize.endsWith('.0') ? fontSize.substring(0, fontSize.length - 2) : fontSize}';
      final overflowText = textBox.overflowed ? ' OVF' : '';
      final limitText = switch (diagnostic.validLimitStatus) {
        TranslationSpatialLimitStatus.none => 'none',
        TranslationSpatialLimitStatus.adopted => 'ok',
        TranslationSpatialLimitStatus.rejectedCrop => 'rCrop',
        TranslationSpatialLimitStatus.rejectedMap => 'rMap',
        TranslationSpatialLimitStatus.rejectedNotContainBase => 'rBase',
      };
      final primaryLineMatch = regionLinePattern.firstMatch(
        textBox.primaryRegionId,
      );
      final clusterLineMatch = regionLinePattern.firstMatch(textBox.clusterId);
      final lineMatch = primaryLineMatch ?? clusterLineMatch;
      final lineNumber = lineMatch == null
          ? null
          : int.tryParse(lineMatch.group(1)!);
      final multiLineSuffix = textBox.regionIds.length > 1 ? '+' : '';
      final shortId = lineNumber == null
          ? 'c$diagnosticIndex$multiLineSuffix'
          : 'l${lineNumber + 1}$multiLineSuffix';
      final orientationText = switch (textBox.orientation) {
        TranslationTextOrientation.vertical => 'vert',
        TranslationTextOrientation.horizontal => 'horz',
      };
      final label = TextPainter(
        text: TextSpan(
          text:
              '$shortId lim=$limitText $orientationText'
              '$columnText$fontSizeText$overflowText',
          style: const TextStyle(
            color: Color(0xFFFFFFFF),
            backgroundColor: Color(0xCC000000),
            fontSize: 10,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: dest.width);
      final maxLeft = math.max(dest.left, dest.right - label.width);
      final maxTop = math.max(dest.top, dest.bottom - label.height);
      final desiredLeft = textBox.rect.left;
      final labelLeft = desiredLeft.clamp(dest.left, maxLeft).toDouble();
      final labelTop = (textBox.rect.top - label.height)
          .clamp(dest.top, maxTop)
          .toDouble();
      label.paint(canvas, Offset(labelLeft, labelTop));
    }
  }

  void _paintTranslationDevelopmentCandidates(
    Canvas canvas,
    TranslationClusterLayoutResult layout,
  ) {
    final anchorPaint = Paint()
      ..color = const Color(0xFF40C4FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final candidatePaint = Paint()
      ..color = const Color(0x99FFFF00)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    for (final diagnostic in layout.diagnostics) {
      for (final candidate in diagnostic.layoutCandidateRects) {
        canvas.drawRect(candidate, candidatePaint);
      }
      canvas.drawRect(diagnostic.initialAnchorRect, anchorPaint);
    }
  }

  void _paintFullTranslationLayoutDiagnostics(
    Canvas canvas,
    TranslationClusterLayoutResult layout,
    Rect dest,
    Rect? cropRect, {
    required bool drawOcrBounds,
  }) {
    final regionPaint = Paint()
      ..color = const Color(0xFFFF4081)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final anchorPaint = Paint()
      ..color = const Color(0xFF40C4FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final candidatePaint = Paint()
      ..color = const Color(0x99FFFF00)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final selectedPaint = Paint()
      ..color = const Color(0xFF76FF03)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final erasurePaint = Paint()
      ..color = const Color(0xFFE040FB)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (final diagnostic in layout.diagnostics) {
      if (drawOcrBounds) {
        for (final bounds in diagnostic.ocrBounds) {
          canvas.drawRect(
            _mapDiagnosticBoundsToDest(bounds, dest, cropRect),
            regionPaint,
          );
        }
      }
      for (final candidate in diagnostic.layoutCandidateRects) {
        canvas.drawRect(candidate, candidatePaint);
      }
      canvas.drawRect(diagnostic.initialAnchorRect, anchorPaint);
      for (final erasure in layout.erasureRects.where(
        (rect) => rect.clusterId == diagnostic.clusterId,
      )) {
        canvas.drawRect(erasure.rect, erasurePaint);
      }
      canvas.drawRect(diagnostic.selectedTextRect, selectedPaint);

      final columnText = diagnostic.verticalFits == null
          ? ''
          : ' cols=${diagnostic.verticalColumns.length}'
                '/${diagnostic.verticalColumnCapacity}'
                'x${diagnostic.verticalRowsPerColumn}'
                ' fits=${diagnostic.verticalFits}';
      final label = TextPainter(
        text: TextSpan(
          text:
              '${diagnostic.clusterId} ${diagnostic.recoveryStatus.name}'
              '$columnText',
          style: const TextStyle(
            color: Color(0xFFFFFFFF),
            backgroundColor: Color(0xCC000000),
            fontSize: 10,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: math.max(1.0, math.min(dest.width, 240.0)));
      label.paint(
        canvas,
        Offset(
          diagnostic.selectedTextRect.left,
          math.max(dest.top, diagnostic.selectedTextRect.top - label.height),
        ),
      );
    }
  }

  void _drawDashedDiagnosticRect(Canvas canvas, Rect rect, Paint paint) {
    if (!rect.left.isFinite ||
        !rect.top.isFinite ||
        !rect.right.isFinite ||
        !rect.bottom.isFinite ||
        rect.width <= 0 ||
        rect.height <= 0) {
      return;
    }
    _drawDashedDiagnosticLine(
      canvas,
      Offset(rect.left, rect.top),
      Offset(rect.right, rect.top),
      paint,
    );
    _drawDashedDiagnosticLine(
      canvas,
      Offset(rect.right, rect.top),
      Offset(rect.right, rect.bottom),
      paint,
    );
    _drawDashedDiagnosticLine(
      canvas,
      Offset(rect.right, rect.bottom),
      Offset(rect.left, rect.bottom),
      paint,
    );
    _drawDashedDiagnosticLine(
      canvas,
      Offset(rect.left, rect.bottom),
      Offset(rect.left, rect.top),
      paint,
    );
  }

  void _drawDashedDiagnosticLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint,
  ) {
    const dashLength = 5.0;
    const gapLength = 3.0;
    final delta = end - start;
    final length = delta.distance;
    if (length <= 0) return;
    final direction = delta / length;
    for (var offset = 0.0; offset < length; offset += dashLength + gapLength) {
      final dashEnd = math.min(offset + dashLength, length);
      canvas.drawLine(
        start + direction * offset,
        start + direction * dashEnd,
        paint,
      );
    }
  }

  static bool _translationRegionListsEqual(
    List<TranslationRegion> a,
    List<TranslationRegion> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final ra = a[i];
      final rb = b[i];
      if (identical(ra, rb)) continue;
      if (ra.regionId != rb.regionId ||
          ra.rawIndex != rb.rawIndex ||
          ra.status != rb.status ||
          ra.type != rb.type ||
          ra.displayText != rb.displayText ||
          ra.bounds.left != rb.bounds.left ||
          ra.bounds.top != rb.bounds.top ||
          ra.bounds.right != rb.bounds.right ||
          ra.bounds.bottom != rb.bounds.bottom) {
        return false;
      }
    }
    return true;
  }

  static bool _spatialLimitMapsEqual(Map<String, Rect> a, Map<String, Rect> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  void _diagRecordCoord(
    Size canvasSize,
    Rect dest,
    double cropWidthFactor,
    double cropHeightFactor,
  ) {
    final fields = diagFields;
    if (fields == null) return;
    final signature =
        '${fields['pageDiagId']}|${fields['rawIndex']}|$naturalSize|'
        '$canvasSize|$cropRect|'
        '${fields['isCropped']}|${fields['ocrImageWidth']}|'
        '${fields['ocrImageHeight']}';
    if (!_diagCoordSignatures.add(signature)) return;
    if (_diagCoordSignatures.length > 512) _diagCoordSignatures.clear();
    final ocrW = fields['ocrImageWidth'] as int?;
    final ocrH = fields['ocrImageHeight'] as int?;
    final ocrAspect = (ocrW != null && ocrH != null && ocrH > 0)
        ? ocrW / ocrH
        : null;
    final naturalAspect = naturalSize.height > 0
        ? (naturalSize.width / cropWidthFactor) /
              (naturalSize.height / cropHeightFactor)
        : null;
    final destAspect = dest.height > 0 ? dest.width / dest.height : null;
    final cropExpectedAspect = ocrDiagCropExpectedAspect(
      ocrWidth: ocrW,
      ocrHeight: ocrH,
      cropWidthFactor: cropWidthFactor,
      cropHeightFactor: cropHeightFactor,
    );
    OcrPerfDiag.recordEvent('coord', {
      ...fields,
      'naturalWidth': naturalSize.width,
      'naturalHeight': naturalSize.height,
      'outputWidth': outputSize.width,
      'outputHeight': outputSize.height,
      'canvasWidth': canvasSize.width,
      'canvasHeight': canvasSize.height,
      'sizeNeOutputSize': canvasSize != outputSize,
      'destLeft': dest.left,
      'destTop': dest.top,
      'destWidth': dest.width,
      'destHeight': dest.height,
      'fit': fit.name,
      'alignment': alignment.toString(),
      'cropRect': cropRect?.toString(),
      'ocrAspect': ocrAspect?.toStringAsFixed(6),
      'naturalAspect': naturalAspect?.toStringAsFixed(6),
      'destAspect': destAspect?.toStringAsFixed(6),
      'cropExpectedAspect': cropExpectedAspect?.toStringAsFixed(6),
      'destAspectDiff': (destAspect != null && cropExpectedAspect != null)
          ? (destAspect - cropExpectedAspect).toStringAsFixed(6)
          : null,
      'orientationMode': textOrientationMode?.name,
    });
  }

  @override
  bool shouldRepaint(covariant TranslationOverlayPainter oldDelegate) {
    if (kVeneraOcrDiag) {
      final changed = <String>[
        if (!_translationRegionListsEqual(oldDelegate.regions, regions))
          'regions',
        if (oldDelegate.naturalSize != naturalSize) 'naturalSize',
        if (oldDelegate.outputSize != outputSize) 'outputSize',
        if (oldDelegate.cropRect != cropRect) 'cropRect',
        if (oldDelegate.fit != fit) 'fit',
        if (oldDelegate.alignment != alignment) 'alignment',
        if (oldDelegate.isDark != isDark) 'isDark',
        if (!mapEquals(oldDelegate.regionStyles, regionStyles)) 'regionStyles',
        if (oldDelegate.erasurePadding != erasurePadding) 'erasurePadding',
        if (oldDelegate.clusterPadding != clusterPadding) 'clusterPadding',
        if (oldDelegate.minFontSize != minFontSize) 'minFontSize',
        if (oldDelegate.maxFontSize != maxFontSize) 'maxFontSize',
        if (oldDelegate.forceHorizontal != forceHorizontal) 'forceHorizontal',
        if (oldDelegate.textOrientationMode != textOrientationMode)
          'textOrientationMode',
        if (!mapEquals(oldDelegate.bubbleBoundaryInputs, bubbleBoundaryInputs))
          'bubbleBoundaryInputs',
        if (!_spatialLimitMapsEqual(
          oldDelegate.spatialLimitsNorm,
          spatialLimitsNorm,
        ))
          'spatialLimitsNorm',
        if (oldDelegate.enableTextStroke != enableTextStroke)
          'enableTextStroke',
        if (oldDelegate.showTranslationCoverageRegions !=
            showTranslationCoverageRegions)
          'showTranslationCoverageRegions',
        if (oldDelegate.debugLayoutDiagnostics != debugLayoutDiagnostics)
          'debugLayoutDiagnostics',
        if (oldDelegate.drawDiagnosticOcrBounds != drawDiagnosticOcrBounds)
          'drawDiagnosticOcrBounds',
      ];
      if (changed.isNotEmpty) {
        OcrPerfDiag.recordEvent('should_repaint', {
          'pageDiagId': diagFields?['pageDiagId'],
          'changedFields': changed.join(','),
        });
      }
    }
    return !_translationRegionListsEqual(oldDelegate.regions, regions) ||
        oldDelegate.naturalSize != naturalSize ||
        oldDelegate.outputSize != outputSize ||
        oldDelegate.cropRect != cropRect ||
        oldDelegate.fit != fit ||
        oldDelegate.alignment != alignment ||
        oldDelegate.isDark != isDark ||
        !mapEquals(oldDelegate.regionStyles, regionStyles) ||
        oldDelegate.erasurePadding != erasurePadding ||
        oldDelegate.clusterPadding != clusterPadding ||
        oldDelegate.minFontSize != minFontSize ||
        oldDelegate.maxFontSize != maxFontSize ||
        oldDelegate.forceHorizontal != forceHorizontal ||
        oldDelegate.textOrientationMode != textOrientationMode ||
        !mapEquals(oldDelegate.bubbleBoundaryInputs, bubbleBoundaryInputs) ||
        !_spatialLimitMapsEqual(
          oldDelegate.spatialLimitsNorm,
          spatialLimitsNorm,
        ) ||
        oldDelegate.enableTextStroke != enableTextStroke ||
        oldDelegate.showTranslationCoverageRegions !=
            showTranslationCoverageRegions ||
        oldDelegate.debugLayoutDiagnostics != debugLayoutDiagnostics ||
        oldDelegate.drawDiagnosticOcrBounds != drawDiagnosticOcrBounds;
  }
}

Rect _mapDiagnosticBoundsToDest(
  OcrBounds bounds,
  Rect destRect,
  Rect? cropRect,
) {
  final cropLeft = cropRect?.left ?? 0.0;
  final cropTop = cropRect?.top ?? 0.0;
  final cropWidth = cropRect?.width ?? 1.0;
  final cropHeight = cropRect?.height ?? 1.0;
  if (!cropWidth.isFinite ||
      !cropHeight.isFinite ||
      cropWidth <= 0 ||
      cropHeight <= 0) {
    return Rect.zero;
  }
  final left = ((bounds.left - cropLeft) / cropWidth).clamp(0.0, 1.0);
  final top = ((bounds.top - cropTop) / cropHeight).clamp(0.0, 1.0);
  final right = ((bounds.right - cropLeft) / cropWidth).clamp(0.0, 1.0);
  final bottom = ((bounds.bottom - cropTop) / cropHeight).clamp(0.0, 1.0);
  return Rect.fromLTRB(
    destRect.left + left * destRect.width,
    destRect.top + top * destRect.height,
    destRect.left + right * destRect.width,
    destRect.top + bottom * destRect.height,
  ).intersect(destRect);
}

Rect computeOcrDestRect({
  required Size naturalSize,
  required Size outputSize,
  required BoxFit fit,
  Alignment alignment = Alignment.center,
}) {
  final fitted = applyBoxFit(fit, naturalSize, outputSize);
  return alignment.inscribe(fitted.destination, Offset.zero & outputSize);
}

List<Offset> remapOcrQuad(List<List<double>> quad, Rect? cropRect) {
  if (cropRect == null) return quad.map((p) => Offset(p[0], p[1])).toList();
  return quad.map((p) {
    final x = (p[0] - cropRect.left) / cropRect.width;
    final y = (p[1] - cropRect.top) / cropRect.height;
    return Offset(x.toDouble(), y.toDouble());
  }).toList();
}

bool ocrLineIntersectsCrop(OcrBounds bounds, Rect? cropRect) {
  if (cropRect == null) return bounds.isValid;
  final intersects =
      bounds.right > cropRect.left &&
      bounds.left < cropRect.right &&
      bounds.bottom > cropRect.top &&
      bounds.top < cropRect.bottom;
  return intersects;
}

class OcrOverlayPainter extends CustomPainter {
  const OcrOverlayPainter({
    required this.page,
    required this.naturalSize,
    required this.outputSize,
    required this.fit,
    required this.cropRect,
    required this.fillBackground,
    required this.alignment,
  });

  @visibleForTesting
  static void Function(OcrPage page)? debugOnPaintOcrPage;

  final OcrPage page;
  final Size naturalSize;
  final Size outputSize;
  final BoxFit fit;
  final Rect? cropRect;
  final bool fillBackground;
  final AlignmentGeometry alignment;

  @override
  void paint(Canvas canvas, Size size) {
    debugOnPaintOcrPage?.call(page);
    final alignment = this.alignment.resolve(TextDirection.ltr);
    final dest = computeOcrDestRect(
      naturalSize: naturalSize,
      outputSize: size,
      fit: fit,
      alignment: alignment,
    );
    canvas.save();
    canvas.clipRect(dest);
    for (var i = 0; i < page.lines.length; i++) {
      final line = page.lines[i];
      if (!ocrLineIntersectsCrop(line.bounds, cropRect)) continue;

      final points = line.quadIsValid
          ? remapOcrQuad(line.quad, cropRect)
          : remapOcrQuad([
              [line.bounds.left, line.bounds.top],
              [line.bounds.right, line.bounds.top],
              [line.bounds.right, line.bounds.bottom],
              [line.bounds.left, line.bounds.bottom],
            ], cropRect);
      if (points.length != 4) continue;

      final screenPoints = points
          .map(
            (p) => Offset(
              dest.left + p.dx * dest.width,
              dest.top + p.dy * dest.height,
            ),
          )
          .toList();
      final path = Path()..moveTo(screenPoints[0].dx, screenPoints[0].dy);
      for (var j = 1; j < screenPoints.length; j++) {
        path.lineTo(screenPoints[j].dx, screenPoints[j].dy);
      }
      path.close();

      if (fillBackground) {
        canvas.drawPath(path, Paint()..color = const Color(0x66FFFFFF));
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = const Color(0xFFFF3B30),
      );

      final textPainter = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: const TextStyle(color: Colors.white, fontSize: 11, height: 1),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final badgeOrigin = screenPoints.first;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            badgeOrigin.dx,
            badgeOrigin.dy,
            textPainter.width + 6,
            textPainter.height + 4,
          ),
          const Radius.circular(3),
        ),
        Paint()..color = const Color(0xCCB00020),
      );
      textPainter.paint(canvas, badgeOrigin.translate(3, 2));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant OcrOverlayPainter oldDelegate) {
    return oldDelegate.page != page ||
        oldDelegate.naturalSize != naturalSize ||
        oldDelegate.outputSize != outputSize ||
        oldDelegate.cropRect != cropRect ||
        oldDelegate.fillBackground != fillBackground ||
        oldDelegate.alignment != alignment;
  }
}

bool shouldLoadOcrOverlay({
  required bool initialized,
  required int mode,
  required int? rawIndex,
}) {
  return initialized && mode != 0 && rawIndex != null;
}
