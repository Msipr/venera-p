import 'dart:async';
import 'package:venera/utils/translations.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/reader_page_extractor.dart';
import 'package:venera/pages/reading_timeline/reader_timeline_context.dart';
import 'package:venera/pages/reading_timeline/widgets/attachment_gallery.dart';
import 'package:venera/pages/reading_timeline/widgets/star_rating_bar.dart';
import 'package:venera/pages/reading_timeline/widgets/three_source_attachment_picker.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';
import 'package:venera/utils/io.dart';

class _EditableAttachmentItem {
  final TimelineMediaItem media;
  final AttachmentEditItem editDirective;
  final StagedAttachmentDraft? stagedDraft;

  const _EditableAttachmentItem({
    required this.media,
    required this.editDirective,
    this.stagedDraft,
  });
}

/// Unified create/edit dialog/sheet for Reading Timeline entries.
///
/// Supports creating unified personal records (`Moment`, optionally with
/// Reader page progress & on-demand image capture) and `Review`, and editing
/// existing `Moment`, `Page Note`, and `Review` entries while keeping
/// `recordType` and `createdAt` immutable.
class ReadingEntryEditorPage extends StatefulWidget {
  final ReadingTimelineManager? manager;
  final ReadingRecordType? initialRecordType;
  final ComicChapterContext? initialComicContext;
  final ReadingEntry? existingEntry;
  final ReaderTimelineContext? readerContext;
  final ReaderPageImageExtractor? pageImageExtractor;
  final Future<List<String>> Function()? pickImagePathsOverride;
  final BackgroundItemsLoader? backgroundItemsLoader;
  final ImageFavoritesComicLoader? imageFavoritesLoader;
  final FavoriteBytesResolver? favoriteBytesResolver;
  final bool isModal;

  const ReadingEntryEditorPage({
    super.key,
    this.manager,
    this.initialRecordType,
    this.initialComicContext,
    this.existingEntry,
    this.readerContext,
    this.pageImageExtractor,
    this.pickImagePathsOverride,
    this.backgroundItemsLoader,
    this.imageFavoritesLoader,
    this.favoriteBytesResolver,
    this.isModal = false,
  }) : assert(
         existingEntry != null ||
             initialRecordType == null ||
             initialRecordType == ReadingRecordType.moment ||
             initialRecordType == ReadingRecordType.review ||
             (initialRecordType == ReadingRecordType.pageNote &&
                 readerContext != null),
         'Editor creates a reading entry or edits an existing entry',
       );

  /// Presents the editor in an adaptive floating dialog (width >= 600) or
  /// rounded modal bottom sheet (width < 600) without pushing a full-screen page.
  static Future<ReadingEntry?> show(
    BuildContext context, {
    ReadingTimelineManager? manager,
    ReadingRecordType? initialRecordType,
    ComicChapterContext? initialComicContext,
    ReadingEntry? existingEntry,
    ReaderTimelineContext? readerContext,
    ReaderPageImageExtractor? pageImageExtractor,
    Future<List<String>> Function()? pickImagePathsOverride,
    BackgroundItemsLoader? backgroundItemsLoader,
    ImageFavoritesComicLoader? imageFavoritesLoader,
    FavoriteBytesResolver? favoriteBytesResolver,
  }) {
    final viewportSize = resolveReadingTimelineModalViewportSize(context);
    final isWide = viewportSize.width >= 600;
    Widget buildModalBody() => ReadingEntryEditorPage(
      manager: manager,
      initialRecordType: initialRecordType,
      initialComicContext: initialComicContext,
      existingEntry: existingEntry,
      readerContext: readerContext,
      pageImageExtractor: pageImageExtractor,
      pickImagePathsOverride: pickImagePathsOverride,
      backgroundItemsLoader: backgroundItemsLoader,
      imageFavoritesLoader: imageFavoritesLoader,
      favoriteBytesResolver: favoriteBytesResolver,
      isModal: true,
    );

    if (isWide) {
      return showDialog<ReadingEntry>(
        context: context,
        useRootNavigator: false,
        barrierDismissible: true,
        builder: (dialogContext) {
          return LayoutBuilder(
            builder: (layoutContext, constraints) {
              final availableWidth =
                  constraints.hasBoundedWidth && constraints.maxWidth > 0
                  ? constraints.maxWidth
                  : viewportSize.width;
              final availableHeight =
                  constraints.hasBoundedHeight && constraints.maxHeight > 0
                  ? constraints.maxHeight
                  : viewportSize.height;
              final horizontalInset = availableWidth < 400 ? 12.0 : 24.0;
              final maxDialogWidth = math.min(
                540.0,
                math.max(240.0, availableWidth - horizontalInset * 2),
              );
              return Dialog(
                key: const ValueKey('reading_entry_editor_dialog'),
                insetPadding: EdgeInsets.symmetric(
                  horizontal: horizontalInset,
                  vertical: 20,
                ),
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: maxDialogWidth,
                    maxHeight: availableHeight * 0.82,
                  ),
                  child: buildModalBody(),
                ),
              );
            },
          );
        },
      );
    }

    return showModalBottomSheet<ReadingEntry>(
      context: context,
      useRootNavigator: false,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (sheetContext) {
        final media = MediaQuery.of(sheetContext);
        return LayoutBuilder(
          builder: (layoutContext, constraints) {
            final availableHeight =
                constraints.hasBoundedHeight && constraints.maxHeight > 0
                ? constraints.maxHeight
                : viewportSize.height;
            return Padding(
              padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
              child: ConstrainedBox(
                key: const ValueKey('reading_entry_editor_sheet'),
                constraints: BoxConstraints(maxHeight: availableHeight * 0.85),
                child: buildModalBody(),
              ),
            );
          },
        );
      },
    );
  }

  @override
  State<ReadingEntryEditorPage> createState() => _ReadingEntryEditorPageState();
}

class _ReadingEntryEditorPageState extends State<ReadingEntryEditorPage> {
  late final ReadingTimelineManager _manager;
  late ComicChapterContext _comicContext;
  late final TextEditingController _contentController;
  late final String _stagingSessionId;
  late final ReaderPageImageExtractor _pageExtractor;

  final List<_EditableAttachmentItem> _attachments = [];
  late final List<ReadingTag> _availableTags;
  late final List<String> _initialTagKeys;
  final List<_DraftTagEntry> _selectedTags = [];
  final List<_DraftTagEntry> _draftNewTags = [];
  String? _tagLimitWarning;
  late final String _initialContent;
  late final int? _initialRating;
  late final List<String> _initialAttachmentIds;
  late final ComicChapterContext _initialComicContext;
  ReadingProgressUpdate _progressUpdate = const KeepReadingProgress();

  int? _rating;
  bool _attachCurrentPage = false;
  bool _isSaving = false;
  bool _isPicking = false;
  bool _isStaging = false;
  bool _isExtractingPage = false;
  bool _savedSuccessfully = false;
  bool _stagingCleanedUp = false;
  bool _allowDiscardPop = false;
  bool _isPromptingDiscard = false;
  bool _lastDirtyState = false;
  String? _errorMessage;
  String? _pageCaptureWarning;
  ReaderPageCandidate? _selectedCandidate;
  final TextEditingController _customPageController = TextEditingController();
  final Map<int, String> _readerStagedAttachmentIdsByRawIdx = <int, String>{};
  final Set<int> _inFlightRawIndices = <int>{};
  bool _isDisposedOrDiscarded = false;
  int _extractSeq = 0;

  bool get _isEditing => widget.existingEntry != null;

  @override
  void initState() {
    super.initState();
    _manager = widget.manager ?? ReadingTimelineManager.instance;
    _pageExtractor = widget.pageImageExtractor ?? ReaderPageImageExtractor();
    _availableTags = _manager.listTags();
    final existing = widget.existingEntry;
    if (existing != null) {
      _comicContext = existing.comicContext;
      _initialComicContext = existing.comicContext;
      _initialContent = existing.content;
      _initialRating = existing.rating;
      _initialAttachmentIds = existing.attachments
          .map((e) => e.attachmentId)
          .toList(growable: false);
      _initialTagKeys = existing.tags
          .map((t) => t.tagId)
          .toList(growable: false);
      for (final tag in existing.tags) {
        _selectedTags.add(
          _DraftTagEntry(
            tagId: tag.tagId,
            normalizedName: tag.normalizedName,
            displayName: tag.displayName,
          ),
        );
      }
      _contentController = TextEditingController(text: existing.content);
      _rating = existing.rating;
      for (final att in existing.attachments) {
        _attachments.add(
          _EditableAttachmentItem(
            media: TimelineMediaItem.fromAttachment(att, _manager),
            editDirective: KeepExistingAttachment(att.attachmentId),
          ),
        );
      }
      _stagingSessionId = _manager.beginStagingSession();
    } else {
      _selectedCandidate = widget.readerContext?.primaryCandidate;
      _initialContent = '';
      _initialRating = null;
      _initialAttachmentIds = const [];
      _initialTagKeys = const [];
      if (widget.readerContext != null) {
        _comicContext = widget.readerContext!.toComicChapterContext(
          overrideOriginalPage: _selectedCandidate?.originalPage,
        );
      } else {
        _comicContext = widget.initialComicContext ?? ComicChapterContext.empty;
      }
      _initialComicContext = _comicContext;
      _contentController = TextEditingController();
      _rating = null;
      _stagingSessionId = _manager.beginStagingSession();
    }
    _contentController.addListener(_handleTextChanged);
  }

  void _handleTextChanged() {
    final dirty = _hasUnsavedChanges;
    if (dirty != _lastDirtyState && mounted) {
      setState(() {
        _lastDirtyState = dirty;
      });
    }
  }

  bool _attachmentsMatchInitial() {
    if (_attachments.length != _initialAttachmentIds.length) return false;
    for (var i = 0; i < _attachments.length; i++) {
      final directive = _attachments[i].editDirective;
      if (directive is! KeepExistingAttachment ||
          directive.attachmentId != _initialAttachmentIds[i]) {
        return false;
      }
    }
    return true;
  }

  bool get _hasProgressChanged {
    if (_isEditing) {
      return _progressUpdate is! KeepReadingProgress;
    }
    return _comicContext.chapterId != _initialComicContext.chapterId ||
        _comicContext.chapterIndex != _initialComicContext.chapterIndex ||
        _comicContext.chapterGroup != _initialComicContext.chapterGroup ||
        _comicContext.chapterTitleSnapshot !=
            _initialComicContext.chapterTitleSnapshot ||
        _comicContext.page != _initialComicContext.page;
  }

  bool _tagsMatchInitial() {
    if (_selectedTags.length != _initialTagKeys.length) return false;
    for (var i = 0; i < _selectedTags.length; i++) {
      if (_selectedTags[i].tagId != _initialTagKeys[i]) return false;
    }
    return true;
  }

  bool get _hasUnsavedChanges =>
      _contentController.text != _initialContent ||
      _rating != _initialRating ||
      _hasProgressChanged ||
      !_attachmentsMatchInitial() ||
      !_tagsMatchInitial() ||
      _isStaging ||
      _isExtractingPage;

  bool _toggleTagDraft(_DraftTagEntry candidate, {void Function(String msg)? onLimit}) {
    if (_isSaving) return false;
    final existingIdx = _selectedTags.indexWhere(
      (e) =>
          (candidate.tagId != null && e.tagId == candidate.tagId) ||
          e.normalizedName == candidate.normalizedName,
    );
    if (existingIdx >= 0) {
      setState(() {
        _tagLimitWarning = null;
        _selectedTags.removeAt(existingIdx);
        _lastDirtyState = _hasUnsavedChanges;
      });
      return true;
    }
    if (_selectedTags.length >= kReadingTimelineMaxTagsPerEntry) {
      const msg = '每条记录最多 $kReadingTimelineMaxTagsPerEntry 个标签';
      setState(() => _tagLimitWarning = msg);
      onLimit?.call(msg);
      return false;
    }
    setState(() {
      _tagLimitWarning = null;
      _selectedTags.add(candidate);
      _lastDirtyState = _hasUnsavedChanges;
    });
    return true;
  }

  bool _createAndSelectDraftTag(
    String rawDisplayName, {
    void Function(String msg)? onLimit,
  }) {
    if (_isSaving) return false;
    final clean = ReadingEntryValidator.validateTagDisplayName(rawDisplayName);
    final norm = ReadingEntryValidator.normalizeTagKey(clean);

    for (final existing in _availableTags) {
      if (existing.normalizedName == norm) {
        final draft = _DraftTagEntry(
          tagId: existing.tagId,
          normalizedName: existing.normalizedName,
          displayName: existing.displayName,
        );
        if (_selectedTags.any((e) => e.normalizedName == norm)) return true;
        return _toggleTagDraft(draft, onLimit: onLimit);
      }
    }

    for (final draft in _draftNewTags) {
      if (draft.normalizedName == norm) {
        if (_selectedTags.any((e) => e.normalizedName == norm)) return true;
        return _toggleTagDraft(draft, onLimit: onLimit);
      }
    }

    if (_selectedTags.length >= kReadingTimelineMaxTagsPerEntry) {
      const msg = '每条记录最多 $kReadingTimelineMaxTagsPerEntry 个标签';
      setState(() => _tagLimitWarning = msg);
      onLimit?.call(msg);
      return false;
    }

    final created = _DraftTagEntry(
      tagId: null,
      normalizedName: norm,
      displayName: clean,
    );
    setState(() {
      _tagLimitWarning = null;
      _draftNewTags.add(created);
      _selectedTags.add(created);
      _lastDirtyState = _hasUnsavedChanges;
    });
    return true;
  }

  Future<void> _openTagPicker() async {
    if (_isSaving || !mounted) return;
    final viewportSize = resolveReadingTimelineModalViewportSize(context);
    await showDialog<void>(
      context: context,
      useRootNavigator: false,
      barrierDismissible: true,
      builder: (dialogContext) {
        return LayoutBuilder(
          builder: (layoutContext, constraints) {
            final availableWidth =
                constraints.hasBoundedWidth && constraints.maxWidth > 0
                ? constraints.maxWidth
                : viewportSize.width;
            final availableHeight =
                constraints.hasBoundedHeight && constraints.maxHeight > 0
                ? constraints.maxHeight
                : viewportSize.height;
            final horizontalInset = availableWidth < 400 ? 12.0 : 24.0;
            final maxDialogWidth = math.min(
              420.0,
              math.max(220.0, availableWidth - horizontalInset * 2),
            );
            return Dialog(
              key: const ValueKey('tag_picker_dialog'),
              insetPadding: EdgeInsets.symmetric(
                horizontal: horizontalInset,
                vertical: 20,
              ),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: maxDialogWidth,
                  maxHeight: availableHeight * 0.72,
                ),
                child: _EditorTagPickerContent(
                  availableTags: _availableTags,
                  draftNewTags: _draftNewTags,
                  selectedTags: _selectedTags,
                  onToggleTag: _toggleTagDraft,
                  onCreateDraftTag: _createAndSelectDraftTag,
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _clearProgress() {
    if (_isSaving) return;
    setState(() {
      _progressUpdate = const ClearReadingProgress();
      _comicContext = ComicChapterContext(
        sourceKey: _comicContext.sourceKey,
        comicId: _comicContext.comicId,
        comicTitleSnapshot: _comicContext.comicTitleSnapshot,
        comicCoverSnapshot: _comicContext.comicCoverSnapshot,
      );
      _errorMessage = null;
      _lastDirtyState = _hasUnsavedChanges;
    });
  }

  Future<void> _confirmAndDiscard() async {
    if (_isPromptingDiscard || !mounted) return;
    _isPromptingDiscard = true;
    try {
      final discard = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (dialogContext) {
          return AlertDialog(
            key: const ValueKey('editor_discard_dialog'),
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 24,
            ),
            title: Text('放弃本次记录？'.tl),
            content: Text('当前内容或已选图片尚未保存，放弃后将清理本次草稿。'.tl),
            actions: [
              TextButton(
                key: const ValueKey('editor_discard_cancel'),
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text('继续编辑'.tl),
              ),
              FilledButton(
                key: const ValueKey('editor_discard_confirm'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text('放弃'.tl),
              ),
            ],
          );
        },
      );
      if (discard == true && mounted) {
        _isDisposedOrDiscarded = true;
        _extractSeq++;
        _inFlightRawIndices.clear();
        _allowDiscardPop = true;
        _cleanupStagingIfNeeded();
        Navigator.of(context).pop();
      }
    } finally {
      _isPromptingDiscard = false;
    }
  }

  Set<int> _currentAttachedRawIndices() {
    final set = <int>{..._readerStagedAttachmentIdsByRawIdx.keys};
    for (final item in _attachments) {
      final sourcePage = item.media.sourcePage;
      if (sourcePage != null && sourcePage >= 1) {
        set.add(sourcePage - 1);
      }
    }
    return set;
  }

  void _toggleAttachCurrentPage(bool enabled) {
    if (_isSaving) return;
    if (!enabled) {
      _extractSeq++;
      _inFlightRawIndices.clear();
      final trackedIds = _readerStagedAttachmentIdsByRawIdx.values.toSet();
      setState(() {
        _attachCurrentPage = false;
        _isExtractingPage = false;
        _pageCaptureWarning = null;
        if (trackedIds.isNotEmpty) {
          _attachments.removeWhere((e) => trackedIds.contains(e.media.id));
          _readerStagedAttachmentIdsByRawIdx.clear();
        }
        _lastDirtyState = _hasUnsavedChanges;
      });
      return;
    }

    setState(() {
      _attachCurrentPage = true;
      _pageCaptureWarning = null;
    });
    final candidate = _selectedCandidate;
    if (candidate == null) {
      final totalPages = widget.readerContext?.totalOriginalPages ?? 0;
      if (totalPages <= 0) {
        setState(() {
          _pageCaptureWarning = '当前页面暂无关联原图，你仍可输入文字或手动导入图片保存记录。'.tl;
        });
      }
      return;
    }
    if (!_currentAttachedRawIndices().contains(candidate.rawImageIndex)) {
      unawaited(_extractAndStageCandidates([candidate]));
    }
  }

  void _toggleVisibleCandidate(ReaderPageCandidate candidate) {
    if (_isSaving || _isExtractingPage) return;
    final existingTrackedId =
        _readerStagedAttachmentIdsByRawIdx[candidate.rawImageIndex];
    if (existingTrackedId != null) {
      setState(() {
        _readerStagedAttachmentIdsByRawIdx.remove(candidate.rawImageIndex);
        _attachments.removeWhere((e) => e.media.id == existingTrackedId);
        _pageCaptureWarning = null;
        _lastDirtyState = _hasUnsavedChanges;
      });
      return;
    }

    if (_currentAttachedRawIndices().contains(candidate.rawImageIndex)) {
      setState(() {
        _pageCaptureWarning = '第 ${candidate.originalPage} 页已在附件列表中（已去重）。';
      });
      return;
    }

    setState(() {
      _selectedCandidate = candidate;
      if (_progressUpdate is KeepReadingProgress) {
        _comicContext = widget.readerContext!.toComicChapterContext(
          overrideOriginalPage: candidate.originalPage,
        );
      }
      _pageCaptureWarning = null;
    });
    unawaited(_extractAndStageCandidates([candidate]));
  }

  void _addCustomPhysicalPages() {
    final rtContext = widget.readerContext;
    if (rtContext == null || _isSaving || _isExtractingPage) return;

    final totalPages = rtContext.totalOriginalPages;
    late final List<int> parsedRawIndices;
    try {
      parsedRawIndices = ReadingPageRangeParser.parse(
        _customPageController.text,
        totalPages: totalPages,
      );
    } on FormatException catch (e) {
      setState(() {
        _pageCaptureWarning = e.message;
      });
      return;
    }

    final attachedRaw = _currentAttachedRawIndices();
    final duplicatePages = <int>[];
    final toAddRawIndices = <int>[];
    for (final rawIdx in parsedRawIndices) {
      if (attachedRaw.contains(rawIdx) ||
          _inFlightRawIndices.contains(rawIdx)) {
        duplicatePages.add(rawIdx + 1);
      } else {
        toAddRawIndices.add(rawIdx);
      }
    }

    if (toAddRawIndices.isEmpty) {
      setState(() {
        _pageCaptureWarning = '所选页码（第 ${duplicatePages.join('、')} 页）均已在附件列表中。'.tl;
      });
      return;
    }

    final remaining = kReadingTimelineMaxAttachments - _attachments.length;
    if (toAddRawIndices.length > remaining) {
      setState(() {
        _pageCaptureWarning = remaining <= 0
            ? '附件已达 $kReadingTimelineMaxAttachments 张上限，无法继续添加。'
            : '当前最多还能添加 $remaining 张附件（本次新增 ${toAddRawIndices.length} 张已超限），请减少页码后重试。';
      });
      return;
    }

    final candidates = <ReaderPageCandidate>[];
    for (final rawIdx in toAddRawIndices) {
      final candidate = rtContext.candidateForOriginalPage(rawIdx + 1);
      if (candidate != null) {
        candidates.add(candidate);
      }
    }
    if (candidates.isEmpty) {
      setState(() {
        _pageCaptureWarning = '未找到对应的章节物理原图页。'.tl;
      });
      return;
    }

    _customPageController.clear();
    unawaited(
      _extractAndStageCandidates(
        candidates,
        duplicateSkippedPages: duplicatePages,
      ),
    );
  }

  Future<void> _extractAndStageCandidates(
    List<ReaderPageCandidate> candidates, {
    List<int> duplicateSkippedPages = const [],
  }) async {
    final rtContext = widget.readerContext;
    if (rtContext == null || candidates.isEmpty) return;

    final remaining = kReadingTimelineMaxAttachments - _attachments.length;
    if (candidates.length > remaining) {
      setState(() {
        _pageCaptureWarning = remaining <= 0
            ? '附件已达 $kReadingTimelineMaxAttachments 张上限，无法继续添加。'
            : '当前最多还能添加 $remaining 张附件（已选 ${candidates.length} 张），请减少选择。';
      });
      return;
    }

    final seq = ++_extractSeq;
    if (mounted) {
      setState(() {
        _isExtractingPage = true;
        _pageCaptureWarning = null;
      });
    }

    final failedPages = <int>[];
    final otherErrors = <String>[];
    var addedCount = 0;

    for (final candidate in candidates) {
      if (_isDisposedOrDiscarded || !mounted || seq != _extractSeq) return;
      if (_currentAttachedRawIndices().contains(candidate.rawImageIndex) ||
          _inFlightRawIndices.contains(candidate.rawImageIndex)) {
        continue;
      }
      if (_attachments.length >= kReadingTimelineMaxAttachments) {
        otherErrors.add('附件已达 $kReadingTimelineMaxAttachments 张上限。');
        break;
      }

      _inFlightRawIndices.add(candidate.rawImageIndex);
      late final PageImageExtractResult result;
      try {
        result = await _pageExtractor.extractCandidateBytes(
          context: rtContext,
          candidate: candidate,
        );
      } finally {
        _inFlightRawIndices.remove(candidate.rawImageIndex);
      }
      if (_isDisposedOrDiscarded || !mounted || seq != _extractSeq) return;

      if (!result.isSuccess) {
        failedPages.add(candidate.originalPage);
        continue;
      }

      try {
        if (_isDisposedOrDiscarded || !mounted || seq != _extractSeq) return;
        final draft = await _manager.stageImageBytes(
          sessionId: _stagingSessionId,
          bytes: result.bytes!,
          sourceType: AttachmentSourceType.readerPage,
          sourcePage: candidate.originalPage,
          sourceSide: candidate.side,
        );
        if (_isDisposedOrDiscarded || !mounted || seq != _extractSeq) return;
        setState(() {
          _readerStagedAttachmentIdsByRawIdx[candidate.rawImageIndex] =
              draft.attachmentId;
          _attachments.add(
            _EditableAttachmentItem(
              media: TimelineMediaItem.fromStagedDraft(draft, _manager),
              editDirective: AddStagedAttachment(draft),
              stagedDraft: draft,
            ),
          );
          _lastDirtyState = _hasUnsavedChanges;
        });
        addedCount++;
      } on ReadingTimelineException catch (e) {
        otherErrors.add(e.message);
      } catch (e) {
        otherErrors.add('第 ${candidate.originalPage} 页暂存失败：$e');
      }
    }

    if (_isDisposedOrDiscarded || !mounted || seq != _extractSeq) return;
    final notices = <String>[];
    if (failedPages.isNotEmpty) {
      final pageText = failedPages.map((p) => 'P$p').join('、');
      notices.add(
        addedCount > 0
            ? '$pageText 下载、解密或解码失败，其余 $addedCount 页已成功添加。'
            : '$pageText 下载、解密或解码失败，你仍可保存纯文字或手动添加图片。',
      );
    }
    if (duplicateSkippedPages.isNotEmpty) {
      notices.add('已跳过重复页码：P${duplicateSkippedPages.join('、P')}。');
    }
    notices.addAll(otherErrors);

    setState(() {
      _isExtractingPage = false;
      _pageCaptureWarning = notices.isEmpty ? null : notices.join('\n');
    });
  }

  @override
  void dispose() {
    _isDisposedOrDiscarded = true;
    _extractSeq++;
    _inFlightRawIndices.clear();
    _contentController.removeListener(_handleTextChanged);
    _cleanupStagingIfNeeded();
    _contentController.dispose();
    _customPageController.dispose();
    super.dispose();
  }

  void _cleanupStagingIfNeeded() {
    if (_savedSuccessfully || _stagingCleanedUp) return;
    _stagingCleanedUp = true;
    if (!_manager.isInitialized) return;
    unawaited(_manager.cancelStagingSession(_stagingSessionId));
  }

  Future<void> _pickAndStageImages() async {
    if (_isSaving || _isPicking || _isStaging || _isExtractingPage) return;
    final remaining = kReadingTimelineMaxAttachments - _attachments.length;
    if (remaining <= 0) {
      setState(() {
        _errorMessage =
            '每条记录最多只能附带 $kReadingTimelineMaxAttachments 张图片。';
      });
      return;
    }

    setState(() {
      _isPicking = true;
      _errorMessage = null;
    });

    try {
      final List<PickedTimelineAttachmentSource> pickedSources;
      final useDirectLocalOverride =
          widget.pickImagePathsOverride != null &&
          widget.backgroundItemsLoader == null &&
          widget.imageFavoritesLoader == null;

      if (_comicContext.hasPairedComicReference && !useDirectLocalOverride) {
        pickedSources = await ThreeSourceAttachmentPicker.pickForComic(
          context,
          sourceKey: _comicContext.sourceKey!,
          comicId: _comicContext.comicId!,
          remainingSlots: remaining,
          backgroundItemsLoader: widget.backgroundItemsLoader,
          imageFavoritesLoader: widget.imageFavoritesLoader,
          favoriteBytesResolver: widget.favoriteBytesResolver,
          localFilePathsPicker: widget.pickImagePathsOverride,
        );
      } else if (widget.pickImagePathsOverride != null) {
        final paths = await widget.pickImagePathsOverride!.call();
        pickedSources = paths
            .map(PickedLocalFilePathSource.new)
            .toList(growable: false);
      } else {
        final selected = await selectMultipleFiles(
          ext: const ['jpg', 'jpeg', 'png', 'webp', 'gif'],
        );
        pickedSources = selected
            .map((e) => PickedLocalFilePathSource(e.path))
            .toList(growable: false);
      }
      if (!mounted || pickedSources.isEmpty) {
        return;
      }

      setState(() {
        _isPicking = false;
        _isStaging = true;
      });

      final toProcess = pickedSources.take(remaining).toList(growable: false);
      final skippedCount = pickedSources.length - toProcess.length;
      final errors = <String>[];

      for (final source in toProcess) {
        try {
          final StagedAttachmentDraft draft;
          switch (source) {
            case PickedLocalFilePathSource(:final filePath):
              draft = await _manager.stageImageFile(
                sessionId: _stagingSessionId,
                sourceFilePath: filePath,
                sourceType: AttachmentSourceType.localPick,
              );
            case PickedMemoryBytesSource(:final bytes):
              draft = await _manager.stageImageBytes(
                sessionId: _stagingSessionId,
                bytes: bytes,
                sourceType: AttachmentSourceType.localPick,
              );
          }
          if (!mounted) return;
          setState(() {
            _attachments.add(
              _EditableAttachmentItem(
                media: TimelineMediaItem.fromStagedDraft(draft, _manager),
                editDirective: AddStagedAttachment(draft),
                stagedDraft: draft,
              ),
            );
          });
        } on ReadingTimelineException catch (e) {
          errors.add(e.message);
        } catch (e) {
          errors.add(e.toString());
        }
      }

      if (!mounted) return;
      if (skippedCount > 0) {
        errors.add(
          '超出上限，已忽略多余的 $skippedCount 张图片（最多 $kReadingTimelineMaxAttachments 张）。',
        );
      }
      if (errors.isNotEmpty) {
        setState(() {
          _errorMessage = errors.join('\n');
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = '选择图片失败：$e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isPicking = false;
          _isStaging = false;
        });
      }
    }
  }

  void _removeAttachmentAt(int index) {
    if (_isSaving || index < 0 || index >= _attachments.length) return;
    setState(() {
      final removed = _attachments.removeAt(index);
      _readerStagedAttachmentIdsByRawIdx.removeWhere(
        (_, id) => id == removed.media.id,
      );
      if (_readerStagedAttachmentIdsByRawIdx.isEmpty) {
        _attachCurrentPage = false;
        _pageCaptureWarning = null;
      }
      _errorMessage = null;
      _lastDirtyState = _hasUnsavedChanges;
    });
  }

  Future<void> _submit() async {
    if (_isSaving || _isStaging || _isExtractingPage) return;
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final ReadingEntry savedEntry;
      final hasPairedComic = _comicContext.hasPairedComicReference;
      if (_isEditing) {
        final existing = widget.existingEntry!;
        savedEntry = await _manager.updateEntry(
          UpdateReadingEntryInput(
            entryId: existing.entryId,
            expectedRecordType: existing.recordType,
            content: _contentController.text,
            rating: hasPairedComic ? _rating : null,
            attachments: _attachments
                .map((e) => e.editDirective)
                .toList(growable: false),
            progressUpdate: _progressUpdate,
            tagDrafts: _selectedTags
                .map((e) => e.toDraftItem())
                .toList(growable: false),
          ),
        );
      } else {
        savedEntry = await _manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: _contentController.text,
            rating: hasPairedComic ? _rating : null,
            comicContext: _comicContext,
            attachments: _attachments
                .map((e) => e.stagedDraft)
                .whereType<StagedAttachmentDraft>()
                .toList(growable: false),
            tagDrafts: _selectedTags
                .map((e) => e.toDraftItem())
                .toList(growable: false),
          ),
        );
      }

      _savedSuccessfully = true;
      if (mounted) {
        Navigator.of(context).pop(savedEntry);
      }
    } on ReadingTimelineException catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.message;
          _isSaving = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = '保存失败：$e';
          _isSaving = false;
        });
      }
    }
  }

  String _pageTitle() => _isEditing ? '编辑记录'.tl : '写记录'.tl;

  String _contentHint() =>
      _comicContext.hasPairedComicReference ? '写下想法、吐槽或作品评价…'.tl : '写下此刻的想法或随记…'.tl;

  List<Widget> _buildFormChildren(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final locationLabel = buildChapterPageDisplayLabel(_comicContext);
    final hasPairedComic = _comicContext.hasPairedComicReference;
    final showReaderControls = !_isEditing && widget.readerContext != null;
    final canAddMore =
        _attachments.length < kReadingTimelineMaxAttachments &&
        !_isSaving &&
        !_isPicking &&
        !_isStaging &&
        !_isExtractingPage;

    return [
      if (hasPairedComic) ...[
        Row(
          children: [
            Icon(Icons.menu_book_outlined, size: 16, color: scheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                _comicContext.comicTitleSnapshot ?? _comicContext.comicId!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        if (_isEditing || locationLabel != null) const SizedBox(height: 6),
      ],
      if (_isEditing || locationLabel != null)
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (locationLabel != null)
              Container(
                key: const ValueKey('editor_progress_chip'),
                padding: const EdgeInsets.fromLTRB(8, 3, 4, 3),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.bookmark_outline,
                      size: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        locationLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Tooltip(
                      message: '清除阅读进度'.tl,
                      child: InkWell(
                        key: const ValueKey('clear_progress_button'),
                        borderRadius: BorderRadius.circular(10),
                        onTap: _isSaving ? null : _clearProgress,
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.close,
                            size: 14,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (_isEditing)
              Text(
                '创建于 ${formatTimelineTimestamp(widget.existingEntry!.createdAt)}',
                style: textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      if (_errorMessage != null) ...[
        const SizedBox(height: 10),
        Container(
          key: const ValueKey('editor_error_banner'),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline,
                size: 18,
                color: scheme.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _errorMessage!,
                  style: TextStyle(color: scheme.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
      ],
      if (showReaderControls) ...[
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(
              Icons.image_outlined,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '附加当前页原图'.tl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium,
              ),
            ),
            Switch.adaptive(
              key: const ValueKey('reader_attach_page_toggle'),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              value: _attachCurrentPage,
              onChanged: _isSaving ? null : _toggleAttachCurrentPage,
            ),
          ],
        ),
        if (_attachCurrentPage) ...[
          if (widget.readerContext!.candidates.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final c in widget.readerContext!.candidates)
                  FilterChip(
                    key: ValueKey('page_candidate_${c.rawImageIndex}'),
                    label: Text(c.displayLabel),
                    visualDensity: VisualDensity.compact,
                    selected: _currentAttachedRawIndices().contains(
                      c.rawImageIndex,
                    ),
                    onSelected: _isExtractingPage
                        ? null
                        : (_) => _toggleVisibleCandidate(c),
                  ),
              ],
            ),
          ],
          if (widget.readerContext!.totalOriginalPages > 0) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('reader_custom_pages_input'),
                    controller: _customPageController,
                    enabled: !_isSaving && !_isExtractingPage,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '物理原图页码 1-${widget.readerContext!.totalOriginalPages}（如 1, 3-5, 8）',
                      helperText: '按当前章节物理原图页码（1-based）获取，未缓存页将自动下载'.tl,
                      helperMaxLines: 2,
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _addCustomPhysicalPages(),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const ValueKey('reader_custom_pages_add_button'),
                  onPressed: (_isSaving || _isExtractingPage)
                      ? null
                      : _addCustomPhysicalPages,
                  child: Text('添加'.tl),
                ),
              ],
            ),
          ],
        ],
        if (_isExtractingPage) ...[
          const SizedBox(height: 6),
          const LinearProgressIndicator(minHeight: 2),
        ],
        if (_pageCaptureWarning != null) ...[
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('page_capture_warning_banner'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline,
                  size: 18,
                  color: scheme.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _pageCaptureWarning!,
                    style: TextStyle(color: scheme.onSecondaryContainer),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
      if (hasPairedComic) ...[
        const SizedBox(height: 6),
        ReviewStarRatingInput(
          value: _rating,
          onChanged: (next) {
            setState(() {
              _rating = next;
              _errorMessage = null;
              _lastDirtyState = _hasUnsavedChanges;
            });
          },
        ),
      ],
      const SizedBox(height: 10),
      TextField(
        key: const ValueKey('entry_content_field'),
        controller: _contentController,
        maxLines: null,
        minLines: 4,
        enabled: !_isSaving,
        decoration: InputDecoration(
          labelText: '正文内容'.tl,
          hintText: _contentHint(),
          alignLabelWithHint: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Text(
            '附件 (${_attachments.length}/$kReadingTimelineMaxAttachments)',
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const Spacer(),
          OutlinedButton.icon(
            key: const ValueKey('add_attachment_button'),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
            onPressed: canAddMore ? _pickAndStageImages : null,
            icon: _isStaging
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add_photo_alternate_outlined, size: 17),
            label: Text(
              _attachments.length >= kReadingTimelineMaxAttachments
                  ? '已达上限'.tl
                  : '添加图片'.tl,
            ),
          ),
        ],
      ),
      if (_attachments.isNotEmpty) ...[
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: List.generate(_attachments.length, (index) {
            final item = _attachments[index];
            final path = item.media.resolvedAbsPath;
            final exists = path != null && File(path).existsSync();
            return Stack(
              key: ValueKey('editor_attachment_$index'),
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    final mediaList = _attachments
                        .map((e) => e.media)
                        .toList(growable: false);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TimelinePhotoViewerPage(
                          items: mediaList,
                          initialIndex: index,
                        ),
                      ),
                    );
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 96,
                      height: 96,
                      child: exists
                          ? Image.file(
                              File(path),
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                color: scheme.surfaceContainerHigh,
                                alignment: Alignment.center,
                                child: const Icon(Icons.broken_image_outlined),
                              ),
                            )
                          : Container(
                              color: scheme.surfaceContainerHigh,
                              alignment: Alignment.center,
                              child: const Icon(Icons.broken_image_outlined),
                            ),
                    ),
                  ),
                ),
                Positioned(
                  top: 4,
                  right: 4,
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.65),
                    shape: const CircleBorder(),
                    child: InkWell(
                      key: ValueKey('remove_attachment_$index'),
                      customBorder: const CircleBorder(),
                  onTap: _isSaving
                      ? null
                      : () => _removeAttachmentAt(index),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.close,
                      size: 15,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      }),
        ),
      ],
      const SizedBox(height: 12),
      _buildInlineTagStrip(context),
      if (_tagLimitWarning != null) ...[
        const SizedBox(height: 6),
        Text(
          _tagLimitWarning!,
          style: textTheme.bodySmall?.copyWith(color: scheme.error),
        ),
      ],
    ];
  }

  Widget _buildInlineTagStrip(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selectedNorms = _selectedTags.map((e) => e.normalizedName).toSet();
    final quickSuggestions = _availableTags
        .where((t) => !selectedNorms.contains(t.normalizedName))
        .take(5)
        .map(
          (t) => _DraftTagEntry(
            tagId: t.tagId,
            normalizedName: t.normalizedName,
            displayName: t.displayName,
          ),
        )
        .toList(growable: false);

    return Wrap(
      key: const ValueKey('editor_inline_tag_strip'),
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final tag in _selectedTags)
          FilterChip(
            key: ValueKey('editor_tag_chip_${tag.tagId ?? tag.normalizedName}'),
            label: Text(tag.displayName),
            selected: true,
            showCheckmark: true,
            selectedColor: scheme.primaryContainer,
            checkmarkColor: scheme.onPrimaryContainer,
            labelStyle: TextStyle(
              color: scheme.onPrimaryContainer,
              fontWeight: FontWeight.w500,
            ),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onSelected: _isSaving ? null : (_) => _toggleTagDraft(tag),
          ),
        for (final tag in quickSuggestions)
          FilterChip(
            key: ValueKey('editor_tag_chip_${tag.tagId ?? tag.normalizedName}'),
            label: Text(tag.displayName),
            selected: false,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onSelected: _isSaving ? null : (_) => _toggleTagDraft(tag),
          ),
        ActionChip(
          key: const ValueKey('editor_more_tags_button'),
          label: Text('更多 +'.tl),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onPressed: _isSaving ? null : _openTagPicker,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    _lastDirtyState = _hasUnsavedChanges;
    final scheme = Theme.of(context).colorScheme;
    final saveButton = FilledButton(
      key: const ValueKey('save_entry_button'),
      onPressed: (_isSaving || _isStaging || _isExtractingPage) ? null : _submit,
      child: _isSaving
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text('保存'.tl),
    );

    final bodyContent = SingleChildScrollView(
      key: const ValueKey('editor_scroll_view'),
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _buildFormChildren(context),
      ),
    );

    return PopScope(
      canPop:
          !_isSaving &&
          (_savedSuccessfully || _allowDiscardPop || !_hasUnsavedChanges),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _cleanupStagingIfNeeded();
        } else if (!_isSaving) {
          unawaited(_confirmAndDiscard());
        }
      },
      child: widget.isModal
          ? Material(
              color: scheme.surface,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                    child: Row(
                      children: [
                        TextButton(
                          key: const ValueKey('editor_close_button'),
                          onPressed: _isSaving
                              ? null
                              : () => Navigator.of(context).maybePop(),
                          child: Text('放弃'.tl),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            _pageTitle(),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 4),
                        saveButton,
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(child: bodyContent),
                ],
              ),
            )
          : Scaffold(
              appBar: AppBar(
                title: Text(_pageTitle()),
                actions: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: saveButton,
                  ),
                ],
              ),
              body: bodyContent,
            ),
    );
  }
}

class _DraftTagEntry {
  final String? tagId;
  final String normalizedName;
  final String displayName;

  const _DraftTagEntry({
    required this.tagId,
    required this.normalizedName,
    required this.displayName,
  });

  TagDraftItem toDraftItem() {
    final id = tagId;
    if (id != null) {
      return ExistingTagDraft(id);
    }
    return NewTagDraft(displayName);
  }
}

class _EditorTagPickerContent extends StatefulWidget {
  final List<ReadingTag> availableTags;
  final List<_DraftTagEntry> draftNewTags;
  final List<_DraftTagEntry> selectedTags;
  final bool Function(_DraftTagEntry tag, {void Function(String msg)? onLimit})
      onToggleTag;
  final bool Function(
    String rawDisplayName, {
    void Function(String msg)? onLimit,
  }) onCreateDraftTag;

  const _EditorTagPickerContent({
    required this.availableTags,
    required this.draftNewTags,
    required this.selectedTags,
    required this.onToggleTag,
    required this.onCreateDraftTag,
  });

  @override
  State<_EditorTagPickerContent> createState() =>
      _EditorTagPickerContentState();
}

class _EditorTagPickerContentState extends State<_EditorTagPickerContent> {
  final TextEditingController _searchController = TextEditingController();
  String? _limitMessage;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<_DraftTagEntry> _buildAllPool() {
    final seenNorms = <String>{};
    final pool = <_DraftTagEntry>[];
    for (final t in widget.availableTags) {
      if (seenNorms.add(t.normalizedName)) {
        pool.add(
          _DraftTagEntry(
            tagId: t.tagId,
            normalizedName: t.normalizedName,
            displayName: t.displayName,
          ),
        );
      }
    }
    for (final d in widget.draftNewTags) {
      if (seenNorms.add(d.normalizedName)) {
        pool.add(d);
      }
    }
    return pool;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final rawQuery = _searchController.text;
    final trimmed = rawQuery.trim();
    final normQuery = ReadingEntryValidator.normalizeTagKey(rawQuery);
    final pool = _buildAllPool();
    final filtered = normQuery.isEmpty
        ? pool
        : pool
            .where((t) => t.normalizedName.contains(normQuery))
            .toList(growable: false);
    final canCreate = trimmed.isNotEmpty &&
        trimmed.runes.length <= kReadingTimelineMaxTagNameLength &&
        !pool.any((t) => t.normalizedName == normQuery);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '选择标签'.tl,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: '关闭'.tl,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const ValueKey('tag_picker_search_input'),
            controller: _searchController,
            autofocus: true,
            maxLength: kReadingTimelineMaxTagNameLength,
            decoration: InputDecoration(
              hintText: '搜索或创建标签'.tl,
              isDense: true,
              counterText: '',
              prefixIcon: const Icon(Icons.search, size: 18),
              suffixIcon: rawQuery.isNotEmpty
                  ? IconButton(
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _limitMessage = null);
                      },
                      icon: const Icon(Icons.clear, size: 18),
                    )
                  : null,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() => _limitMessage = null),
          ),
        ),
        if (_limitMessage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _limitMessage!,
                style: textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ),
          ),
        const Divider(height: 1),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              if (canCreate)
                ListTile(
                  key: const ValueKey('tag_picker_create_option'),
                  dense: true,
                  leading: Icon(
                    Icons.add_circle_outline,
                    color: scheme.primary,
                    size: 20,
                  ),
                  title: Text(
                    '创建 $trimmed',
                    style: textTheme.bodyMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    final created = widget.onCreateDraftTag(
                      trimmed,
                      onLimit: (msg) => setState(() => _limitMessage = msg),
                    );
                    if (created && mounted) {
                      Navigator.of(context).pop();
                    }
                  },
                ),
              if (filtered.isEmpty && !canCreate)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      '暂无匹配标签'.tl,
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else
                for (final tag in filtered)
                  Builder(
                    builder: (context) {
                      final isSelected = widget.selectedTags.any(
                        (s) =>
                            (tag.tagId != null && s.tagId == tag.tagId) ||
                            s.normalizedName == tag.normalizedName,
                      );
                      return ListTile(
                        key: ValueKey(
                          'tag_picker_item_${tag.tagId ?? tag.normalizedName}',
                        ),
                        dense: true,
                        leading: Icon(
                          isSelected
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          size: 20,
                          color: isSelected
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        title: Text(
                          tag.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () {
                          widget.onToggleTag(
                            tag,
                            onLimit: (msg) =>
                                setState(() => _limitMessage = msg),
                          );
                          setState(() {});
                        },
                      );
                    },
                  ),
            ],
          ),
        ),
      ],
    );
  }
}
