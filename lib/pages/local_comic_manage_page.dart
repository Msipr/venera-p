import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera/foundation/context.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';

bool _isGif(String p) => p.toLowerCase().endsWith('.gif');

Widget _thumb(String path) => Image.file(
  File(path),
  fit: BoxFit.cover,
  cacheWidth: 300,
  errorBuilder: (_, __, ___) =>
      const Center(child: Icon(Icons.broken_image_outlined)),
);

/// Import preview: order (long-press drag via reorder buttons), cover, name.
class LocalComicImportPage extends StatefulWidget {
  final List<String> paths;
  const LocalComicImportPage({super.key, required this.paths});
  @override
  State<LocalComicImportPage> createState() => _State();
}

class _State extends State<LocalComicImportPage> {
  late List<String> paths = List.of(widget.paths);
  int coverIndex = 0;
  final name = TextEditingController();
  bool busy = false;
  String progress = '';

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: Text('Import Comic'.tl)),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: name,
                decoration: InputDecoration(
                  labelText: 'Comic Name'.tl,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${paths.length} ${'pages'.tl} · ${'Tap to set cover, long press to preview'.tl}',
                ),
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 120,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.72,
                ),
                itemCount: paths.length,
                itemBuilder: (context, i) => GestureDetector(
                  onTap: () => setState(() => coverIndex = i),
                  onLongPress: () => showDialog(
                    context: context,
                    builder: (_) => Dialog(
                      child: InteractiveViewer(
                        child: Image.file(File(paths[i])),
                      ),
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: _thumb(paths[i]),
                      ),
                      if (i == coverIndex)
                        const Positioned(
                          top: 4,
                          left: 4,
                          child: Icon(Icons.star, color: Colors.amber),
                        ),
                      if (_isGif(paths[i]))
                        const Positioned(
                          top: 4,
                          right: 4,
                          child: Chip(
                            label: Text('GIF'),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.arrow_back, size: 18),
                              onPressed: i == 0
                                  ? null
                                  : () => setState(() {
                                      paths.insert(i - 1, paths.removeAt(i));
                                      if (coverIndex == i) {
                                        coverIndex--;
                                      } else if (coverIndex == i - 1) {
                                        coverIndex++;
                                      }
                                    }),
                            ),
                            Text('${i + 1}'),
                            IconButton(
                              icon: const Icon(Icons.arrow_forward, size: 18),
                              onPressed: i == paths.length - 1
                                  ? null
                                  : () => setState(() {
                                      paths.insert(i + 1, paths.removeAt(i));
                                      if (coverIndex == i) {
                                        coverIndex++;
                                      } else if (coverIndex == i + 1) {
                                        coverIndex--;
                                      }
                                    }),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: paths.length <= 1
                                  ? null
                                  : () => setState(() {
                                      paths.removeAt(i);
                                      if (coverIndex > i) coverIndex--;
                                      if (coverIndex >= paths.length) {
                                        coverIndex = paths.length - 1;
                                      }
                                    }),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (progress.isNotEmpty) Text(progress),
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        if (name.text.trim().isEmpty) {
                          context.showMessage(message: 'Comic Name'.tl);
                          return;
                        }
                        setState(() => busy = true);
                        try {
                          await LocalManager().importImages(
                            title: name.text,
                            sourcePaths: paths,
                            coverIndex: coverIndex,
                            onProgress: (d, t) =>
                                setState(() => progress = '$d/$t'),
                          );
                          if (mounted) Navigator.pop(context, true);
                        } catch (e) {
                          if (mounted) {
                            context.showMessage(message: e.toString());
                            setState(() => busy = false);
                          }
                        }
                      },
                child: Text('Import'.tl),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Album-style downloaded page editor for one comic / chapter.
class LocalComicPagesPage extends StatefulWidget {
  final LocalComic comic;
  const LocalComicPagesPage({super.key, required this.comic});
  @override
  State<LocalComicPagesPage> createState() => _PagesState();
}

class _PagesState extends State<LocalComicPagesPage> {
  String? chapterId;
  List<File> pages = const [];
  final selected = <String>{};
  bool loading = true;
  bool busy = false;
  bool selecting = false;
  Offset? _dragStart;
  bool _dragMoved = false;
  Timer? _holdTimer;
  String? _holdSelectedPath;
  Offset? _pointerDownPos;

  void _toggleSelected(String path) {
    setState(() {
      if (selected.contains(path)) {
        selected.remove(path);
      } else {
        selected.add(path);
      }
      // Clearing the last selection exits selection mode so drag
      // reorder and tap-to-preview work again without a manual exit.
      selecting = selected.isNotEmpty;
    });
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  int _loadGen = 0;

  List<String> get chapters => widget.comic.downloadedChapters.isNotEmpty
      ? widget.comic.downloadedChapters
      : (widget.comic.chapters?.ids.toList() ?? const []);

  @override
  void initState() {
    super.initState();
    chapterId = widget.comic.hasChapters && chapters.isNotEmpty
        ? chapters.first
        : null;
    _load();
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    final chapter = chapterId;
    if (mounted) setState(() => loading = true);
    final result = await LocalManager().listPageFiles(widget.comic, chapter);
    if (mounted && gen == _loadGen && chapter == chapterId) {
      setState(() {
        pages = result;
        selected.clear();
        selecting = false;
        loading = false;
      });
    }
  }

  Future<void> _reorder(int from, int to) async {
    if (busy || from == to) return;
    final chapter = chapterId;
    final ordered = List<File>.of(pages);
    ordered.insert(to, ordered.removeAt(from));
    setState(() {
      busy = true;
      pages = ordered;
    });
    try {
      await LocalManager().reorderPages(widget.comic, chapter, ordered);
    } catch (e) {
      if (mounted) context.showMessage(message: e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.comic.title} · ${selected.isEmpty ? pages.length : '${selected.length}/${pages.length}'}',
        ),
        actions: [
          IconButton(
            tooltip: 'Select All'.tl,
            icon: const Icon(Icons.select_all),
            onPressed: () => setState(() {
              selecting = true;
              selected.addAll(pages.map((e) => e.path));
            }),
          ),
          if (selecting)
            IconButton(
              tooltip: 'Exit Selection'.tl,
              icon: const Icon(Icons.close),
              onPressed: () => setState(() {
                selecting = false;
                selected.clear();
              }),
            ),
          IconButton(
            tooltip: 'Deselect'.tl,
            icon: const Icon(Icons.deselect),
            onPressed: () => setState(() {
              selected.clear();
              selecting = false;
            }),
          ),
          if (selected.isNotEmpty)
            IconButton(
              tooltip: 'Remove Selected Pages'.tl,
              icon: const Icon(Icons.delete_outline),
              onPressed: busy
                  ? null
                  : () async {
                      final chapter = chapterId;
                      final snapshot = List<File>.of(pages);
                      final selectedSnapshot = Set<String>.of(selected);
                      final ok = await showDialog<bool>(
                        context: context,
                        useRootNavigator: true,
                        builder: (_) => AlertDialog(
                          title: Text('Remove Selected Pages'.tl),
                          content: Text(
                            '${widget.comic.title}: ${selected.length} ${'pages'.tl}',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: Text('Cancel'.tl),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: Text('Confirm'.tl),
                            ),
                          ],
                        ),
                      );
                      if (ok != true || !mounted) return;
                      setState(() => busy = true);
                      try {
                        await LocalManager().removePages(
                          widget.comic,
                          chapter,
                          snapshot
                              .where((e) => selectedSnapshot.contains(e.path))
                              .toList(),
                        );
                        if (mounted) setState(() => busy = false);
                        await _load();
                      } catch (e) {
                        if (mounted) {
                          setState(() => busy = false);
                          context.showMessage(message: e.toString());
                        }
                        await _load();
                      }
                    },
            ),
        ],
      ),
      body: Column(
        children: [
          if (widget.comic.hasChapters && chapters.length > 1)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  for (final id in chapters) ...[
                    ChoiceChip(
                      label: Text(widget.comic.chapters?[id] ?? id),
                      selected: chapterId == id,
                      onSelected: busy
                          ? null
                          : (_) {
                              chapterId = id;
                              _load();
                            },
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : GridView.builder(
                    padding: const EdgeInsets.all(12),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 120,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 0.72,
                        ),
                    itemCount: pages.length,
                    itemBuilder: (context, i) {
                      final f = pages[i];
                      final isSel = selected.contains(f.path);
                      final tile = Listener(
                        onPointerDown: (e) {
                          if (busy || selecting) return;
                          _pointerDownPos = e.position;
                          _holdTimer?.cancel();
                          _holdTimer = Timer(
                            const Duration(milliseconds: 500),
                            () {
                              if (!mounted || busy || selecting) return;
                              setState(() {
                                selecting = true;
                                selected.add(f.path);
                                _holdSelectedPath = f.path;
                              });
                            },
                          );
                        },
                        onPointerMove: (e) {
                          if (_pointerDownPos != null &&
                              (e.position - _pointerDownPos!).distance > 24) {
                            _holdTimer?.cancel();
                            // Moved after hold-select: this is a reorder
                            // drag, not a selection. Revert it.
                            if (_holdSelectedPath == f.path) {
                              _holdSelectedPath = null;
                              _toggleSelected(f.path);
                            }
                          }
                        },
                        onPointerUp: (_) => _holdTimer?.cancel(),
                        onPointerCancel: (_) => _holdTimer?.cancel(),
                        child: GestureDetector(
                          onTap: () {
                            if (!selecting && selected.isEmpty) {
                              showDialog(
                                context: context,
                                builder: (_) => Dialog(
                                  child: InteractiveViewer(
                                    child: Image.file(f),
                                  ),
                                ),
                              );
                            } else {
                              _toggleSelected(f.path);
                            }
                          },
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: _thumb(f.path),
                              ),
                              if (isSel)
                                Container(
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.primary,
                                      width: 3,
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  alignment: Alignment.topRight,
                                  child: const Icon(Icons.check_circle),
                                ),
                              if (_isGif(f.path))
                                const Positioned(
                                  top: 4,
                                  left: 4,
                                  child: Chip(
                                    label: Text('GIF'),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                              Positioned(
                                left: 6,
                                bottom: 4,
                                child: Text('${i + 1}'),
                              ),
                              Positioned(
                                right: 0,
                                top: 0,
                                child: Material(
                                  color: Colors.black38,
                                  shape: const CircleBorder(),
                                  child: IconButton(
                                    tooltip: 'Select'.tl,
                                    icon: Icon(
                                      isSel
                                          ? Icons.check_circle
                                          : Icons.radio_button_unchecked,
                                      color: Colors.white,
                                    ),
                                    onPressed: busy
                                        ? null
                                        : () => _toggleSelected(f.path),
                                  ),
                                ),
                              ),
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(
                                        Icons.arrow_back,
                                        size: 16,
                                      ),
                                      onPressed: (busy || i == 0)
                                          ? null
                                          : () => _reorder(i, i - 1),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.arrow_forward,
                                        size: 16,
                                      ),
                                      onPressed: (busy || i == pages.length - 1)
                                          ? null
                                          : () => _reorder(i, i + 1),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                      return DragTarget<int>(
                        onWillAcceptWithDetails: (d) => !busy && d.data != i,
                        onAcceptWithDetails: (d) => _reorder(d.data, i),
                        builder: (context, candidate, rejected) =>
                            LongPressDraggable<int>(
                              data: i,
                              maxSimultaneousDrags:
                                  (selecting && _holdSelectedPath == null)
                                  ? 0
                                  : 1,
                              onDragStarted: () {
                                _dragStart = null;
                                _dragMoved = false;
                              },
                              onDragUpdate: (d) {
                                _dragStart ??= d.globalPosition;
                                if ((d.globalPosition - _dragStart!).distance >
                                    24) {
                                  _dragMoved = true;
                                }
                              },
                              onDragEnd: (d) {
                                _holdSelectedPath = null;
                                // Fallback: held stationary then released
                                // without the hold timer firing first.
                                if (!d.wasAccepted &&
                                    !_dragMoved &&
                                    !busy &&
                                    !selecting) {
                                  setState(() {
                                    selecting = true;
                                    selected.add(f.path);
                                  });
                                }
                              },
                              feedback: Material(
                                elevation: 6,
                                child: SizedBox(
                                  width: 90,
                                  height: 125,
                                  child: _thumb(f.path),
                                ),
                              ),
                              childWhenDragging: Opacity(
                                opacity: 0.35,
                                child: tile,
                              ),
                              child: candidate.isNotEmpty
                                  ? Container(
                                      decoration: BoxDecoration(
                                        border: Border.all(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.primary,
                                          width: 3,
                                        ),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: tile,
                                    )
                                  : tile,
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
