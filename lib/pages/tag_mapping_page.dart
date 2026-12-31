import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/tag_mapping.dart';
import 'package:venera/utils/translations.dart';

class TagMappingPage extends StatefulWidget {
  const TagMappingPage({super.key});

  @override
  State<TagMappingPage> createState() => _TagMappingPageState();
}

class _TagMappingPageState extends State<TagMappingPage> {
  late final TagMappingManager manager;
  List<TagAliasGroup> groups = const [];

  @override
  void initState() {
    super.initState();
    manager = TagMappingManager();
    manager.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    manager.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    await manager.init();
    if (!mounted) {
      return;
    }
    setState(() {
      groups = manager.getAllGroups();
    });
  }

  Future<void> _createGroup() async {
    final name = await showDialog<String>(
      context: App.rootContext,
      builder: (context) {
        final controller = TextEditingController();
        return ContentDialog(
          title: 'New mapping group'.tl,
          content: TextField(
            controller: controller,
            decoration: InputDecoration(hintText: 'Canonical tag name'.tl),
          ).paddingHorizontal(12),
          actions: [
            Button.filled(
              onPressed: () => context.pop(controller.text),
              child: Text('Confirm'.tl),
            ),
          ],
        );
      },
    );
    if (name == null || name.trim().isEmpty) {
      return;
    }
    await manager.createGroup(name);
    await _reload();
  }

  Future<void> _renameGroup(TagAliasGroup group) async {
    final newName = await showDialog<String>(
      context: App.rootContext,
      builder: (context) {
        final controller = TextEditingController(text: group.canonicalName);
        return ContentDialog(
          title: 'Rename group'.tl,
          content: TextField(
            controller: controller,
            decoration: InputDecoration(hintText: 'Canonical tag name'.tl),
          ).paddingHorizontal(12),
          actions: [
            Button.filled(
              onPressed: () => context.pop(controller.text),
              child: Text('Confirm'.tl),
            ),
          ],
        );
      },
    );
    if (newName == null || newName.trim().isEmpty) {
      return;
    }
    await manager.renameGroup(group.id, newName);
    await _reload();
  }

  Future<void> _addMember(TagAliasGroup group) async {
    final raw = await showDialog<String>(
      context: App.rootContext,
      builder: (context) {
        final controller = TextEditingController();
        return ContentDialog(
          title: 'Add tag alias'.tl,
          content: TextField(
            controller: controller,
            decoration: InputDecoration(hintText: 'Raw tag name'.tl),
          ).paddingHorizontal(12),
          actions: [
            Button.filled(
              onPressed: () => context.pop(controller.text),
              child: Text('Confirm'.tl),
            ),
          ],
        );
      },
    );
    if (raw == null || raw.trim().isEmpty) {
      return;
    }
    await manager.addMember(group.id, raw);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Manage Tag Mapping'.tl),
        actions: [
          IconButton(onPressed: _createGroup, icon: const Icon(Icons.add)),
        ],
      ),
      body: groups.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.label_important_outline, size: 48),
                  const SizedBox(height: 12),
                  Text('No tag mappings yet'.tl),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _createGroup,
                    child: Text('Create group'.tl),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: groups.length,
              itemBuilder: (context, index) {
                final group = groups[index];
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                group.canonicalName,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () => _renameGroup(group),
                              child: Text('Rename'.tl),
                            ),
                            TextButton(
                              onPressed: () => manager.deleteGroup(group.id),
                              child: Text('Delete'.tl),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final member in group.members)
                              InputChip(
                                label: Text(member),
                                onDeleted: () async {
                                  await manager.removeMember(member);
                                  await _reload();
                                },
                              ),
                            ActionChip(
                              label: Text('Add'.tl),
                              avatar: const Icon(Icons.add),
                              onPressed: () => _addMember(group),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
