part of 'reader.dart';

class ReaderWithLoading extends StatefulWidget {
  const ReaderWithLoading({
    super.key,
    required this.id,
    required this.sourceKey,
    this.initialEp,
    this.initialPage,
    this.initialGroup,
    this.hostTab,
    this.initialHistorySyncLocked = false,
    this.onReaderInitialized,
  });

  final String id;

  final String sourceKey;

  final int? initialEp;

  final int? initialPage;

  final int? initialGroup;

  final TabItem? hostTab;

  final bool initialHistorySyncLocked;

  final VoidCallback? onReaderInitialized;

  @override
  State<ReaderWithLoading> createState() => _ReaderWithLoadingState();
}

class _ReaderWithLoadingState
    extends LoadingState<ReaderWithLoading, ReaderProps> {
  @override
  Widget buildLoading() {
    if (hasThemeLoadingDisplay()) {
      return const ThemeLoadingCarousel(fullscreen: true);
    }
    return super.buildLoading();
  }

  @override
  Widget buildContent(BuildContext context, ReaderProps data) {
    return Reader(
      type: data.type,
      cid: data.cid,
      name: data.name,
      chapters: data.chapters,
      history: data.history,
      initialChapter: widget.initialEp ?? data.history.ep,
      initialPage: widget.initialPage ?? data.history.page,
      initialChapterGroup: widget.initialGroup ?? data.history.group,
      author: data.author,
      tags: data.tags,
      tagsMap: data.tagsMap,
      hostTab: widget.hostTab,
      initialHistorySyncLocked: widget.initialHistorySyncLocked,
      onReaderInitialized: widget.onReaderInitialized,
    );
  }

  @override
  Future<Res<ReaderProps>> loadData() async {
    var comicSource = ComicSource.find(widget.sourceKey);
    var history = HistoryManager().find(
      widget.id,
      ComicType.fromKey(widget.sourceKey),
    );
    if (comicSource == null) {
      var localComic = LocalManager().find(
        widget.id,
        ComicType.fromKey(widget.sourceKey),
      );
      if (localComic == null) {
        return Res.error("comic not found");
      }
      final fixedHistory = history == null
          ? History.fromModel(model: localComic, ep: 0, page: 0)
          : HistoryManager.upgradeHistoryFromModel(history, localComic);
      if (!widget.initialHistorySyncLocked &&
          history != null &&
          fixedHistory.title != history.title) {
        Log.info(
          'ReaderHistoryUpgrade',
          'Persist upgraded local history: ${widget.sourceKey}/${widget.id} ${history.title} -> ${fixedHistory.title}',
        );
        HistoryManager().addHistory(fixedHistory);
      }
      return Res(
        ReaderProps(
          type: ComicType.fromKey(widget.sourceKey),
          cid: widget.id,
          name: localComic.title,
          chapters: localComic.chapters,
          history: fixedHistory,
          author: localComic.subtitle,
          tags: localComic.tags,
          tagsMap: null,
        ),
      );
    } else {
      var comic = await comicSource.loadComicInfo!(widget.id);
      if (comic.error) {
        return Res.fromErrorRes(comic);
      }
      // Always ensure the history passed to Reader has the remote title.
      final fixedHistory = history == null
          ? History.fromModel(model: comic.data, ep: 0, page: 0)
          : HistoryManager.upgradeHistoryFromModel(history, comic.data);
      // If history exists and title differs, persist immediately to fix DB (unless history sync is locked).
      if (!widget.initialHistorySyncLocked &&
          fixedHistory.title != (history?.title ?? '')) {
        Log.info(
          'ReaderHistoryUpgrade',
          'Persist upgraded remote history: ${widget.sourceKey}/${widget.id} ${(history?.title ?? '<none>')} -> ${fixedHistory.title}',
        );
        HistoryManager().addHistory(fixedHistory);
      }
      return Res(
        ReaderProps(
          type: ComicType.fromKey(widget.sourceKey),
          cid: widget.id,
          name: comic.data.title,
          chapters: comic.data.chapters,
          history: fixedHistory,
          author: comic.data.findAuthor() ?? "",
          tags: comic.data.plainTags,
          tagsMap: comic.data.tags,
        ),
      );
    }
  }
}

class ReaderProps {
  final ComicType type;

  final String cid;

  final String name;

  final ComicChapters? chapters;

  final History history;

  final String author;

  final List<String> tags;
  final Map<String, List<String>>? tagsMap;

  const ReaderProps({
    required this.type,
    required this.cid,
    required this.name,
    required this.chapters,
    required this.history,
    required this.author,
    required this.tags,
    this.tagsMap,
  });
}
