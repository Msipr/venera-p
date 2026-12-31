import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/utils/translations.dart';

class ManageCustomTagsPage extends StatefulWidget {
  const ManageCustomTagsPage({super.key});

  @override
  State<ManageCustomTagsPage> createState() => _ManageCustomTagsPageState();
}

class _ManageCustomTagsPageState extends State<ManageCustomTagsPage> {
  List<Map<String, dynamic>> rows = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final db = LocalManager().db;
    final res = db.select('''
      SELECT source_key, category_key, tag, COUNT(DISTINCT comic_id) as cnt
      FROM custom_tags
      GROUP BY source_key, category_key, tag
      ORDER BY source_key, category_key, tag;
    ''');
    rows = res
        .map(
          (r) => {
            'source': r['source_key'],
            'category': r['category_key'],
            'tag': r['tag'],
            'count': r['cnt'],
          },
        )
        .toList();
    if (mounted) setState(() {});
  }

  Future<void> _deleteRow(Map<String, dynamic> row) async {
    final db = LocalManager().db;
    final source = row['source'] as String;
    final tag = row['tag'] as String;
    final category = row['category'] as String?;
    if (category == null) {
      db.execute(
        'DELETE FROM custom_tags WHERE source_key = ? AND tag = ? AND category_key IS NULL;',
        [source, tag],
      );
    } else {
      db.execute(
        'DELETE FROM custom_tags WHERE source_key = ? AND tag = ? AND category_key = ?;',
        [source, tag, category],
      );
    }
    await _reload();
  }

  Future<void> _editRow(Map<String, dynamic> row) async {
    final source = row['source'] as String;
    final tag = row['tag'] as String;
    final category = row['category'] as String?;
    final newTag = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final controller = TextEditingController(text: tag);
        return ContentDialog(
          title: 'Edit tag'.tl,
          content: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(controller: controller),
          ),
          actions: [
            Button.filled(
              onPressed: () => Navigator.of(ctx).pop(controller.text),
              child: Text('Confirm'.tl),
            ),
          ],
        );
      },
    );
    if (newTag == null || newTag.trim().isEmpty) return;
    final db = LocalManager().db;
    if (category == null) {
      db.execute(
        'UPDATE custom_tags SET tag = ? WHERE source_key = ? AND tag = ? AND category_key IS NULL;',
        [newTag, source, tag],
      );
    } else {
      db.execute(
        'UPDATE custom_tags SET tag = ? WHERE source_key = ? AND tag = ? AND category_key = ?;',
        [newTag, source, tag, category],
      );
    }
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      final key = r['source'] as String;
      groups.putIfAbsent(key, () => []).add(r);
    }

    return Scaffold(
      appBar: AppBar(title: Text('Manage Custom Tags'.tl)),
      body: Padding(
        padding: const EdgeInsets.all(12.0),
        child: groups.isEmpty
            ? Center(child: Text('No custom tags found'.tl))
            : ListView(
                children: groups.entries.map((entry) {
                  final source = entry.key;
                  final items = entry.value;
                  final byCat = <String?, List<Map<String, dynamic>>>{};
                  for (final it in items) {
                    final cat = it['category'] as String?;
                    byCat.putIfAbsent(cat, () => []).add(it);
                  }
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            source,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final catEntry in byCat.entries)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (catEntry.key ?? 'Uncategorized').toString(),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: catEntry.value.map((r) {
                                    return InputChip(
                                      label: Text(r['tag'] ?? ''),
                                      onDeleted: () => _deleteRow(r),
                                      onPressed: () => _editRow(r),
                                    );
                                  }).toList(),
                                ),
                                const SizedBox(height: 12),
                              ],
                            ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
      ),
    );
  }
}
