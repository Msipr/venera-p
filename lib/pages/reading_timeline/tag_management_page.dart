import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';

/// Dedicated management page for custom Reading Timeline tags.
class TagManagementPage extends StatefulWidget {
  final ReadingTimelineManager? manager;

  const TagManagementPage({super.key, this.manager});

  @override
  State<TagManagementPage> createState() => _TagManagementPageState();
}

class _TagManagementPageState extends State<TagManagementPage> {
  final TextEditingController _createController = TextEditingController();
  late final ReadingTimelineManager _manager;
  List<ReadingTag> _tags = const [];
  String? _createError;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _manager = widget.manager ?? ReadingTimelineManager.instance;
    _manager.addListener(_reloadTags);
    _reloadTags();
  }

  @override
  void dispose() {
    _manager.removeListener(_reloadTags);
    _createController.dispose();
    super.dispose();
  }

  void _reloadTags() {
    if (!mounted) return;
    setState(() {
      _tags = _manager.listTags();
    });
  }

  Future<void> _createTag() async {
    if (_creating) return;
    final raw = _createController.text;
    try {
      ReadingEntryValidator.validateTagDisplayName(raw);
    } on ReadingTimelineException catch (e) {
      setState(() {
        _createError = e.code == ReadingTimelineErrorCode.emptyTagName
            ? '标签名不能为空'.tl
            : '标签名最多 $kReadingTimelineMaxTagNameLength 个字符';
      });
      return;
    }

    setState(() {
      _creating = true;
      _createError = null;
    });
    try {
      final result = await _manager.createOrReuseTag(raw);
      if (!mounted) return;
      _createController.clear();
      _reloadTags();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.created
                ? '已创建标签“${result.tag.displayName}”'
                : '标签“${result.tag.displayName}”已存在',
          ),
        ),
      );
    } on ReadingTimelineException catch (e) {
      if (!mounted) return;
      setState(() {
        _createError = e.message;
      });
    } finally {
      if (mounted) {
        setState(() => _creating = false);
      }
    }
  }

  Future<void> _renameTag(ReadingTag tag) async {
    final renamed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (_) => _RenameTagDialog(
        initialName: tag.displayName,
        onConfirm: (next) => _manager.renameTag(tagId: tag.tagId, displayName: next),
      ),
    );
    if (renamed == true && mounted) {
      _reloadTags();
    }
  }

  Future<void> _deleteTag(ReadingTag tag) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: Text('删除标签'.tl),
        content: Text(
          '确定删除标签“${tag.displayName}”吗？\n'
          '当前关联 ${tag.entryCount} 条记录，删除标签不会删除任何记录、正文、图片、评分或阅读进度。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            key: const ValueKey('delete_tag_confirm_button'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('删除'.tl),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _manager.deleteTag(tag.tagId);
    if (mounted) {
      _reloadTags();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text('标签管理'.tl)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('tag_create_input'),
                    controller: _createController,
                    maxLength: kReadingTimelineMaxTagNameLength,
                    decoration: InputDecoration(
                      hintText: '输入新标签名称'.tl,
                      errorText: _createError,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) {
                      if (_createError != null) {
                        setState(() => _createError = null);
                      }
                    },
                    onSubmitted: (_) => _createTag(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const ValueKey('tag_create_submit_button'),
                  onPressed: _creating ? null : _createTag,
                  child: Text('新建'.tl),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _tags.isEmpty
                ? Center(
                    child: Text(
                      '暂无自定义标签'.tl,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: _tags.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final tag = _tags[index];
                      return ListTile(
                        key: ValueKey('tag_manage_tile_${tag.tagId}'),
                        onTap: () => Navigator.of(context).pop(tag),
                        leading: Icon(
                          Icons.label_outline,
                          color: scheme.onSurfaceVariant,
                          size: 20,
                        ),
                        title: Text(
                          tag.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('${tag.entryCount} 条记录'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: ValueKey('rename_tag_${tag.tagId}'),
                              tooltip: '重命名'.tl,
                              onPressed: () => _renameTag(tag),
                              icon: const Icon(Icons.edit_outlined, size: 20),
                            ),
                            IconButton(
                              key: ValueKey('delete_tag_${tag.tagId}'),
                              tooltip: '删除'.tl,
                              onPressed: () => _deleteTag(tag),
                              icon: const Icon(Icons.delete_outline, size: 20),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _RenameTagDialog extends StatefulWidget {
  final String initialName;
  final Future<ReadingTag> Function(String nextName) onConfirm;

  const _RenameTagDialog({
    required this.initialName,
    required this.onConfirm,
  });

  @override
  State<_RenameTagDialog> createState() => _RenameTagDialogState();
}

class _RenameTagDialogState extends State<_RenameTagDialog> {
  late final TextEditingController _controller;
  String? _errorText;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.onConfirm(_controller.text);
      if (mounted) Navigator.of(context).pop(true);
    } on ReadingTimelineException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = switch (e.code) {
          ReadingTimelineErrorCode.emptyTagName => '标签名不能为空'.tl,
          ReadingTimelineErrorCode.tagNameTooLong =>
            '标签名最多 $kReadingTimelineMaxTagNameLength 个字符',
          ReadingTimelineErrorCode.duplicateTagName => '已存在同名标签'.tl,
          _ => e.message,
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('重命名标签'.tl),
      content: TextField(
        key: const ValueKey('rename_tag_input'),
        controller: _controller,
        autofocus: true,
        maxLength: kReadingTimelineMaxTagNameLength,
        decoration: InputDecoration(
          labelText: '标签名称'.tl,
          errorText: _errorText,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: Text('取消'.tl),
        ),
        FilledButton(
          key: const ValueKey('rename_tag_confirm_button'),
          onPressed: _submitting ? null : _submit,
          child: Text('保存'.tl),
        ),
      ],
    );
  }
}
