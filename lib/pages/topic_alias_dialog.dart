import 'package:flutter/material.dart';
import 'package:venera/foundation/topic/comic_alias_store.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/utils/translations.dart';

/// Cross-source same-work alias management dialog (Stage 7B-3A).
/// Distinct from one-to-one local/online binding: an alias group links
/// the same work across many sources for topic statistics.
class CrossSourceAliasDialog extends StatefulWidget {
  const CrossSourceAliasDialog({
    super.key,
    required this.currentKey,
    required this.currentTitle,
    this.repository,
    this.candidates,
    this.onOpenComic,
  });

  final String currentKey;
  final String currentTitle;
  final TopicRepository? repository;
  final List<TopicCandidateComic>? candidates;
  final void Function(String key)? onOpenComic;

  @override
  State<CrossSourceAliasDialog> createState() => _CrossSourceAliasDialogState();
}

class _CrossSourceAliasDialogState extends State<CrossSourceAliasDialog> {
  late final TopicRepository _repo = widget.repository ?? TopicRepository();
  late List<ComicAliasGroup> _groups = _repo.loadAliasGroups();
  late final List<TopicCandidateComic> _candidates =
      widget.candidates ?? _repo.loadTopicSnapshot().candidates;
  final _searchController = TextEditingController();
  final _titleController = TextEditingController();
  String _query = '';

  ComicAliasGroup? get _group {
    for (final g in _groups) {
      if (g.members.contains(widget.currentKey)) return g;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _titleController.text = _group?.canonicalTitle ?? widget.currentTitle;
  }

  @override
  void dispose() {
    _searchController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  void _apply(List<ComicAliasGroup> groups) {
    _repo.saveAliasGroups(groups);
    setState(() {
      _groups = groups;
      final g = _group;
      if (g != null && g.canonicalTitle.isNotEmpty) {
        _titleController.text = g.canonicalTitle;
      }
    });
  }

  String _labelFor(String key) {
    for (final c in _candidates) {
      if (c.key == key) return c.title;
    }
    return key;
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    final exclude = <String>{widget.currentKey, ...?group?.members};
    final suggestions = searchCandidateComics(
      _query,
      _candidates,
      excludeKeys: exclude,
      limit: 12,
    );
    return AlertDialog(
      title: Text('Cross-source alias'.tl),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.currentTitle,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Text(
                widget.currentKey,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (group != null) ...[
                TextField(
                  key: const ValueKey('alias_canonical_title'),
                  controller: _titleController,
                  decoration: InputDecoration(
                    labelText: 'Canonical title'.tl,
                    suffixIcon: IconButton(
                      key: const ValueKey('alias_rename_button'),
                      icon: const Icon(Icons.check),
                      tooltip: 'Rename'.tl,
                      onPressed: () => _apply(
                        renameComicAliasGroup(
                          _groups,
                          group.id,
                          _titleController.text,
                        ),
                      ),
                    ),
                  ),
                  onSubmitted: (v) =>
                      _apply(renameComicAliasGroup(_groups, group.id, v)),
                ),
                const SizedBox(height: 8),
                for (final member in group.members)
                  if (member != widget.currentKey)
                    ListTile(
                      dense: true,
                      title: Text(_labelFor(member)),
                      subtitle: Text(member),
                      onTap: widget.onOpenComic == null
                          ? null
                          : () {
                              Navigator.of(context).pop();
                              widget.onOpenComic!(member);
                            },
                      trailing: IconButton(
                        key: ValueKey('alias_unbind_$member'),
                        icon: const Icon(Icons.link_off),
                        tooltip: 'Unbind'.tl,
                        onPressed: () =>
                            _apply(unbindComicAlias(_groups, member)),
                      ),
                    ),
              ] else
                Text('No alias group yet'.tl),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('alias_search_field'),
                controller: _searchController,
                decoration: InputDecoration(
                  labelText: 'Search same work in other sources'.tl,
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 8),
              if (suggestions.isEmpty)
                Text('No candidates'.tl)
              else
                for (final c in suggestions)
                  ListTile(
                    key: ValueKey('alias_candidate_${c.key}'),
                    dense: true,
                    title: Text(c.title),
                    subtitle: Text(
                      [
                        c.sourceKey,
                        if (c.author != null) c.author!,
                      ].join(' · '),
                    ),
                    trailing: const Icon(Icons.add_link),
                    onTap: () => _apply(
                      bindComicAlias(
                        _groups,
                        widget.currentKey,
                        c.key,
                        preferredTitle: _titleController.text.trim().isEmpty
                            ? widget.currentTitle
                            : _titleController.text.trim(),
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

Future<void> showCrossSourceAliasDialog(
  BuildContext context, {
  required String currentKey,
  required String currentTitle,
  TopicRepository? repository,
  List<TopicCandidateComic>? candidates,
  void Function(String key)? onOpenComic,
}) {
  return showDialog<void>(
    context: context,
    useRootNavigator: false,
    builder: (_) => CrossSourceAliasDialog(
      currentKey: currentKey,
      currentTitle: currentTitle,
      repository: repository,
      candidates: candidates,
      onOpenComic: onOpenComic,
    ),
  );
}
