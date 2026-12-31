import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/theme_system.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/context.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/local_comic_details.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/utils/translations.dart';

/// Offline local-comic detail page. Renders entirely from the local
/// record + saved snapshot; never requires network or the online source.
class LocalComicDetailPage extends StatefulWidget {
  const LocalComicDetailPage({super.key, required this.comic});
  final LocalComic comic;

  @override
  State<LocalComicDetailPage> createState() => _LocalComicDetailPageState();
}

class _LocalComicDetailPageState extends State<LocalComicDetailPage> {
  bool _saving = false;

  LocalComic get comic => widget.comic;
  String get _key => localComicKey(comic);
  LocalComicDetailRecord? get _record =>
      localComicDetailsStore().recordFor(_key);

  Future<void> _saveDetail() async {
    setState(() => _saving = true);
    final result = await saveLocalComicDetail(comic);
    if (!mounted) return;
    setState(() => _saving = false);
    context.showMessage(
      message: switch (result) {
        SaveDetailResult.saved => 'Detail saved'.tl,
        SaveDetailResult.noOnlineIdentity =>
          'No online source recorded; bind one first'.tl,
        SaveDetailResult.sourceUnavailable => 'Online source unavailable'.tl,
        SaveDetailResult.loadFailed =>
          'Failed to fetch detail; previous snapshot kept'.tl,
        SaveDetailResult.disabled => 'Local comic optimization is off'.tl,
      },
    );
  }

  Future<void> _bindDialog() async {
    final sources = ComicSource.all();
    String? sourceKey = _record?.binding?.sourceKey;
    final idController = TextEditingController(
      text: _record?.binding?.sourceComicId ?? '',
    );
    final urlController = TextEditingController(
      text: _record?.binding?.originalUrl ?? '',
    );
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('Bind online comic'.tl),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${'Local comic'.tl}: ${comic.title}'),
                const SizedBox(height: 12),
                DropdownButton<String>(
                  isExpanded: true,
                  value: sources.any((s) => s.key == sourceKey)
                      ? sourceKey
                      : null,
                  hint: Text('Select source'.tl),
                  items: [
                    for (final s in sources)
                      DropdownMenuItem(value: s.key, child: Text(s.name)),
                  ],
                  onChanged: (v) => setLocal(() => sourceKey = v),
                ),
                TextField(
                  controller: idController,
                  decoration: InputDecoration(labelText: 'Online comic ID'.tl),
                ),
                TextField(
                  controller: urlController,
                  decoration: InputDecoration(
                    labelText: 'Original URL (optional)'.tl,
                  ),
                  onChanged: (url) {
                    final parsed = parseOnlineComicUrl(url.trim());
                    if (parsed != null) {
                      setLocal(() {
                        sourceKey = parsed.sourceKey;
                        idController.text = parsed.comicId;
                      });
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text('Cancel'.tl),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text('Confirm'.tl),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final id = idController.text.trim();
    if (sourceKey == null || id.isEmpty) {
      context.showMessage(
        message: 'Select a source and enter the online comic ID'.tl,
      );
      return;
    }
    localComicDetailsStore().setBinding(
      _key,
      OnlineBinding(
        sourceKey: sourceKey!,
        sourceComicId: id,
        originalUrl: urlController.text.trim().isEmpty
            ? null
            : urlController.text.trim(),
        boundAt: DateTime.now(),
        status: ComicSource.find(sourceKey!) == null
            ? OnlineBindingStatus.sourceUnavailable
            : OnlineBindingStatus.bound,
      ),
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final record = _record;
    final snap = record?.snapshot;
    final binding = record?.binding ?? originBindingOf(comic);
    final appearance = loadThemeSystemConfig().comicAppearanceFor(
      comic.sourceKey,
      comic.id,
    );
    final title = appearance?.name ?? snap?.title ?? comic.title;
    final chapters = comic.chapters;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: comic.coverFile.existsSync()
                    ? Image.file(
                        comic.coverFile,
                        width: 110,
                        height: 150,
                        fit: BoxFit.cover,
                      )
                    : Container(
                        width: 110,
                        height: 150,
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                        child: const Icon(Icons.book_outlined),
                      ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleLarge),
                    if ((snap?.subTitle ?? comic.subtitle).isNotEmpty)
                      Text(snap?.subTitle ?? comic.subtitle),
                    if (snap?.uploader != null) Text(snap!.uploader!),
                    if (snap?.stars != null)
                      Text('★ ${snap!.stars!.toStringAsFixed(1)}'),
                    Text(
                      '${'Downloaded chapters'.tl}: '
                      '${comic.downloadedChapters.length}',
                    ),
                    Text(
                      '${'Local path'.tl}: ${comic.baseDir}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: comic.read,
                      icon: const Icon(Icons.play_arrow),
                      label: Text('Read'.tl),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if ((snap?.description ?? '').isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(snap!.description!),
          ],
          if (snap != null && snap.tags.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in snap.tags.entries)
                  for (final t in e.value) Chip(label: Text('${e.key}: $t')),
              ],
            ),
          ],
          const Divider(height: 32),
          Text(
            'Online binding'.tl,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (binding == null)
            Text('Not bound to an online comic'.tl)
          else ...[
            Text('${'Source'.tl}: ${binding.sourceKey}'),
            Text('${'Online comic ID'.tl}: ${binding.sourceComicId}'),
            if (binding.originalUrl != null) Text(binding.originalUrl!),
            Text('${'Status'.tl}: ${binding.status.name}'),
            if (snap != null)
              Text(
                '${'Detail saved at'.tl}: '
                '${snap.lastSyncedAt.toString().substring(0, 16)}',
              ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: _saving ? null : _saveDetail,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(
                  snap == null ? 'Save detail'.tl : 'Update detail'.tl,
                ),
              ),
              OutlinedButton.icon(
                onPressed: _bindDialog,
                icon: const Icon(Icons.link),
                label: Text(
                  binding == null
                      ? 'Bind online comic'.tl
                      : 'Change binding'.tl,
                ),
              ),
              if (binding != null)
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ComicPage(
                          id: binding.sourceComicId,
                          sourceKey: binding.sourceKey,
                          title: snap?.title ?? comic.title,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.open_in_new),
                  label: Text('View online comic'.tl),
                ),
              if (record?.binding != null)
                OutlinedButton.icon(
                  onPressed: () {
                    localComicDetailsStore().setBinding(_key, null);
                    setState(() {});
                  },
                  icon: const Icon(Icons.link_off),
                  label: Text('Unbind'.tl),
                ),
            ],
          ),
          if (chapters != null) ...[
            const Divider(height: 32),
            Text('Chapters'.tl, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in chapters.allChapters.entries)
                  Chip(
                    label: Text(e.value),
                    avatar: comic.downloadedChapters.contains(e.key)
                        ? const Icon(Icons.download_done, size: 16)
                        : null,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
