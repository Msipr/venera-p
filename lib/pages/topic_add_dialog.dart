import 'package:flutter/material.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/utils/translations.dart';

/// Add the current comic to curated (manual) topics, or create a new
/// curated topic and add it in one step (Stage 8-TopicCurate).
class AddToTopicDialog extends StatefulWidget {
  const AddToTopicDialog({
    super.key,
    required this.currentKey,
    required this.currentTitle,
    this.repository,
  });

  final String currentKey;
  final String currentTitle;
  final TopicRepository? repository;

  @override
  State<AddToTopicDialog> createState() => _AddToTopicDialogState();
}

class _AddToTopicDialogState extends State<AddToTopicDialog> {
  late final TopicRepository _repo = widget.repository ?? TopicRepository();
  late List<CustomTopicDefinition> _topics = _repo.loadCustomTopics();
  final _nameController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _save(List<CustomTopicDefinition> topics) {
    _repo.saveCustomTopics(topics);
    setState(() => _topics = topics);
  }

  void _toggle(CustomTopicDefinition def, bool add) {
    final members = [...def.memberKeys];
    if (add) {
      if (!members.contains(widget.currentKey)) members.add(widget.currentKey);
    } else {
      members.remove(widget.currentKey);
    }
    _save([
      for (final t in _topics)
        t.id == def.id ? t.copyWith(memberKeys: members) : t,
    ]);
  }

  void _createAndAdd() {
    final title = _nameController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Topic name cannot be empty'.tl);
      return;
    }
    final def = CustomTopicDefinition(
      id: 'custom:${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      mode: CustomTopicMode.curated,
      memberKeys: [widget.currentKey],
    );
    _save([..._topics, def]);
    _nameController.clear();
    setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    final curated = [
      for (final t in _topics)
        if (t.mode == CustomTopicMode.curated) t,
    ];
    final hasRule = _topics.any((t) => t.mode == CustomTopicMode.rule);
    return AlertDialog(
      title: Text('Add to topic'.tl),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.currentTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              if (curated.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('No topics yet'.tl),
                ),
              for (final def in curated)
                CheckboxListTile(
                  key: ValueKey('add_to_topic_${def.id}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(def.title),
                  subtitle: Text('${def.memberKeys.length} ${'works'.tl}'),
                  value: def.memberKeys.contains(widget.currentKey),
                  onChanged: (v) => _toggle(def, v ?? false),
                ),
              const Divider(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('add_to_topic_new_name'),
                      controller: _nameController,
                      decoration: InputDecoration(
                        labelText: 'New topic name'.tl,
                        errorText: _error,
                      ),
                      onSubmitted: (_) => _createAndAdd(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const ValueKey('add_to_topic_create'),
                    onPressed: _createAndAdd,
                    child: Text('Create and add'.tl),
                  ),
                ],
              ),
              if (hasRule)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    'Only curated topics can be joined directly'.tl,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Close'.tl),
        ),
      ],
    );
  }
}

Future<void> showAddToTopicDialog(
  BuildContext context, {
  required String currentKey,
  required String currentTitle,
  TopicRepository? repository,
}) {
  return showDialog<void>(
    context: context,
    useRootNavigator: false,
    builder: (_) => AddToTopicDialog(
      currentKey: currentKey,
      currentTitle: currentTitle,
      repository: repository,
    ),
  );
}
