import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/app_page_route.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/tablet_dual_pane.dart';

/// Returns `true` when [context] resides inside a panel-local dual-pane scope
/// (either via [PaneScope], [TabletDualPaneController], or a nested navigator
/// whose render box is narrower than the root navigator).
bool isDualPaneScopedContext(BuildContext context) {
  if (PaneScope.maybeOf(context) != null) {
    return true;
  }
  final dualActive = DesktopManager.instance.isWorkspaceShellMounted
      ? TabletDualPaneController.isDualPaneUIActive
      : TabletDualPaneController.enabled;
  if (dualActive) {
    return true;
  }
  final localNav = Navigator.maybeOf(context, rootNavigator: false);
  final rootNav = Navigator.maybeOf(context, rootNavigator: true);
  if (localNav != null && rootNav != null && !identical(localNav, rootNav)) {
    final localBox = localNav.context.findRenderObject() as RenderBox?;
    final rootBox = rootNav.context.findRenderObject() as RenderBox?;
    if (localBox != null &&
        rootBox != null &&
        localBox.hasSize &&
        rootBox.hasSize &&
        localBox.size.width < rootBox.size.width * 0.85) {
      return true;
    }
  }
  return false;
}

/// Resolves the physical available viewport size of the local panel hosting [context].
///
/// Prefers the nearest local [Overlay] or [Navigator] render box over global
/// [MediaQuery.sizeOf] so narrow dual-pane modals adapt to their own pane.
Size resolveReadingTimelineModalViewportSize(BuildContext context) {
  final overlayBox =
      Overlay.maybeOf(context, rootOverlay: false)?.context.findRenderObject()
          as RenderBox?;
  if (overlayBox != null && overlayBox.hasSize && overlayBox.size.width > 0) {
    return overlayBox.size;
  }
  final navBox =
      Navigator.maybeOf(context, rootNavigator: false)?.context.findRenderObject()
          as RenderBox?;
  if (navBox != null && navBox.hasSize && navBox.size.width > 0) {
    return navBox.size;
  }
  return MediaQuery.sizeOf(context);
}

/// Opens [ComicPage] inside the triggering pane's local [Navigator] when in
/// dual-pane mode, preserving single-pane [TabRouter.openComic] otherwise.
Future<void> openComicDetailFromTimeline(
  BuildContext context, {
  required String sourceKey,
  required String comicId,
  String? title,
  String? cover,
}) async {
  if (sourceKey == 'local') return;
  if (isDualPaneScopedContext(context)) {
    final localNav = Navigator.maybeOf(context, rootNavigator: false);
    if (localNav != null) {
      await localNav.push(
        AppPageRoute(
          builder: (_) => ComicPage(
            id: comicId,
            sourceKey: sourceKey,
            title: title,
            cover: cover,
          ),
        ),
      );
      return;
    }
  }
  TabRouter.openComic(
    id: comicId,
    sourceKey: sourceKey,
    title: title,
    cover: cover,
    fallbackContext: context,
  );
}

/// Formats a timestamp as `YYYY-MM-DD HH:mm` in local time for display.
String formatTimelineTimestamp(DateTime utcOrLocal) {
  final dt = utcOrLocal.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}

/// Human-readable Chinese label for [ReadingRecordType].
///
/// Historically created `moment` and `pageNote` records are both presented
/// as unified personal records (`个人记录`).
String readingRecordTypeLabel(ReadingRecordType type) {
  return switch (type) {
    ReadingRecordType.moment || ReadingRecordType.pageNote => '个人记录'.tl,
    ReadingRecordType.review => '整本评价'.tl,
  };
}

/// Builds a concise display-only chapter / 1-based page label for an entry, or `null` if absent.
String? buildChapterPageDisplayLabel(ComicChapterContext ctx) {
  final parts = <String>[];
  final chapterTitle = ctx.chapterTitleSnapshot?.trim();
  if (chapterTitle != null && chapterTitle.isNotEmpty) {
    parts.add(chapterTitle);
  } else if (ctx.chapterIndex != null) {
    if (ctx.chapterGroup != null) {
      parts.add('第 ${ctx.chapterGroup} 组 · 第 ${ctx.chapterIndex} 话');
    } else {
      parts.add('第 ${ctx.chapterIndex} 话');
    }
  }
  if (ctx.page != null) {
    parts.add('第 ${ctx.page} 页');
  }
  if (parts.isEmpty) return null;
  return parts.join(' · ');
}

/// Opens a panel-local context menu for editing or deleting a timeline entry
/// on long-press or secondary mouse click.
Future<void> showReadingEntryActionMenu(
  BuildContext context, {
  Offset? globalPosition,
  VoidCallback? onEdit,
  VoidCallback? onDelete,
}) async {
  if (onEdit == null && onDelete == null) return;
  final overlayObj = Overlay.maybeOf(
    context,
    rootOverlay: false,
  )?.context.findRenderObject();
  if (overlayObj is! RenderBox || !overlayObj.hasSize) return;

  final Offset anchorGlobal;
  if (globalPosition != null) {
    anchorGlobal = globalPosition;
  } else {
    final targetBox = context.findRenderObject() as RenderBox?;
    if (targetBox != null && targetBox.hasSize) {
      anchorGlobal = targetBox.localToGlobal(
        targetBox.size.center(Offset.zero),
      );
    } else {
      anchorGlobal = overlayObj.localToGlobal(
        overlayObj.size.center(Offset.zero),
      );
    }
  }

  final localPos = overlayObj.globalToLocal(anchorGlobal);
  final position = RelativeRect.fromRect(
    Rect.fromLTWH(localPos.dx, localPos.dy, 1, 1),
    Offset.zero & overlayObj.size,
  );
  final scheme = Theme.of(context).colorScheme;

  final action = await showMenu<String>(
    context: context,
    useRootNavigator: false,
    position: position,
    items: [
      if (onEdit != null)
        PopupMenuItem<String>(
          key: ValueKey('entry_menu_edit'),
          value: 'edit',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.edit_outlined, size: 18),
              SizedBox(width: 8),
              Text('编辑'.tl),
            ],
          ),
        ),
      if (onDelete != null)
        PopupMenuItem<String>(
          key: const ValueKey('entry_menu_delete'),
          value: 'delete',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.delete_outline, size: 18, color: scheme.error),
              const SizedBox(width: 8),
              Text('删除'.tl, style: TextStyle(color: scheme.error)),
            ],
          ),
        ),
    ],
  );

  if (action == 'edit') {
    onEdit?.call();
  } else if (action == 'delete') {
    onDelete?.call();
  }
}

/// Shows a confirmation dialog displaying reply and attachment impact before deleting an entry.
Future<bool> showDeleteReadingEntryConfirmDialog(
  BuildContext context,
  ReadingEntry entry,
) async {
  final attachmentCount = entry.attachments.length;
  final replyCount = entry.replyCount;

  final impactParts = <String>[];
  if (attachmentCount > 0) {
    impactParts.add('$attachmentCount 张附件图片');
  }
  if (replyCount > 0) {
    impactParts.add('$replyCount 条回复');
  }

  final message = impactParts.isEmpty
      ? '确认删除这条记录吗？此操作无法撤销。'.tl
      : '确认删除这条记录吗？\n\n将同时删除关联的 ${impactParts.join(' 和 ')}，此操作无法撤销。'.tl;

  final confirmed = await showDialog<bool>(
    context: context,
    useRootNavigator: false,
    builder: (dialogContext) {
      return AlertDialog(
        title: Text('删除阅读记录'.tl),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('确认删除'.tl),
          ),
        ],
      );
    },
  );
  return confirmed ?? false;
}

/// Executes [manager.deleteEntry] after explicit confirmation and surfaces errors cleanly.
Future<bool> confirmAndDeleteReadingEntry(
  BuildContext context, {
  required ReadingTimelineManager manager,
  required ReadingEntry entry,
}) async {
  final confirmed = await showDeleteReadingEntryConfirmDialog(context, entry);
  if (!confirmed) return false;
  try {
    await manager.deleteEntry(entry.entryId);
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('删除失败：$e')));
    }
    return false;
  }
}

/// Outcome of [confirmAndDeleteMixedTimelineItems], preserving failure state
/// so the caller can keep selection mode active when any deletion fails.
class MixedBatchDeleteResult {
  final int deletedEntryCount;
  final int deletedReplyCount;
  final bool hadFailures;
  final bool cancelled;

  const MixedBatchDeleteResult({
    this.deletedEntryCount = 0,
    this.deletedReplyCount = 0,
    this.hadFailures = false,
    this.cancelled = false,
  });

  int get totalDeleted => deletedEntryCount + deletedReplyCount;
}

/// Shows batch delete confirmation with aggregated impact counts and deletes
/// each entry through [ReadingTimelineManager.deleteEntry] (preserving DB
/// transactions, attachment outbox cleanup, and mutex serialization).
Future<int> confirmAndDeleteReadingEntries(
  BuildContext context, {
  required ReadingTimelineManager manager,
  required List<ReadingEntry> entries,
}) async {
  final result = await confirmAndDeleteMixedTimelineItems(
    context,
    manager: manager,
    entries: entries,
    replies: const [],
  );
  return result.deletedEntryCount;
}

/// Shows unified batch delete confirmation for selected entries and/or replies
/// inside the current panel (`useRootNavigator: false`), then executes deletes
/// strictly serially: entries first, skipping cascaded replies, then remaining
/// replies (ignoring already-cleaned ancestors).
Future<MixedBatchDeleteResult> confirmAndDeleteMixedTimelineItems(
  BuildContext context, {
  required ReadingTimelineManager manager,
  required List<ReadingEntry> entries,
  required List<({String replyId, String entryId})> replies,
}) async {
  if (entries.isEmpty && replies.isEmpty) {
    return const MixedBatchDeleteResult(cancelled: true);
  }

  final selectedEntryIds = entries.map((e) => e.entryId).toSet();
  final cascadedReplyCount = replies
      .where((r) => selectedEntryIds.contains(r.entryId))
      .length;
  final independentReplyCount = replies.length - cascadedReplyCount;

  final totalAttachments = entries.fold<int>(
    0,
    (sum, e) => sum + e.attachments.length,
  );
  final totalEntryReplies = entries.fold<int>(
    0,
    (sum, e) => sum + e.replyCount,
  );
  final impactParts = <String>[];
  if (totalAttachments > 0) {
    impactParts.add('$totalAttachments 张附件图片');
  }
  if (totalEntryReplies > 0) {
    impactParts.add('$totalEntryReplies 条回复');
  }

  late final String title;
  late final String message;

  if (replies.isEmpty) {
    title = '批量删除阅读记录'.tl;
    message = impactParts.isEmpty
        ? '确认删除选中的 ${entries.length} 条记录吗？此操作无法撤销。'
        : '确认删除选中的 ${entries.length} 条记录吗？\n\n将同时删除关联的 ${impactParts.join(' 和 ')}，此操作无法撤销。'.tl;
  } else if (entries.isEmpty) {
    title = '批量删除回复'.tl;
    message =
        '确认删除选中的 ${replies.length} 条回复吗？\n\n'
        '其中包含子回复的条目将保留“已删除的回复”占位以维持对话结构，所属主记录不会被删除。'.tl;
  } else {
    title = '批量删除记录与回复'.tl;
    final buffer = StringBuffer(
      '已选 ${entries.length} 条记录和 ${replies.length} 条回复，确认删除吗？\n\n',
    );
    if (cascadedReplyCount > 0) {
      buffer.write(
        '其中 $cascadedReplyCount 条回复属于已选记录，将随对应记录级联删除一并清理，不会重复单独删除。',
      );
    }
    if (independentReplyCount > 0) {
      if (cascadedReplyCount > 0) buffer.write('\n');
      buffer.write(
        '其余 $independentReplyCount 条独立回复若包含子回复，将保留“已删除的回复”占位，所属主记录不会被删除。',
      );
    }
    if (impactParts.isNotEmpty) {
      buffer.write('\n同时将清理已选记录关联的 ${impactParts.join(' 和 ')}。');
    }
    buffer.write('\n此操作无法撤销。'.tl);
    message = buffer.toString();
  }

  final confirmed = await showDialog<bool>(
    context: context,
    useRootNavigator: false,
    builder: (dialogContext) {
      return AlertDialog(
        key: const ValueKey('batch_delete_confirm_dialog'),
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('确认删除'.tl),
          ),
        ],
      );
    },
  );
  if (confirmed != true) {
    return const MixedBatchDeleteResult(cancelled: true);
  }

  final deletedEntryIds = <String>{};
  var deletedReplyCount = 0;
  var hadFailures = false;
  Object? lastError;

  // 1. Serially delete selected entries first.
  for (final entry in entries) {
    try {
      await manager.deleteEntry(entry.entryId);
      deletedEntryIds.add(entry.entryId);
    } catch (e) {
      hadFailures = true;
      lastError = e;
    }
  }

  // 2. Skip replies whose parent entry was already deleted in step 1.
  final remainingReplies = replies
      .where((r) => !deletedEntryIds.contains(r.entryId))
      .toList(growable: false);

  // 3. Serially delete remaining replies; ignore already-cleaned ancestors.
  for (final reply in remainingReplies) {
    try {
      await manager.deleteReply(
        entryId: reply.entryId,
        replyId: reply.replyId,
      );
      deletedReplyCount++;
    } on ReadingTimelineException catch (e) {
      if (e.code == ReadingTimelineErrorCode.replyNotFound) {
        deletedReplyCount++;
      } else {
        hadFailures = true;
        lastError = e;
      }
    } catch (e) {
      hadFailures = true;
      lastError = e;
    }
  }

  final totalDeleted = deletedEntryIds.length + deletedReplyCount;
  if (hadFailures && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          totalDeleted > 0
              ? '已删除 $totalDeleted 项，部分删除失败：$lastError'
              : '批量删除失败：$lastError',
        ),
      ),
    );
  }

  return MixedBatchDeleteResult(
    deletedEntryCount: deletedEntryIds.length,
    deletedReplyCount: deletedReplyCount,
    hadFailures: hadFailures,
  );
}

sealed class ReaderJumpResolution {
  const ReaderJumpResolution();
}

final class ResolvedReaderJumpTarget extends ReaderJumpResolution {
  final String comicId;
  final String sourceKey;
  final int? initialEp;
  final int? initialGroup;
  final int? initialPage;

  const ResolvedReaderJumpTarget({
    required this.comicId,
    required this.sourceKey,
    this.initialEp,
    this.initialGroup,
    this.initialPage,
  });
}

final class UnavailableReaderJump extends ReaderJumpResolution {
  final String message;

  const UnavailableReaderJump(this.message);
}

/// Resolves validated `ReaderWithLoading` arguments for a timeline entry and checks source/local availability.
ReaderJumpResolution resolveReaderJumpTarget(
  ReadingEntry entry, {
  bool Function(String sourceKey)? sourceExists,
  LocalComic? Function(String comicId, ComicType type)? localComicFinder,
}) {
  final ctx = entry.comicContext;
  if (!ctx.hasPairedComicReference) {
    return UnavailableReaderJump('该记录未关联作品，无法跳转阅读器。'.tl);
  }
  final sourceKey = ctx.sourceKey!;
  final comicId = ctx.comicId!;

  if (sourceKey == 'local') {
    final local = localComicFinder != null
        ? localComicFinder(comicId, ComicType.local)
        : LocalManager().find(comicId, ComicType.local);
    if (local == null) {
      return UnavailableReaderJump('未找到该本地漫画，可能已被删除。'.tl);
    }
  } else {
    final available = sourceExists != null
        ? sourceExists(sourceKey)
        : ComicSource.find(sourceKey) != null;
    if (!available) {
      return UnavailableReaderJump('漫画源 "$sourceKey" 未安装或已禁用，无法跳转阅读。');
    }
  }

  return ResolvedReaderJumpTarget(
    comicId: comicId,
    sourceKey: sourceKey,
    initialEp: ctx.chapterIndex,
    initialGroup: ctx.chapterGroup,
    initialPage: ctx.page,
  );
}

/// Jumps back into [ReaderWithLoading] at the entry's recorded chapter/group/1-based page.
Future<void> openTimelineEntryInReader(
  BuildContext context,
  ReadingEntry entry, {
  bool Function(String sourceKey)? sourceExists,
  LocalComic? Function(String comicId, ComicType type)? localComicFinder,
  void Function(ResolvedReaderJumpTarget target)? onNavigateOverride,
}) async {
  final resolution = resolveReaderJumpTarget(
    entry,
    sourceExists: sourceExists,
    localComicFinder: localComicFinder,
  );
  switch (resolution) {
    case UnavailableReaderJump(:final message):
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
      return;
    case ResolvedReaderJumpTarget():
      if (onNavigateOverride != null) {
        onNavigateOverride(resolution);
        return;
      }
      Widget builder() => ReaderWithLoading(
        id: resolution.comicId,
        sourceKey: resolution.sourceKey,
        initialEp: resolution.initialEp,
        initialGroup: resolution.initialGroup,
        initialPage: resolution.initialPage,
      );
      final localNav = Navigator.maybeOf(context, rootNavigator: false);
      if (isDualPaneScopedContext(context) && localNav != null) {
        await localNav.push(AppPageRoute(builder: (_) => builder()));
      } else if (App.rootNavigatorKey.currentContext != null) {
        App.rootContext.to(builder);
      } else if (context.mounted && localNav != null) {
        await localNav.push(MaterialPageRoute(builder: (_) => builder()));
      }
  }
}

/// Shows a panel-local dialog (`useRootNavigator: false`) to edit [reply.content].
///
/// Validates non-empty trimmed content, updates via [ReadingTimelineManager.editReply],
/// and returns `true` if the edit succeeded.
Future<bool> showEditReadingReplyDialog(
  BuildContext context, {
  required ReadingReply reply,
  required ReadingTimelineManager manager,
}) async {
  final updated = await showDialog<bool>(
    context: context,
    useRootNavigator: false,
    builder: (_) => _EditReadingReplyDialog(
      reply: reply,
      manager: manager,
    ),
  );
  return updated == true;
}

/// Shows a panel-local delete confirmation (`useRootNavigator: false`) and
/// deletes [reply.replyId] via [ReadingTimelineManager.deleteReply].
///
/// Leaf replies are hard-deleted (cleaning empty soft-deleted ancestors);
/// replies with active children are soft-deleted while preserving tree structure.
Future<bool> confirmAndDeleteReadingReply(
  BuildContext context, {
  required ReadingTimelineManager manager,
  required String entryId,
  required ReadingReply reply,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    useRootNavigator: false,
    builder: (dialogContext) => AlertDialog(
      key: ValueKey('delete_reply_confirm_dialog_${reply.replyId}'),
      scrollable: true,
      title: Text('删除回复'.tl),
      content: Text(
        '确认删除这条回复吗？若包含子回复，将保留“此回复已删除”占位以维持对话结构。'.tl,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text('取消'.tl),
        ),
        FilledButton(
          key: ValueKey('confirm_delete_reply_${reply.replyId}'),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
            foregroundColor: Theme.of(dialogContext).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text('确认删除'.tl),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  try {
    await manager.deleteReply(
      entryId: entryId,
      replyId: reply.replyId,
    );
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('删除失败：$e')));
    }
    return false;
  }
}

class _EditReadingReplyDialog extends StatefulWidget {
  final ReadingReply reply;
  final ReadingTimelineManager manager;

  const _EditReadingReplyDialog({
    required this.reply,
    required this.manager,
  });

  @override
  State<_EditReadingReplyDialog> createState() =>
      _EditReadingReplyDialogState();
}

class _EditReadingReplyDialogState extends State<_EditReadingReplyDialog> {
  late final TextEditingController _controller;
  String? _errorText;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.reply.content);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_isSaving) return;
    if (_controller.text.trim().isEmpty) {
      setState(() => _errorText = '回复内容不能为空'.tl);
      return;
    }
    setState(() {
      _isSaving = true;
      _errorText = null;
    });
    try {
      await widget.manager.editReply(
        replyId: widget.reply.replyId,
        content: _controller.text,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on ReadingTimelineException catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorText = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorText = '修改失败：$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: ValueKey('edit_reply_dialog_${widget.reply.replyId}'),
      scrollable: true,
      title: Text('编辑回复'.tl),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: TextField(
          key: ValueKey('edit_reply_field_${widget.reply.replyId}'),
          controller: _controller,
          autofocus: true,
          enabled: !_isSaving,
          maxLines: 4,
          minLines: 2,
          decoration: InputDecoration(
            hintText: '输入回复内容…'.tl,
            errorText: _errorText,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: Text('取消'.tl),
        ),
        FilledButton(
          key: ValueKey('save_reply_edit_${widget.reply.replyId}'),
          onPressed: _isSaving ? null : _save,
          child: Text('保存'.tl),
        ),
      ],
    );
  }
}
