part of 'components.dart';

TitleCleanSurface mapComicListSurface(String? surface) => switch (surface) {
  'search' => TitleCleanSurface.search,
  'networkFavorites' => TitleCleanSurface.favorites,
  _ => TitleCleanSurface.globalOther,
};

String _cleanedComicTitle(
  Comic comic,
  TitleCleanConfig cfg,
  TitleCleanSurface surface,
) {
  final custom = comicAppearanceOf(comic.sourceKey, comic.id)?.name;
  if (custom != null && custom.isNotEmpty) return custom.replaceAll('\n', '');
  return cleanDisplayTitle(
    comic.title,
    author: comic.subtitle,
    tags: comic.tags ?? const [],
    config: cfg,
    surface: surface,
  ).replaceAll('\n', '');
}

bool shouldAutoLoadNext({
  required int visibleCount,
  required int minThreshold,
  required bool hasNextPage,
  required bool isLoading,
  required bool inFlight,
  required int chainCount,
  required int maxChainCount,
  required bool isTempShowFilter,
  required bool hasActiveFilterRules,
}) {
  if (isTempShowFilter) return false;
  if (!hasActiveFilterRules) return false;
  if (isLoading || inFlight) return false;
  if (!hasNextPage) return false;
  if (chainCount >= maxChainCount) return false;
  return visibleCount < minThreshold;
}

bool shouldTriggerBottomPagination({
  required double extentAfter,
  required double viewportDimension,
  required bool isLoading,
  required bool hasError,
  required bool hasMore,
}) {
  if (isLoading || hasError || !hasMore) return false;
  if (viewportDimension <= 0) return extentAfter <= 1.0;
  return extentAfter <= viewportDimension;
}

/// Explicit QuickNav button click at a page boundary always turns the page,
/// Manual scrolling never flips; only explicit clicks do.
/// Loading / end-of-pages
/// still block the turn.
bool shouldQuickNavFlipPage({
  required bool isPagingMode,
  required bool atBoundary,
  required bool hasTargetPage,
  required bool isLoading,
}) => isPagingMode && atBoundary && hasTargetPage && !isLoading;

/// PageView physics for the horizontal list whose user-drag acceptance
/// can be switched off live (edge / editable / long-press / multi-touch
/// guards). [isBlocked] is read on every check, so a block decided in a
/// pointer-down handler already zeroes the offset of a move event that
/// arrives before the next frame rebuilds the Scrollable; the rebuild
/// then also drops the drag recognizer (setCanDrag(false)), which
/// cancels the drag instead of letting it end with a fling velocity
/// that PageScrollPhysics would turn into a page flip.
class _GuardedPageScrollPhysics extends ScrollPhysics {
  const _GuardedPageScrollPhysics({super.parent, required this.isBlocked});

  final bool Function() isBlocked;

  @override
  _GuardedPageScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _GuardedPageScrollPhysics(
      parent: buildParent(ancestor),
      isBlocked: isBlocked,
    );
  }

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) =>
      !isBlocked() && super.shouldAcceptUserOffset(position);

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) =>
      isBlocked() ? 0.0 : super.applyPhysicsToUserOffset(position, offset);
}

ImageProvider? _findImageProvider(Comic comic) {
  final customCover = comicAppearanceOf(comic.sourceKey, comic.id)?.coverPath;
  if (customCover != null && File(customCover).existsSync()) {
    return FileImage(File(customCover));
  }
  ImageProvider image;
  if (comic is LocalComic) {
    image = LocalComicImageProvider(comic);
  } else if (comic is History) {
    image = HistoryImageProvider(comic);
  } else if (comic.sourceKey == 'local') {
    var localComic = LocalManager().find(comic.id, ComicType.local);
    if (localComic == null) {
      return null;
    }
    image = FileImage(localComic.coverFile);
  } else {
    image = CachedImageProvider(
      comic.cover,
      sourceKey: comic.sourceKey,
      cid: comic.id,
      fallbackToLocalCover: comic is FavoriteItem,
    );
  }
  return image;
}

String comicCoverHeroTag(String sourceKey, String comicId, [int? heroID]) {
  final suffix = heroID == null ? 'fallback' : heroID.toString();
  return 'cover_${sourceKey}_${comicId}_$suffix';
}

class _MouseOnlyComicDraggable<T extends Object> extends Draggable<T> {
  const _MouseOnlyComicDraggable({
    super.key,
    required super.child,
    required super.feedback,
    super.data,
    super.axis,
    super.childWhenDragging,
    super.feedbackOffset,
    super.dragAnchorStrategy,
    super.maxSimultaneousDrags,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDraggableCanceled,
    super.onDragEnd,
    super.onDragCompleted,
    super.ignoringFeedbackSemantics,
    super.ignoringFeedbackPointer,
    super.rootOverlay,
    super.hitTestBehavior,
    super.allowedButtonsFilter,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    return ImmediateMultiDragGestureRecognizer(
      supportedDevices: const <PointerDeviceKind>{PointerDeviceKind.mouse},
      allowedButtonsFilter: allowedButtonsFilter,
    )..onStart = onStart;
  }
}

class ComicTile extends StatelessWidget {
  const ComicTile({
    super.key,
    required this.comic,
    this.enableLongPressed = true,
    this.badge,
    this.menuOptions,
    this.onTap,
    this.onLongPressed,
    this.heroID,
    this.titleCleanSurface = TitleCleanSurface.globalOther,
  });

  final Comic comic;
  final TitleCleanSurface titleCleanSurface;

  final bool enableLongPressed;

  final String? badge;

  final List<MenuEntry>? menuOptions;

  final VoidCallback? onTap;

  final VoidCallback? onLongPressed;

  final int? heroID;

  void _onTap() {
    if (onTap != null) {
      onTap!();
      return;
    }
    TabRouter.openComic(
      id: comic.id,
      sourceKey: comic.sourceKey,
      cover: comic.cover,
      title: comic.title,
      heroID: heroID,
    );
  }

  void _onLongPressed(context) {
    if (onLongPressed != null) {
      onLongPressed!();
      return;
    }
    onLongPress(context);
  }

  void onLongPress(BuildContext context) {
    var renderBox = context.findRenderObject() as RenderBox;
    var size = renderBox.size;
    var location = renderBox.localToGlobal(
      Offset((size.width - 242) / 2, size.height / 2),
    );
    showMenu(location, context);
  }

  void onSecondaryTap(TapDownDetails details, BuildContext context) {
    showMenu(details.globalPosition, context);
  }

  void showMenu(Offset location, BuildContext context) {
    final localComic = comic is LocalComic ? comic as LocalComic : null;
    final entries = <MenuEntry>[
      MenuEntry(
        icon: Icons.chrome_reader_mode_outlined,
        text: 'Details'.tl,
        onClick: () {
          TabRouter.openComic(
            id: comic.id,
            sourceKey: comic.sourceKey,
            cover: comic.cover,
            title: comic.title,
          );
        },
      ),
      if (localComic != null && localComic.comicType == ComicType.local)
        MenuEntry(
          icon: Icons.label_outline,
          text: 'Edit Tags'.tl,
          onClick: () {
            final input = localComic.tags.join(', ');
            showInputDialog(
              context: App.rootContext,
              title: 'Edit Tags'.tl,
              hintText: 'Comma-separated tags'.tl,
              initialValue: input,
              onConfirm: (value) async {
                final tags = value
                    .split(',')
                    .map((tag) => tag.trim())
                    .where((tag) => tag.isNotEmpty)
                    .toList();
                await LocalManager().updateComicTags(
                  localComic.id,
                  localComic.comicType,
                  tags,
                );
                return null;
              },
            );
          },
        ),
      MenuEntry(
        icon: Icons.label_important_outline,
        text: 'Add Custom Tag'.tl,
        onClick: () {
          showInputDialog(
            context: App.rootContext,
            title: 'Add Custom Tag'.tl,
            hintText: 'Comma-separated tags'.tl,
            onConfirm: (value) async {
              final tags = value
                  .split(',')
                  .map((tag) => tag.trim())
                  .where((tag) => tag.isNotEmpty)
                  .toList();
              await LocalManager().addCustomTags(
                comic.sourceKey,
                comic.id,
                tags,
              );
              return null;
            },
          );
        },
      ),
      MenuEntry(
        icon: Icons.copy,
        text: 'Copy Title'.tl,
        onClick: () {
          Clipboard.setData(ClipboardData(text: comic.title));
          App.rootContext.showMessage(message: 'Title copied'.tl);
        },
      ),
      MenuEntry(
        icon: Icons.stars_outlined,
        text: 'Add to favorites'.tl,
        onClick: () {
          addFavorite([comic]);
        },
      ),
      MenuEntry(
        icon: Icons.block,
        text: 'Block'.tl,
        onClick: () => block(context),
      ),
      ...?menuOptions,
    ];
    showMenuX(App.rootContext, location, entries);
  }

  @override
  Widget build(BuildContext context) {
    var type = appdata.settings['comicDisplayMode'];

    Widget child = type == 'detailed'
        ? _buildDetailedMode(context)
        : _buildBriefMode(context);

    var isFavorite = appdata.settings['showFavoriteStatusOnTile']
        ? LocalFavoritesManager().isExist(
            comic.id,
            ComicType(comic.sourceKey.hashCode),
          )
        : false;
    var history = appdata.settings['showHistoryStatusOnTile']
        ? HistoryManager().find(comic.id, ComicType(comic.sourceKey.hashCode))
        : null;
    if (history?.page == 0) {
      history!.page = 1;
    }

    if (!isFavorite && history == null) {
      return child;
    }

    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(
          left: type == 'detailed' ? 16 : 6,
          top: 8,
          child: Container(
            height: 24,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(4)),
            clipBehavior: Clip.antiAlias,
            child: Row(
              children: [
                if (isFavorite)
                  Container(
                    height: 24,
                    width: 24,
                    color: Colors.green,
                    child: const Icon(
                      Icons.bookmark_rounded,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                if (history != null)
                  Container(
                    height: 24,
                    color: Colors.blue.toOpacity(0.9),
                    constraints: const BoxConstraints(minWidth: 24),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: CustomPaint(
                      painter: _ReadingHistoryPainter(
                        history.page,
                        history.maxPage,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget buildImage(BuildContext context) {
    var image = _findImageProvider(comic);
    if (image == null) {
      return const SizedBox();
    }
    return AnimatedImage(
      image: image,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
    );
  }

  Widget _wrapDraggable(BuildContext context, Widget image) {
    if (!TabletDualPaneController.enabled) return image;
    return _MouseOnlyComicDraggable<Comic>(
      data: comic,
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        color: Theme.of(context).colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.menu_book,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
                size: 18,
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: Text(
                  comic.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.52, child: image),
      child: image,
    );
  }

  Widget _buildDetailedMode(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constrains) {
        final height = constrains.maxHeight - 16;

        Widget image = Container(
          width: height * 0.68,
          height: double.infinity,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: context.colorScheme.outlineVariant,
                blurRadius: 1,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: buildImage(context),
        );

        if (heroID != null || comic.id.isNotEmpty) {
          image = Hero(
            tag: comicCoverHeroTag(comic.sourceKey, comic.id, heroID),
            child: image,
          );
        }

        image = _wrapDraggable(context, image);

        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _onTap,
          onLongPress: enableLongPressed ? () => _onLongPressed(context) : null,
          onSecondaryTapDown: (detail) => onSecondaryTap(detail, context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 24, 8),
            child: Row(
              children: [
                image,
                SizedBox.fromSize(size: const Size(16, 5)),
                Expanded(
                  child: ValueListenableBuilder<TitleCleanConfig>(
                    valueListenable: TopicRepository.titleCleanListenable,
                    builder: (context, cfg, _) => _ComicDescription(
                      title: comic.maxPage == null
                          ? _cleanedComicTitle(comic, cfg, titleCleanSurface)
                          : "[${comic.maxPage}P]${_cleanedComicTitle(comic, cfg, titleCleanSurface)}",
                      subtitle: comic.subtitle ?? '',
                      description: comic.description,
                      badge: badge ?? comic.language,
                      tags: comic.tags,
                      customTags: LocalManager().getCustomTags(
                        comic.sourceKey,
                        comic.id,
                      ),
                      maxLines: 2,
                      enableTranslate:
                          ComicSource.find(
                            comic.sourceKey,
                          )?.enableTagsTranslate ??
                          false,
                      rating: comic.stars,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBriefMode(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        Widget image = Container(
          decoration: BoxDecoration(
            color: context.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.toOpacity(0.2),
                blurRadius: 2,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: buildImage(context),
        );

        if (heroID != null || comic.id.isNotEmpty) {
          image = Hero(
            tag: comicCoverHeroTag(comic.sourceKey, comic.id, heroID),
            child: image,
          );
        }

        image = _wrapDraggable(context, image);

        return InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _onTap,
          onLongPress: enableLongPressed ? () => _onLongPressed(context) : null,
          onSecondaryTapDown: (detail) => onSecondaryTap(detail, context),
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(child: image),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: (() {
                        final subtitle = comic.subtitle
                            ?.replaceAll('\n', '')
                            .trim();
                        final text = comic.description.isNotEmpty
                            ? comic.description.split('|').join('\n')
                            : (subtitle?.isNotEmpty == true ? subtitle : null);
                        final fortSize = constraints.maxWidth < 80
                            ? 8.0
                            : constraints.maxWidth < 150
                            ? 10.0
                            : 12.0;

                        if (text == null) {
                          return const SizedBox();
                        }

                        var children = <Widget>[];
                        var lines = text.split('\n');
                        lines.removeWhere((e) => e.trim().isEmpty);
                        if (lines.length > 3) {
                          lines = lines.sublist(0, 3);
                        }
                        for (var line in lines) {
                          children.add(
                            Container(
                              margin: const EdgeInsets.fromLTRB(2, 0, 2, 2),
                              padding: constraints.maxWidth < 80
                                  ? const EdgeInsets.fromLTRB(3, 1, 3, 1)
                                  : constraints.maxWidth < 150
                                  ? const EdgeInsets.fromLTRB(4, 2, 4, 2)
                                  : const EdgeInsets.fromLTRB(5, 2, 5, 2),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: Colors.black.toOpacity(0.5),
                              ),
                              constraints: BoxConstraints(
                                maxWidth: constraints.maxWidth,
                              ),
                              child: Text(
                                line,
                                style: TextStyle(
                                  fontWeight: FontWeight.w500,
                                  fontSize: fortSize,
                                  color: Colors.white,
                                ),
                                textAlign: TextAlign.right,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          );
                        }
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: children,
                        );
                      })(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: ValueListenableBuilder<TitleCleanConfig>(
                  valueListenable: TopicRepository.titleCleanListenable,
                  builder: (context, cfg, _) => Text(
                    _cleanedComicTitle(comic, cfg, titleCleanSurface),
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                ),
              ),
            ],
          ).paddingHorizontal(6).paddingVertical(8),
        );
      },
    );
  }

  List<String> _splitText(String text) {
    var words = <String>[];
    var buffer = StringBuffer();
    var inBracket = false;
    String? prevBracket;
    for (var i = 0; i < text.length; i++) {
      var c = text[i];
      if (c == '[' || c == '(') {
        if (inBracket) {
          buffer.write(c);
        } else {
          if (buffer.isNotEmpty) {
            words.add(buffer.toString().trim());
            buffer.clear();
          }
          inBracket = true;
          prevBracket = c;
        }
      } else if (c == ']' || c == ')') {
        if (prevBracket == '[' && c == ']' || prevBracket == '(' && c == ')') {
          if (buffer.isNotEmpty) {
            words.add(buffer.toString().trim());
            buffer.clear();
          }
          inBracket = false;
        } else {
          buffer.write(c);
        }
      } else if (c == ',') {
        if (inBracket) {
          buffer.write(c);
        } else {
          words.add(buffer.toString().trim());
          buffer.clear();
        }
      } else {
        buffer.write(c);
      }
    }
    if (buffer.isNotEmpty) {
      words.add(buffer.toString().trim());
    }
    words.removeWhere((element) => element == "");
    words = words.toSet().toList();
    return words;
  }

  void block(BuildContext comicTileContext) {
    showDialog(
      context: App.rootContext,
      builder: (context) {
        var words = <String>[];
        var all = <String>[];
        all.addAll(_splitText(comic.title));
        if (comic.subtitle != null && comic.subtitle != "") {
          all.add(comic.subtitle!);
        }
        all.addAll(comic.tags ?? []);
        return StatefulBuilder(
          builder: (context, setState) {
            return ContentDialog(
              title: 'Block'.tl,
              content: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.min(400, context.height - 136),
                ),
                child: SingleChildScrollView(
                  child: Wrap(
                    runSpacing: 8,
                    spacing: 8,
                    children: [
                      for (var word in all)
                        OptionChip(
                          text: (comic.tags?.contains(word) ?? false)
                              ? word.translateTagIfNeed
                              : word,
                          isSelected: words.contains(word),
                          onTap: () {
                            setState(() {
                              if (!words.contains(word)) {
                                words.add(word);
                              } else {
                                words.remove(word);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                ).paddingHorizontal(16),
              ),
              actions: [
                Button.filled(
                  onPressed: () {
                    context.pop();
                    final migrated =
                        appdata.settings['comicFilterBlockedWordsMigrated']
                            as bool? ??
                        false;
                    if (migrated) {
                      final rulesRaw = appdata.settings['comicFilterRules'];
                      final List<Map<String, dynamic>> rulesJson = [];
                      if (rulesRaw is List) {
                        for (final e in rulesRaw) {
                          if (e is Map<String, dynamic>) {
                            rulesJson.add(Map<String, dynamic>.from(e));
                          } else if (e is Map) {
                            rulesJson.add(Map<String, dynamic>.from(e));
                          }
                        }
                      }
                      for (var word in words) {
                        final w = word.trim();
                        if (w.isEmpty) continue;
                        final existingIdx = rulesJson.indexWhere(
                          (r) =>
                              r['type'] == FilterRuleType.keyword.name &&
                              r['mode'] == FilterMode.exclude.name &&
                              (r['pattern'] as String?)?.trim() == w &&
                              r['sourceKey'] == null &&
                              r['contexts'] == null,
                        );
                        if (existingIdx != -1) {
                          rulesJson[existingIdx]['enabled'] = true;
                        } else {
                          final newRule = ComicFilterRule(
                            id: DateTime.now().microsecondsSinceEpoch
                                .toString(),
                            type: FilterRuleType.keyword,
                            mode: FilterMode.exclude,
                            pattern: w,
                            sourceKey: null,
                            contexts: null,
                            enabled: true,
                          );
                          rulesJson.add(newRule.toJson());
                        }
                      }
                      appdata.settings['comicFilterRules'] = rulesJson;
                    } else {
                      for (var word in words) {
                        if (!appdata.settings['blockedWords'].contains(word)) {
                          appdata.settings['blockedWords'].add(word);
                        }
                      }
                    }
                    appdata.saveData();
                    ComicFilter.instance.invalidate();
                    context.showMessage(message: 'Blocked'.tl);
                  },
                  child: Text('Block'.tl),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _ComicDescription extends StatelessWidget {
  const _ComicDescription({
    required this.title,
    required this.subtitle,
    required this.description,
    required this.enableTranslate,
    this.badge,
    this.maxLines = 2,
    this.tags,
    this.customTags,
    this.rating,
  });

  final String title;
  final String subtitle;
  final String description;
  final String? badge;
  final List<String>? tags;
  final List<String>? customTags;
  final int maxLines;
  final bool enableTranslate;
  final double? rating;

  @override
  Widget build(BuildContext context) {
    final mergedTags = <String>[];
    if (tags != null) {
      for (final tag in tags!) {
        final clean = tag.trim();
        if (clean.isNotEmpty) {
          mergedTags.add(clean.replaceAll("\n", " "));
        }
      }
    }
    if (customTags != null) {
      for (final tag in customTags!) {
        final clean = tag.trim();
        if (clean.isNotEmpty && !mergedTags.contains(clean)) {
          mergedTags.add(clean.replaceAll("\n", " "));
        }
      }
    }
    final customTagSet = customTags == null
        ? <String>{}
        : customTags!.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    var enableTranslate =
        App.locale.languageCode == 'zh' && this.enableTranslate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title.trim(),
          style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14.0),
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          softWrap: true,
        ),
        if (subtitle != "")
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 10.0,
              color: context.colorScheme.onSurface.toOpacity(0.7),
            ),
            maxLines: 1,
            softWrap: true,
            overflow: TextOverflow.ellipsis,
          ),
        const SizedBox(height: 4),
        if (mergedTags.isNotEmpty)
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxHeight < 22) {
                  return Container();
                }
                int cnt = (constraints.maxHeight - 22).toInt() ~/ 25;
                return Container(
                  clipBehavior: Clip.antiAlias,
                  height: 21 + cnt * 24,
                  width: double.infinity,
                  decoration: const BoxDecoration(),
                  child: Wrap(
                    runAlignment: WrapAlignment.start,
                    clipBehavior: Clip.antiAlias,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    spacing: 4,
                    runSpacing: 3,
                    children: [
                      for (var s in mergedTags)
                        Container(
                          height: 21,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * 0.45,
                          ),
                          decoration: BoxDecoration(
                            color: customTagSet.contains(s)
                                ? Colors.transparent
                                : (s == "Unavailable"
                                      ? context.colorScheme.errorContainer
                                      : context.colorScheme.secondaryContainer),
                            borderRadius: BorderRadius.circular(8),
                            border: customTagSet.contains(s)
                                ? Border.all(
                                    color: context.colorScheme.outline,
                                    width: 1,
                                  )
                                : null,
                          ),
                          child: Center(
                            widthFactor: 1,
                            child: Text(
                              enableTranslate
                                  ? TagsTranslation.translateTag(s)
                                  : s.split(':').last,
                              style: TextStyle(
                                fontSize: 12,
                                color: customTagSet.contains(s)
                                    ? context.colorScheme.primary
                                    : null,
                              ),
                              softWrap: true,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                        ),
                    ],
                  ),
                ).toAlign(Alignment.topCenter);
              },
            ),
          )
        else
          const Spacer(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (rating != null) StarRating(value: rating!, size: 18),
                  Text(
                    description,
                    style: const TextStyle(fontSize: 12.0),
                    maxLines: (tags == null || tags!.isEmpty) ? 3 : 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (badge != null)
              Container(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                  borderRadius: const BorderRadius.all(Radius.circular(8)),
                ),
                child: Center(
                  child: Text(
                    "${badge![0].toUpperCase()}${badge!.substring(1).toLowerCase()}",
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ReadingHistoryPainter extends CustomPainter {
  final int page;
  final int? maxPage;

  const _ReadingHistoryPainter(this.page, this.maxPage);

  @override
  void paint(Canvas canvas, Size size) {
    if (maxPage == null) {
      final textPainter = TextPainter(
        text: TextSpan(
          text: "$page",
          style: TextStyle(fontSize: size.width * 0.8, color: Colors.white),
        ),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(
          (size.width - textPainter.width) / 2,
          (size.height - textPainter.height) / 2,
        ),
      );
    } else if (page == maxPage) {
      final paint = Paint()
        ..color = Colors.white
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      canvas.drawLine(
        Offset(size.width * 0.2, size.height * 0.5),
        Offset(size.width * 0.45, size.height * 0.75),
        paint,
      );
      canvas.drawLine(
        Offset(size.width * 0.45, size.height * 0.75),
        Offset(size.width * 0.85, size.height * 0.3),
        paint,
      );
    } else {
      final textPainter = TextPainter(
        text: TextSpan(
          text: "$page",
          style: TextStyle(fontSize: size.width * 0.8, color: Colors.white),
        ),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();
      textPainter.paint(canvas, const Offset(0, 0));
      final textPainter2 = TextPainter(
        text: TextSpan(
          text: "/$maxPage",
          style: TextStyle(fontSize: size.width * 0.5, color: Colors.white),
        ),
        textDirection: TextDirection.ltr,
      );
      textPainter2.layout();
      textPainter2.paint(
        canvas,
        Offset(
          size.width - textPainter2.width,
          size.height - textPainter2.height,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return oldDelegate is! _ReadingHistoryPainter ||
        oldDelegate.page != page ||
        oldDelegate.maxPage != maxPage;
  }
}

class SliverGridComics extends StatefulWidget {
  const SliverGridComics({
    super.key,
    required this.comics,
    this.filterScope = FilterScope.network,
    this.filterContext,
    this.disableFilter = false,
    this.onItemBuild,
    this.onLastItemBuild,
    this.badgeBuilder,
    this.menuBuilder,
    this.onTap,
    this.onLongPressed,
    this.selections,
    this.overlayBuilder,
    this.fittedCols,
    this.fittedItemWidth,
    this.fittedItemHeight,
    this.titleCleanSurface = TitleCleanSurface.globalOther,
  });

  final TitleCleanSurface titleCleanSurface;
  final int? fittedCols;
  final double? fittedItemWidth;
  final double? fittedItemHeight;
  final List<Comic> comics;
  final FilterScope filterScope;
  final FilterContext? filterContext;
  final bool disableFilter;
  final Map<Comic, bool>? selections;
  final void Function(int index)? onItemBuild;
  final void Function()? onLastItemBuild;
  final String? Function(Comic)? badgeBuilder;
  final List<MenuEntry> Function(Comic)? menuBuilder;
  final void Function(Comic, int heroID)? onTap;
  final void Function(Comic, int heroID)? onLongPressed;
  final Widget Function(Comic)? overlayBuilder;

  @override
  State<SliverGridComics> createState() => _SliverGridComicsState();
}

class _SliverGridComicsState extends State<SliverGridComics> {
  List<Comic> comics = [];
  List<int> heroIDs = [];

  static int _nextHeroID = 0;

  void generateHeroID() {
    heroIDs.clear();
    for (var i = 0; i < comics.length; i++) {
      heroIDs.add(_nextHeroID++);
    }
  }

  void _updateComics() {
    comics.clear();
    for (var comic in widget.comics) {
      if (widget.disableFilter ||
          isBlocked(
                comic,
                scope: widget.filterScope,
                context: widget.filterContext,
              ) ==
              null) {
        comics.add(comic);
      }
    }
    generateHeroID();
  }

  @override
  void didUpdateWidget(covariant SliverGridComics oldWidget) {
    if (!comics.isEqualTo(widget.comics) ||
        oldWidget.filterScope != widget.filterScope ||
        oldWidget.filterContext != widget.filterContext ||
        oldWidget.disableFilter != widget.disableFilter) {
      _updateComics();
    }
    super.didUpdateWidget(oldWidget);
  }

  @override
  void initState() {
    _updateComics();
    HistoryManager().addListener(update);
    ComicFilter.instance.addListener(update);
    super.initState();
  }

  @override
  void dispose() {
    HistoryManager().removeListener(update);
    ComicFilter.instance.removeListener(update);
    super.dispose();
  }

  void update() {
    if (!mounted) return;
    setState(() {
      _updateComics();
    });
  }

  @override
  Widget build(BuildContext context) {
    return _SliverGridComics(
      comics: comics,
      heroIDs: heroIDs,
      selection: widget.selections,
      onItemBuild: widget.onItemBuild,
      onLastItemBuild: widget.onLastItemBuild,
      badgeBuilder: widget.badgeBuilder,
      menuBuilder: widget.menuBuilder,
      onTap: widget.onTap,
      onLongPressed: widget.onLongPressed,
      overlayBuilder: widget.overlayBuilder,
      fittedCols: widget.fittedCols,
      fittedItemWidth: widget.fittedItemWidth,
      fittedItemHeight: widget.fittedItemHeight,
      titleCleanSurface: widget.titleCleanSurface,
    );
  }
}

class _UpdatableSliverGrid extends SliverGrid {
  const _UpdatableSliverGrid({
    super.key,
    required super.delegate,
    required super.gridDelegate,
  });

  @override
  void updateRenderObject(BuildContext context, RenderSliverGrid renderObject) {
    super.updateRenderObject(context, renderObject);
    renderObject.markNeedsLayout();
  }
}

class _SliverGridComics extends StatelessWidget {
  const _SliverGridComics({
    super.key,
    required this.comics,
    required this.heroIDs,
    this.onItemBuild,
    this.onLastItemBuild,
    this.badgeBuilder,
    this.menuBuilder,
    this.onTap,
    this.onLongPressed,
    this.selection,
    this.overlayBuilder,
    this.fittedCols,
    this.fittedItemWidth,
    this.fittedItemHeight,
    this.titleCleanSurface = TitleCleanSurface.globalOther,
  });

  final TitleCleanSurface titleCleanSurface;
  final int? fittedCols;
  final double? fittedItemWidth;
  final double? fittedItemHeight;

  final List<Comic> comics;
  final List<int> heroIDs;
  final Map<Comic, bool>? selection;
  final void Function(int index)? onItemBuild;
  final void Function()? onLastItemBuild;
  final String? Function(Comic)? badgeBuilder;
  final List<MenuEntry> Function(Comic)? menuBuilder;
  final void Function(Comic, int heroID)? onTap;
  final void Function(Comic, int heroID)? onLongPressed;
  final Widget Function(Comic)? overlayBuilder;

  @override
  Widget build(BuildContext context) {
    return _UpdatableSliverGrid(
      delegate: SliverChildBuilderDelegate((context, index) {
        onItemBuild?.call(index);
        if (index == comics.length - 1) {
          onLastItemBuild?.call();
        }

        final comicValue = comics[index];
        final badge = badgeBuilder?.call(comicValue);
        final isSelected = selection == null
            ? false
            : selection![comicValue] ?? false;
        final base = ComicTile(
          comic: comicValue,
          badge: badge,
          menuOptions: menuBuilder?.call(comicValue),
          onTap: onTap != null
              ? () => onTap!(comicValue, heroIDs[index])
              : null,
          onLongPressed: onLongPressed != null
              ? () => onLongPressed!(comicValue, heroIDs[index])
              : null,
          heroID: heroIDs[index],
          titleCleanSurface: titleCleanSurface,
        );

        final content = selection == null
            ? base
            : AnimatedContainer(
                key: ValueKey(comicValue.id),
                duration: const Duration(milliseconds: 150),
                decoration: BoxDecoration(
                  color: isSelected
                      ? Theme.of(
                          context,
                        ).colorScheme.secondaryContainer.toOpacity(0.72)
                      : null,
                  borderRadius: BorderRadius.circular(12),
                ),
                margin: const EdgeInsets.all(4),
                child: base,
              );

        if (overlayBuilder == null) {
          return content;
        }

        return Stack(
          children: [
            Positioned.fill(child: content),
            Positioned(
              top: 8,
              right: 8,
              child: IgnorePointer(child: overlayBuilder!(comicValue)),
            ),
          ],
        );
      }, childCount: comics.length),
      gridDelegate: SliverGridDelegateWithComics(
        fittedCols: fittedCols,
        fittedItemWidth: fittedItemWidth,
        fittedItemHeight: fittedItemHeight,
      ),
    );
  }
}

/// return true if blocked, or null if not blocked
bool? isBlocked(
  Comic item, {
  FilterScope scope = FilterScope.network,
  FilterContext? context,
}) {
  if (ComicFilter.instance.shouldHide(item, scope: scope, context: context)) {
    return true;
  }
  return null;
}

/// Shared list page-turn button: original vertical page selector
/// (Back/Next FilledButton, width 84) and horizontal viewport
/// prev/next both use this; only label/icon and action differ.
class ListPageButton extends StatelessWidget {
  const ListPageButton({
    super.key,
    required this.onPressed,
    this.label,
    this.icon,
  });
  final VoidCallback? onPressed;
  final String? label;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final child = icon != null ? Icon(icon) : Text(label ?? '');
    return FilledButton(
      onPressed: onPressed,
      child: child,
    ).fixWidth(icon != null ? 44 : 84);
  }
}

/// Reports a sliver's real laid-out scroll extent (header measurement,
/// replacing fixed height estimates).
class _MeasuredSliver extends SingleChildRenderObjectWidget {
  const _MeasuredSliver({required this.onExtent, required super.child});
  final ValueChanged<double> onExtent;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasuredSliver(onExtent);
  @override
  void updateRenderObject(BuildContext context, _RenderMeasuredSliver r) =>
      r.onExtent = onExtent;
}

class _RenderMeasuredSliver extends RenderProxySliver {
  _RenderMeasuredSliver(this.onExtent);
  ValueChanged<double> onExtent;
  double? _last;
  @override
  void performLayout() {
    super.performLayout();
    final extent = geometry?.scrollExtent ?? 0;
    if (_last == null || (extent - _last!).abs() > 0.5) {
      _last = extent;
      WidgetsBinding.instance.addPostFrameCallback((_) => onExtent(extent));
    }
  }
}

class ComicList extends StatefulWidget {
  static const int defaultCursorRestoreMaxPages = 5;

  const ComicList({
    super.key,
    this.loadPage,
    this.loadNext,
    this.leadingSliver,
    this.trailingSliver,
    this.errorLeading,
    this.menuBuilder,
    this.controller,
    this.refreshHandlerCallback,
    this.enablePageStorage = false,
    this.filterContext,
    this.filterScope = FilterScope.network,
    this.disableAutoFill = false,
    this.disableHiddenIndicator = false,
    this.nativeExclusionCount = 0,
    this.initialData,
    this.initialMaxPage,
    this.initialPage,
    this.initialScrollOffset,
    this.initialNextCursor,
    this.initialHasMore,
    this.cursorRestoreMaxPages = defaultCursorRestoreMaxPages,
    this.onDataUpdated,
    this.onCursorDataUpdated,
    this.surface,
    this.titleCleanSurface,
    this.titleVisibility,
    this.onTitleShowGestureAgain,
    this.revalidateInitialData = false,
    this.onInitialRevalidateError,
  });

  final Future<Res<List<Comic>>> Function(int page)? loadPage;

  final Future<Res<List<Comic>>> Function(String? next)? loadNext;

  final Widget? leadingSliver;

  final Widget? trailingSliver;

  final Widget? errorLeading;

  final List<MenuEntry> Function(Comic)? menuBuilder;

  final ScrollController? controller;

  final void Function(VoidCallback c)? refreshHandlerCallback;

  final bool enablePageStorage;

  final FilterContext? filterContext;

  final FilterScope filterScope;

  final bool disableAutoFill;

  final bool disableHiddenIndicator;

  final int nativeExclusionCount;

  final Map<int, List<Comic>>? initialData;

  final int? initialMaxPage;

  final int? initialPage;

  final double? initialScrollOffset;

  final String? initialNextCursor;

  final bool? initialHasMore;

  final int cursorRestoreMaxPages;

  final void Function(Map<int, List<Comic>> pagesData, int? maxPage)?
  onDataUpdated;

  final void Function(
    Map<int, List<Comic>> pagesData,
    String? nextCursor,
    bool hasMore,
  )?
  onCursorDataUpdated;

  /// List surface for per-surface scroll-direction config
  /// (search/favorites/category/explore/ranking/networkFavorites).
  final String? surface;
  final TitleCleanSurface? titleCleanSurface;
  TitleCleanSurface get effectiveTitleCleanSurface =>
      titleCleanSurface ?? mapComicListSurface(surface);

  /// Per-list title controller shared with this page's Appbar.
  final TitleBarVisibility? titleVisibility;

  /// Second cross-axis show-swipe while the title overlay is already
  /// visible (e.g. open the filter panel). [swipeDirection] is the
  /// show-swipe direction: right for vertical lists, down for
  /// horizontal lists; panel entry follows it.
  final void Function(Offset swipeDirection)? onTitleShowGestureAgain;

  /// Snapshot-first mode: show [initialData] immediately, revalidate
  /// page 1 in the background, atomically replace on success, and
  /// retain the snapshot (via [onInitialRevalidateError]) on failure.
  /// Default false: every other caller is unchanged.
  final bool revalidateInitialData;
  final void Function(String error)? onInitialRevalidateError;

  @override
  State<ComicList> createState() => ComicListState();
}

/// Computes the 1-based page number corresponding to [maxIndex]
/// in the filtered display comics list given the list of filtered item counts
/// per page [filteredCounts].
int computeViewedPageFromFilteredCounts(
  int maxIndex,
  List<int> filteredCounts,
) {
  if (filteredCounts.isEmpty) return 1;
  int cumulative = 0;
  for (int i = 0; i < filteredCounts.length; i++) {
    cumulative += filteredCounts[i];
    if (maxIndex < cumulative) {
      return i + 1;
    }
  }
  return filteredCounts.length;
}

class ComicListState extends State<ComicList> {
  int _generation = 0;

  int? _maxPage;

  final Map<int, List<Comic>> _data = {};

  int _page = 1;

  String? _error;

  final Map<int, bool> _loading = {};

  String? _nextUrl;

  bool _tempShowFilter = false;

  bool _revalidatingInitial = false;

  int _chainCount = 0;

  bool _inFlightAutoFill = false;

  double? _pendingInitialScrollOffset;

  int? _restoringTargetPage;

  late bool enablePageStorage = widget.enablePageStorage;

  double get currentScrollOffset {
    final pos = _smoothScrollKey.currentState?.position;
    return (pos != null && pos.hasContentDimensions) ? pos.pixels : 0.0;
  }

  int get generation => _generation;

  final _smoothScrollKeys = <int, GlobalKey<SmoothScrollProviderState>>{};

  GlobalKey<SmoothScrollProviderState> get _smoothScrollKey => _smoothScrollKeys
      .putIfAbsent(_page, () => GlobalKey<SmoothScrollProviderState>());
  QuickNavPane? _cachedPane;

  bool _isPageTurning = false;
  // Manual vertical scrolling NEVER turns the data page in
  // paging mode (reaching/overscrolling the end included).
  // Only explicit gesture buttons / page selector turn it;
  // continuous mode load-more appends within the list.
  void _programmaticJump(void Function() jump) => jump();

  // Per-page scroll offsets remembered in-state so PageSelector
  // Back/Next restores position even where PageStorage is not
  // enabled (category/ranking/search).
  final _pageOffsets = <int, double>{};
  int? _failedPageTarget; // optimistic turn failed; retry goes here
  // Monotonic token for the in-flight optimistic turn: refresh (or a
  // newer turn) invalidates it, so a stale turn can neither roll back
  // over refreshed state nor clear a newer turn's _isPageTurning.
  int _pageTurnToken = 0;
  // Bumped by refresh() so the scrollable's PageStorageKey changes and
  // the pre-refresh scroll offset is not restored after reload.
  // Persisted in storeState so a remount after refresh keeps the new
  // epoch instead of resurrecting the old offset.
  int _scrollStorageEpoch = 0;

  PageStorageKey<String>? get _scrollStorageKey => !enablePageStorage
      ? null
      : PageStorageKey(
          _scrollStorageEpoch == 0
              ? 'scroll$_page'
              : 'scroll$_page@$_scrollStorageEpoch',
        );

  bool get isPagingMode => appdata.settings['comicListDisplayMode'] == 'paging';

  ListScrollDirection get listScrollMode =>
      ListScrollDirectionPrefs.resolve(widget.surface);
  bool get isHorizontalList => listScrollMode == ListScrollDirection.horizontal;
  bool get isVerticalSwipePage =>
      listScrollMode == ListScrollDirection.verticalSwipePage;
  bool _swipePageFired = false;
  // Cross-axis swipe tracking: single pointer, total displacement
  // direction, edge-start exclusion (system back / drawer gestures).
  int? _swipePointer;
  Offset _swipeTotal = Offset.zero;
  double? _continuousSavedOffset;
  final _activePointers = <int>{};
  bool _swipeInvalid = false;
  DateTime? _swipeDownAt;
  bool _swipeMovedEarly = false;
  // Horizontal PageView drag guard: while true the viewport must not
  // flip for the current pointer (edge start, editable start,
  // long-press-then-drag, multi-touch, secondary button).
  bool _hDragBlocked = false;
  bool _hPanZoomBlocked = false;
  int _hIndexAtPointerDown = 0;
  Timer? _hLongPressGuardTimer;
  void _resetHDragGuard() {
    _hLongPressGuardTimer?.cancel();
    _hDragBlocked = false;
    _hPanZoomBlocked = false;
    _activePointers.clear();
    _swipePointer = null;
    _swipeInvalid = false;
  }

  void _setHDragBlocked(bool value, {bool snapBack = false}) {
    if (_hDragBlocked != value) {
      _hDragBlocked = value;
      if (mounted) setState(() {});
    }
    if (snapBack) {
      final target = _hIndexAtPointerDown;
      final gen = _generation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || gen != _generation || !_hPageController.hasClients) {
          return;
        }
        final page = _hPageController.page;
        if (page != null && (page - target).abs() > 0.001) {
          _hIndex = target;
          _hPageController.jumpToPage(target);
        }
      });
    }
  }

  bool _startsInEditable(PointerEvent e) {
    try {
      final result = HitTestResult();
      GestureBinding.instance.hitTestInView(result, e.position, e.viewId);
      return result.path.any((entry) {
        final t = entry.target.runtimeType.toString();
        return t.contains('Editable') || t.contains('Selectable');
      });
    } catch (_) {
      return false;
    }
  }

  void _swipeDown(PointerDownEvent e, {required bool fromEdge}) {
    _activePointers.add(e.pointer);
    if (_activePointers.length > 1) {
      // Multi-touch: invalidate the whole gesture until all lift,
      // so a second finger cannot re-arm flip/filter triggers.
      _swipeInvalid = true;
      return;
    }
    _swipePointer = e.pointer;
    _swipeTotal = Offset.zero;
    _swipeDownAt = DateTime.now();
    _swipeMovedEarly = false;
    _swipeInvalid =
        fromEdge ||
        (e.buttons & kSecondaryMouseButton) != 0 ||
        (e.kind == PointerDeviceKind.mouse &&
            e.buttons != kPrimaryMouseButton) ||
        _startsInEditable(e);
  }

  bool _swipeMoveGuard(PointerMoveEvent e) {
    if (e.pointer != _swipePointer || _swipeInvalid) return false;
    if ((e.buttons & kSecondaryMouseButton) != 0) {
      _swipeInvalid = true;
      return false;
    }
    final elapsed = _swipeDownAt == null
        ? Duration.zero
        : DateTime.now().difference(_swipeDownAt!);
    // Include the current delta: the move that first crosses the
    // early-move distance counts, not only the following one.
    if ((_swipeTotal + e.delta).distance > 12 && elapsed <= kLongPressTimeout) {
      _swipeMovedEarly = true;
    }
    // Held still past the long-press timeout (~500ms, when the tile
    // menu appears), then dragged: not a swipe-page/title gesture and
    // must not flip the horizontal viewport either. The guard window
    // is kLongPressTimeout itself, not a longer grace period, so a
    // drag starting right after the menu shows is already invalid.
    if (!_swipeMovedEarly &&
        elapsed > kLongPressTimeout &&
        !_swipePageFired &&
        !_titleGestureFired) {
      _swipeInvalid = true;
      if (isHorizontalList) _setHDragBlocked(true, snapBack: true);
      return false;
    }
    return true;
  }

  void _swipeEnd(PointerEvent e) {
    _activePointers.remove(e.pointer);
    if (_activePointers.isNotEmpty) return;
    _swipePointer = null;
    _crossDrag = 0;
    _hVerticalDrag = 0;
    _titleGestureFired = false;
    _swipePageFired = false;
    _swipeInvalid = false;
  }

  /// Vertical + horizontal swipe: left = previous data page,
  /// right = next data page (direct flip, optimistic paging).
  /// Continuous mode has no discrete page to replace: next loads the
  /// next data page (append), prev returns to the top.
  void _swipeFlipPage(int delta) {
    if (isCurrentlyLoading) return;
    if (isPagingMode) {
      if (delta > 0) {
        if (hasMorePages) _boundaryNextPage();
      } else if (_page > 1) {
        _boundaryPrevPage();
      }
    } else if (delta > 0) {
      final pos = _smoothScrollKey.currentState?.position;
      if (_continuousSavedOffset != null &&
          pos != null &&
          pos.hasContentDimensions &&
          pos.pixels <= pos.minScrollExtent + 1) {
        // Right swipe after a left-swipe-to-top restores position.
        final target = _continuousSavedOffset!;
        _continuousSavedOffset = null;
        _programmaticJump(
          () => pos.jumpTo(
            target.clamp(pos.minScrollExtent, pos.maxScrollExtent),
          ),
        );
      } else if (hasMorePages && _error == null) {
        _checkAndLoadNextPage();
      }
    } else {
      final pos = _smoothScrollKey.currentState?.position;
      if (pos != null &&
          pos.hasContentDimensions &&
          pos.pixels > pos.minScrollExtent + 1) {
        _continuousSavedOffset = pos.pixels;
        _programmaticJump(() => pos.jumpTo(pos.minScrollExtent));
      }
    }
  }

  final _hPageController = PageController();
  int _hIndex = 0;
  int _hPageCount = 1;
  final _hHeaderExtents = <String, double>{};
  String? _hAnchorKey;
  int _hAnchorIndex = 0;
  String? _hLayoutSig;
  bool _hPendingLast = false;
  double _hVerticalDrag = 0;
  double _crossDrag = 0;
  bool? _lastTopBlank;
  bool _titleGestureFired = false;
  void _handleTitleCrossGesture(Offset swipeDirection) {
    // One toggle per pointer: a long show-swipe must not continue
    // into the second-trigger (filter panel) in the same drag.
    if (_titleGestureFired) return;
    _titleGestureFired = true;
    final v = widget.titleVisibility;
    if (v == null) return;
    final show = swipeDirection.dx > 0 || swipeDirection.dy > 0;
    if (show && v.value) {
      // Title already visible: second show-swipe opens filter panel.
      widget.onTitleShowGestureAgain?.call(swipeDirection);
    } else {
      v.value = show;
    }
  }

  void _hResetViewport({bool last = false}) {
    _hAnchorKey = null;
    _hAnchorIndex = 0;
    _hLayoutSig = null;
    _hPendingLast = last;
    if (!last) {
      _hIndex = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hPageController.hasClients) {
          _hPageController.jumpToPage(0);
        }
      });
    }
  }

  void _hMeasureHeader(String part, double extent) {
    if ((_hHeaderExtents[part] ?? -1) == extent) return;
    _hHeaderExtents[part] = extent;
    if (mounted) setState(() {});
  }

  void _hGo(int delta) {
    final target = (_hIndex + delta).clamp(0, _hPageCount - 1);
    if (target == _hIndex) {
      // At viewport end: paging mode turns data page, continuous loads.
      if (delta > 0) {
        if (isPagingMode) {
          if (hasMorePages && !isCurrentlyLoading) _boundaryNextPage();
        }
        // A later-page error must not permanently block loading: an
        // explicit next at the viewport end retries the failed page.
        else if (_error != null) {
          _retryContinuousLoad();
        } else if (hasMorePages && !isCurrentlyLoading)
          _checkAndLoadNextPage();
      } else if (isPagingMode && _page > 1 && !isCurrentlyLoading) {
        _boundaryPrevPage();
      }
      return;
    }
    _hPageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  String get pageBoundaryMode {
    if (appdata.settings['quickNavEnabled'] == false) return 'off';
    final v = appdata.settings['quickNavPageBoundary'];
    if (v == 'down' || v == 'both') return v as String;
    return 'off';
  }

  int get prefetchPages {
    if (appdata.settings['quickNavEnabled'] == false) return 0;
    final val = appdata.settings['quickNavPrefetchPages'];
    if (val is int && val > 0 && val <= 3) return val;
    if (val is num && val.toInt() > 0 && val.toInt() <= 3) return val.toInt();
    return 0;
  }

  final Map<int, Future<void>> _inFlightLoadFutures = {};
  final Set<int> _silentLoadingPages = {};
  final Set<int> _prefetchFailedPages = {};
  bool _isPagingPrefetching = false;
  int _continuousPrefetchChainCount = 0;
  int _maxBuiltItemIndex = 0;
  int _viewedPage = 1;
  List<int> _filteredCounts = const [];
  int _lastLoadCompletedTime = 0;
  Timer? _prefetchTimer;
  double _accumulatedScrollDelta = 0.0;
  Size? _lastWindowSize;
  double? _lastCacheExtent;
  int _lastPrefetchPages = 0;

  int _computeViewedPage(int maxIndex) {
    if (_filteredCounts.isNotEmpty) {
      return computeViewedPageFromFilteredCounts(maxIndex, _filteredCounts);
    }
    if (_data.isEmpty) return 1;
    int cumulative = 0;
    for (int p = 1; p <= _data.length; p++) {
      cumulative += _data[p]?.length ?? 0;
      if (maxIndex < cumulative) {
        return p;
      }
    }
    return _data.length;
  }

  void _onItemBuild(int index) {
    if (isPagingMode) return;
    if (index > _maxBuiltItemIndex) {
      _maxBuiltItemIndex = index;
      final newViewedPage = _computeViewedPage(_maxBuiltItemIndex);
      if (newViewedPage > _viewedPage) {
        _viewedPage = newViewedPage;
        _continuousPrefetchChainCount = 0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _checkContinuousPrefetch();
        });
      }
    }
  }

  void _checkContinuousPrefetch() {
    if (!mounted || isPagingMode || _revalidatingInitial) return;
    final n = prefetchPages;
    final loadedPages = _data.length;
    final leadPages = loadedPages - _viewedPage;

    final pos = _smoothScrollKey.currentState?.position;
    final bool hasPositionInfo =
        pos != null && pos.hasContentDimensions && pos.viewportDimension > 0;
    final double? extentRatio = hasPositionInfo
        ? (pos.extentAfter / pos.viewportDimension)
        : null;
    final extentRatioStr = extentRatio != null
        ? extentRatio.toStringAsFixed(2)
        : "unknown";

    String decision = "skip";
    String reason = "";

    if (n <= 0) {
      reason = "prefetch disabled (N=0)";
    } else if (isCurrentlyLoading) {
      reason = "loading in progress";
    } else if (_error != null) {
      reason = "error present: $_error";
    } else if (!hasMorePages) {
      reason = "no more pages";
    } else if (_continuousPrefetchChainCount >= 10) {
      reason = "chain limit reached ($_continuousPrefetchChainCount)";
    } else {
      final shouldLoad = hasPositionInfo
          ? (leadPages < 1 || pos.extentAfter < (n + 1) * pos.viewportDimension)
          : (leadPages < 1);

      if (!shouldLoad) {
        reason =
            "buffer full: extentAfterRatio ($extentRatioStr) >= ${n + 1} and leadPages ($leadPages) >= 1";
      } else {
        final nextPage = loadedPages + 1;
        if (_loading[nextPage] == true) {
          reason = "page $nextPage already loading";
        } else if (_data[nextPage] != null) {
          reason = "page $nextPage already in cache";
        } else {
          final now = DateTime.now().millisecondsSinceEpoch;
          final elapsed = _lastLoadCompletedTime == 0
              ? 999999
              : (now - _lastLoadCompletedTime);
          if (elapsed < 400) {
            final remainingDelay = 400 - elapsed;
            decision = "scheduled ($remainingDelay ms)";
            reason = "rate limit safe interval (elapsed=${elapsed}ms < 400ms)";
            if (_prefetchTimer == null || !_prefetchTimer!.isActive) {
              _prefetchTimer = Timer(
                Duration(milliseconds: remainingDelay),
                () {
                  _lastLoadCompletedTime = 0;
                  if (mounted) _checkContinuousPrefetch();
                },
              );
            }
          } else {
            decision = "load (page $nextPage)";
          }
        }
      }
    }

    if (kDebugMode) {
      print(
        '[QuickNav] Continuous prefetch check: N=$n, targetBufferScreens=${n + 1}, maxBuiltItemIndex=$_maxBuiltItemIndex, viewedPage=$_viewedPage, loadedPages=$loadedPages, leadPages=$leadPages, extentAfterRatio=$extentRatioStr, filteredCounts=$_filteredCounts, decision=$decision${reason.isNotEmpty ? ", reason=$reason" : ""}',
      );
    }

    if (decision.startsWith("load")) {
      final nextPage = loadedPages + 1;
      _continuousPrefetchChainCount++;
      if (kDebugMode) {
        print('[QuickNav] Prefetch started: page $nextPage (continuous)');
      }
      _loadPage(nextPage);
    }
  }

  void _checkPagingPrefetch() {
    if (!mounted || !isPagingMode || _revalidatingInitial) return;
    final n = prefetchPages;
    if (n <= 0) return;
    if (_data[_page] == null) return;
    if (_isPagingPrefetching) return;

    final List<int> candidates = [];
    final maxP = _maxPage ?? (_page + n);
    for (int p = _page + 1; p <= _page + n && p <= maxP; p++) {
      if (_data[p] == null &&
          !_prefetchFailedPages.contains(p) &&
          _loading[p] != true) {
        candidates.add(p);
      }
    }

    if (pageBoundaryMode == 'both' && _page > 1) {
      final prevP = _page - 1;
      if (_data[prevP] == null &&
          !_prefetchFailedPages.contains(prevP) &&
          _loading[prevP] != true) {
        candidates.add(prevP);
      }
    }

    if (candidates.isEmpty) return;

    final targetPage = candidates.first;
    final gen = _generation;
    _isPagingPrefetching = true;
    if (kDebugMode) {
      print('[QuickNav] Prefetch started: page $targetPage (paging)');
    }
    _loadPage(targetPage, silent: true)
        .then((_) {
          if (gen != _generation) return; // refresh superseded this prefetch
          _isPagingPrefetching = false;
          if (mounted) {
            _checkPagingPrefetch();
          }
        })
        .catchError((e) {
          if (gen != _generation) return;
          _isPagingPrefetching = false;
          _prefetchFailedPages.add(targetPage);
          if (kDebugMode) {
            print('[QuickNav] Prefetch failed: page $targetPage (paging)');
          }
        });
  }

  bool get isCurrentlyLoading =>
      _loading.entries.any(
        (e) => e.value == true && !_silentLoadingPages.contains(e.key),
      ) ||
      _inFlightAutoFill ||
      _isPageTurning;

  ModalRoute? _safeModalRoute() {
    try {
      return ModalRoute.of(context);
    } catch (_) {
      return null;
    }
  }

  bool get hasMorePages => isPagingMode
      ? (_maxPage == null || _page < _maxPage!)
      : (_maxPage == null || _data.length < _maxPage!);

  /// Optimistic paged turn (search/category/explore/ranking lists):
  /// switch the visible page + loading indicator immediately, before the
  /// API returns. On failure roll back to the previous page and keep the
  /// error + retry visible (retry re-attempts [_failedPageTarget]).
  Future<bool> _goToPageOptimistic(
    int targetPage, {
    bool toBottom = false,
    bool restoreOffset = false,
  }) async {
    if (!mounted || targetPage < 1) return false;
    if (_maxPage != null && targetPage > _maxPage!) return false;
    if (_isPageTurning) return false;
    _pendingInitialScrollOffset = null;
    _restoringTargetPage = null;
    final previousPage = _page;
    final currentPos = _smoothScrollKey.currentState?.position;
    if (currentPos != null && currentPos.hasContentDimensions) {
      _pageOffsets[previousPage] = currentPos.pixels;
    }
    final previousHIndex = _hIndex;
    final previousAnchorKey = _hAnchorKey;
    final previousAnchorIndex = _hAnchorIndex;
    if (isHorizontalList) {
      _hResetViewport(last: targetPage < previousPage);
    }
    // Capture generation + turn token: if refresh() (or a newer turn)
    // supersedes this turn while the load is in flight, the stale
    // completion must not roll back over the refreshed state, restore
    // the old viewport, or clear the newer turn's loading flag.
    final gen = _generation;
    final turnToken = ++_pageTurnToken;
    bool isStale() =>
        !mounted || gen != _generation || turnToken != _pageTurnToken;
    _isPageTurning = true;
    setState(() {
      _error = null;
      _failedPageTarget = null;
      _page = targetPage; // immediate UI switch, data may still load
      _prefetchFailedPages.clear();
    });
    storeState();
    QuickNavController.instance.notifyListenersPostFrame();
    try {
      if (_data[targetPage] == null) {
        await _loadPage(targetPage);
      }
      if (isStale()) return false;
      if (_error != null || _data[targetPage] == null) {
        _hPendingLast = false;
        _hIndex = previousHIndex;
        _hAnchorKey = previousAnchorKey;
        _hAnchorIndex = previousAnchorIndex;
        _hLayoutSig = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!isStale() && _hPageController.hasClients) {
            _hPageController.jumpToPage(previousHIndex);
          }
        });
        setState(() {
          _page = previousPage; // rollback; _error stays visible
          _failedPageTarget = targetPage;
          _error ??= "Unknown error".tl;
        });
        storeState();
        return false;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isStale()) return;
        // PageSelector turns restore the PageStorage offset for the
        // target page (original behavior); only boundary turns land
        // explicitly at top/bottom.
        final pos = _smoothScrollKey.currentState?.position;
        if (pos != null && pos.hasContentDimensions) {
          if (!restoreOffset) {
            _programmaticJump(
              () => pos.jumpTo(toBottom ? pos.maxScrollExtent : 0.0),
            );
          } else if (_pageOffsets.containsKey(targetPage)) {
            final saved = _pageOffsets[targetPage]!.clamp(
              0.0,
              pos.maxScrollExtent,
            );
            _programmaticJump(() => pos.jumpTo(saved));
          } else if (!enablePageStorage) {
            _programmaticJump(() => pos.jumpTo(0.0));
          }
          // enablePageStorage with no in-state offset: the
          // PageStorageKey already restored the offset.
        }
        QuickNavController.instance.notifyListenersPostFrame();
        _checkPagingPrefetch();
      });
      return true;
    } finally {
      // Only the current turn clears the flag; a superseded turn
      // (refresh / newer turn) must not unlock the newer one.
      if (turnToken == _pageTurnToken) {
        _isPageTurning = false;
        if (mounted) QuickNavController.instance.notifyListenersPostFrame();
      }
    }
  }

  Future<bool> _boundaryNextPage() async {
    if (_maxPage != null && _page >= _maxPage!) return false;
    if (isCurrentlyLoading && !_isPageTurning) return false;
    return _goToPageOptimistic(_page + 1);
  }

  Future<bool> _boundaryPrevPage() async {
    if (_page <= 1) return false;
    if (isCurrentlyLoading && !_isPageTurning) return false;
    return _goToPageOptimistic(_page - 1, toBottom: true);
  }

  Map<int, List<Comic>> get data => _data;

  int get page => _page;

  @visibleForTesting
  String? get nextUrl => _nextUrl;

  @visibleForTesting
  int get viewedPage => _viewedPage;

  @visibleForTesting
  int get maxBuiltItemIndex => _maxBuiltItemIndex;

  @visibleForTesting
  bool get isPageTurning => _isPageTurning;

  @visibleForTesting
  int? get failedPageTarget => _failedPageTarget;

  @visibleForTesting
  String? get errorMessage => _error;

  @visibleForTesting
  int get horizontalViewportIndex => _hIndex;

  @visibleForTesting
  Future<bool> boundaryNextPage() => _boundaryNextPage();

  @visibleForTesting
  Future<bool> boundaryPrevPage() => _boundaryPrevPage();

  void _checkAndLoadNextPage() {
    if (_revalidatingInitial) return;
    if (kDebugMode) {
      print('[QuickNav] onLastItemBuild triggered');
    }
    if (!mounted) return;
    if (isCurrentlyLoading) return;
    if (_error != null) return;
    if (!hasMorePages) return;
    _chainCount = 0;
    _loadPage(_data.length + 1);
    QuickNavController.instance.notifyListenersPostFrame();
  }

  /// Explicit retry for continuous mode (first page or a later page):
  /// clears the error and immediately re-attempts the failed load
  /// instead of relying on a rebuild/scroll to re-trigger it. Auto
  /// triggers keep respecting _error, so a failing page does not loop.
  void _retryContinuousLoad() {
    if (!mounted || isCurrentlyLoading) return;
    setState(() => _error = null);
    if (_data[1] == null) {
      _loadPage(1);
    } else {
      _checkAndLoadNextPage();
    }
  }

  void _onAfterScroll() {
    if (!mounted) return;
    QuickNavController.instance.notifyListenersPostFrame();
    if (isPagingMode) return;
    _continuousPrefetchChainCount = 0;
    _checkContinuousPrefetch();
    if (_error != null) return;
    if (!hasMorePages) return;
    if (isCurrentlyLoading) return;
    final pos = _smoothScrollKey.currentState?.position;
    if (pos == null || !pos.hasContentDimensions) return;
    final nearBottom =
        pos.extentAfter <= pos.viewportDimension ||
        pos.pixels >= pos.maxScrollExtent - 1.0;
    if (nearBottom) {
      _checkAndLoadNextPage();
    }
  }

  void _handleQuickNavScroll(QuickNavScrollDirection direction) {
    if (isVerticalSwipePage) {
      _swipeFlipPage(direction == QuickNavScrollDirection.down ? 1 : -1);
      return;
    }
    if (isHorizontalList) {
      _hGo(direction == QuickNavScrollDirection.down ? 1 : -1);
      return;
    }
    if (direction == QuickNavScrollDirection.down) {
      if (isPagingMode) {
        final pos = _smoothScrollKey.currentState?.position;
        final atBottom =
            pos != null && pos.hasContentDimensions && pos.extentAfter <= 1.0;
        final canFlipDown = shouldQuickNavFlipPage(
          isPagingMode: true,
          atBoundary: atBottom,
          hasTargetPage: hasMorePages,
          isLoading: isCurrentlyLoading,
        );
        if (canFlipDown) {
          _boundaryNextPage();
          return;
        }
      }
      if (!isPagingMode) {
        final pos = _smoothScrollKey.currentState?.position;
        final atBottom =
            pos != null && pos.hasContentDimensions && pos.extentAfter <= 1.0;
        if (atBottom && hasMorePages && !isCurrentlyLoading && _error == null) {
          _checkAndLoadNextPage();
          return;
        }
      }
      _programmaticJump(
        () => _smoothScrollKey.currentState?.jumpByViewport(
          QuickNavScrollDirection.down,
        ),
      );
    } else {
      if (isPagingMode) {
        final pos = _smoothScrollKey.currentState?.position;
        final atTop =
            pos != null &&
            pos.hasContentDimensions &&
            pos.pixels <= pos.minScrollExtent + 1.0;
        final canFlipUp = shouldQuickNavFlipPage(
          isPagingMode: true,
          atBoundary: atTop,
          hasTargetPage: _page > 1,
          isLoading: isCurrentlyLoading,
        );
        if (canFlipUp) {
          _boundaryPrevPage();
          return;
        }
      }
      _programmaticJump(
        () => _smoothScrollKey.currentState?.jumpByViewport(
          QuickNavScrollDirection.up,
        ),
      );
    }
  }

  bool _canQuickNavDown() {
    if (!mounted) return false;
    if (_isPageTurning) return false;
    if (isVerticalSwipePage)
      return hasMorePages && !isCurrentlyLoading && _error == null;
    if (isHorizontalList) return _hIndex < _hPageCount - 1 || hasMorePages;
    final pos = _smoothScrollKey.currentState?.position;
    if (pos == null || !pos.hasContentDimensions) return true;
    final atBottom = pos.extentAfter <= 1.0;
    if (!atBottom) {
      return true;
    }
    if (isCurrentlyLoading) {
      return false;
    }
    return hasMorePages;
  }

  bool _canQuickNavUp() {
    if (!mounted) return false;
    if (isVerticalSwipePage) {
      if (isCurrentlyLoading || _error != null) return false;
      if (isPagingMode) return _page > 1;
      final pos = _smoothScrollKey.currentState?.position;
      return _continuousSavedOffset != null ||
          (pos != null &&
              pos.hasContentDimensions &&
              pos.pixels > pos.minScrollExtent + 1);
    }
    if (isHorizontalList) return _hIndex > 0 || (isPagingMode && _page > 1);
    if (_isPageTurning) return false;
    if (isPagingMode) {
      final pos = _smoothScrollKey.currentState?.position;
      if (pos != null && pos.hasContentDimensions) {
        final atTop = pos.pixels <= pos.minScrollExtent + 1.0;
        if (atTop) {
          if (_page <= 1) return false;
          if (isCurrentlyLoading) return false;
        }
      }
    }
    return true;
  }

  String? _quickNavDownLabel() {
    if (isPagingMode) {
      final pos = _smoothScrollKey.currentState?.position;
      final atBottom =
          pos != null && pos.hasContentDimensions && pos.extentAfter <= 1.0;
      final canFlipDown = atBottom && hasMorePages;
      if (canFlipDown) {
        return "Next page".tl;
      }
    }
    return "Scroll down".tl;
  }

  String? _quickNavUpLabel() {
    if (isPagingMode) {
      final pos = _smoothScrollKey.currentState?.position;
      final atTop =
          pos != null &&
          pos.hasContentDimensions &&
          pos.pixels <= pos.minScrollExtent + 1.0;
      final canFlipUp = atTop && _page > 1;
      if (canFlipUp) {
        return "Previous page".tl;
      }
    }
    return "Scroll up".tl;
  }

  String? _desktopId;

  void _updateQuickNavRegistration() {
    if (!mounted) return;
    final pane = PaneScope.of(context);
    _cachedPane = pane;
    _desktopId = DesktopScope.maybeOf(context);
    final route = _safeModalRoute();
    final routeVisible = route == null || (route.isCurrent && !route.offstage);
    bool tickerActive = true;
    try {
      tickerActive = TickerMode.valuesOf(context).enabled;
    } catch (_) {
      tickerActive = true;
    }
    final isForeground = routeVisible && tickerActive;
    if (isForeground) {
      QuickNavController.instance.register(
        pane,
        this,
        _handleQuickNavScroll,
        afterScroll: _onAfterScroll,
        canDown: _canQuickNavDown,
        canUp: _canQuickNavUp,
        downLabel: _quickNavDownLabel,
        upLabel: _quickNavUpLabel,
        isHorizontalList: () => isHorizontalList || isVerticalSwipePage,
        desktopId: _desktopId,
      );
    } else {
      QuickNavController.instance.unregister(pane, this, desktopId: _desktopId);
    }
  }

  Map<String, dynamic> get state => {
    'maxPage': _maxPage,
    'data': _data,
    'page': _page,
    'error': _error,
    'loading': _loading,
    'nextUrl': _nextUrl,
    'scrollStorageEpoch': _scrollStorageEpoch,
  };

  @override
  void initState() {
    super.initState();
    ComicFilter.instance.addListener(_onFilterChanged);
    _restoreInitialData();
    if (widget.revalidateInitialData &&
        widget.initialData != null &&
        widget.initialData!.isNotEmpty) {
      _revalidatingInitial = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _revalidatingInitial) _revalidateInitial();
      });
    }
  }

  Future<void> _revalidateInitial() async {
    final gen = _generation;
    try {
      final Res<List<Comic>> res;
      if (widget.loadPage != null) {
        res = await widget.loadPage!(1);
      } else if (widget.loadNext != null) {
        res = await widget.loadNext!(null);
      } else {
        _revalidatingInitial = false;
        return;
      }
      if (!mounted || gen != _generation) return;
      if (res.success) {
        final fresh = res.data;
        _observePageTags(fresh);
        try {
          ComicMetaCache().observeComics(fresh);
        } catch (_) {}
        setState(() {
          _data
            ..clear()
            ..[1] = fresh;
          _page = 1;
          _error = null;
          _revalidatingInitial = false;
          if (widget.loadPage != null) {
            _maxPage = res.subData is int ? res.subData as int : null;
            if (fresh.isEmpty) _maxPage ??= 1;
          } else {
            _nextUrl = res.subData?.toString();
            _maxPage = (fresh.isEmpty || _nextUrl == null) ? 1 : null;
          }
        });
        storeState();
        widget.onDataUpdated?.call(Map<int, List<Comic>>.from(_data), _maxPage);
        if (widget.loadPage == null) {
          widget.onCursorDataUpdated?.call(
            Map<int, List<Comic>>.from(_data),
            _nextUrl,
            _nextUrl != null && fresh.isNotEmpty,
          );
        }
        _checkAutoLoadNext();
      } else {
        // Retain snapshot; never stamp a full-screen error.
        setState(() => _revalidatingInitial = false);
        widget.onInitialRevalidateError?.call(
          res.errorMessage ?? 'Unknown error',
        );
      }
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() => _revalidatingInitial = false);
      widget.onInitialRevalidateError?.call(e.toString());
    }
  }

  void _restoreInitialData() {
    if (widget.initialData != null && widget.initialData!.isNotEmpty) {
      _data.clear();
      _data.addAll(widget.initialData!);
      _maxPage = widget.initialMaxPage;
      if (widget.initialPage != null && widget.initialPage! > 0) {
        if (_data.containsKey(widget.initialPage!)) {
          _page = widget.initialPage!;
        } else {
          _page = _data.keys.firstOrNull ?? 1;
        }
      } else {
        _page = _data.keys.firstOrNull ?? 1;
      }
      _viewedPage = _page;
      _maxBuiltItemIndex = 0;
      _continuousPrefetchChainCount = 0;
      _prefetchFailedPages.clear();
      _silentLoadingPages.clear();
      _inFlightLoadFutures.clear();
      _isPagingPrefetching = false;
      _isPageTurning = false;
      _inFlightAutoFill = false;

      if (widget.loadNext != null) {
        _nextUrl = widget.initialNextCursor;
        final hasMore = widget.initialHasMore ?? (_nextUrl != null);
        if (!hasMore || _nextUrl == null) {
          _maxPage = _data.length;
        }
      }

      if (widget.initialScrollOffset != null &&
          widget.initialScrollOffset! > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final pos = _smoothScrollKey.currentState?.position;
          if (pos != null && pos.hasContentDimensions) {
            final target = widget.initialScrollOffset!.clamp(
              0.0,
              pos.maxScrollExtent,
            );
            _programmaticJump(() => pos.jumpTo(target));
          }
        });
      }
    } else {
      final requestedPage = widget.initialPage;
      final requestedOffset = widget.initialScrollOffset;
      final hasScrollOffset = requestedOffset != null && requestedOffset > 0;
      final isCursorSource = widget.loadPage == null && widget.loadNext != null;
      final maxRestore = widget.cursorRestoreMaxPages < 1
          ? 1
          : widget.cursorRestoreMaxPages;

      if (requestedPage != null && requestedPage > 1) {
        if (isPagingMode) {
          if (isCursorSource && requestedPage > maxRestore) {
            _page = maxRestore;
            _restoringTargetPage = _page;
            _pendingInitialScrollOffset = null;
          } else {
            _page = requestedPage;
            _restoringTargetPage = _page;
            _pendingInitialScrollOffset = hasScrollOffset
                ? requestedOffset
                : null;
          }
        } else {
          _page = 1;
          _restoringTargetPage = null;
          _pendingInitialScrollOffset = hasScrollOffset
              ? requestedOffset
              : null;
        }
        _viewedPage = _page;
      } else if (hasScrollOffset) {
        _pendingInitialScrollOffset = requestedOffset;
      }
    }
  }

  void _applyPendingInitialScrollOffsetIfNeeded() {
    final pending = _pendingInitialScrollOffset;
    if (pending == null || pending <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingInitialScrollOffset != pending) return;
      final pos = _smoothScrollKey.currentState?.position;
      if (pos != null && pos.hasContentDimensions) {
        _pendingInitialScrollOffset = null;
        final target = pending.clamp(0.0, pos.maxScrollExtent);
        _programmaticJump(() => pos.jumpTo(target));
      }
    });
  }

  int _resolveFallbackPage() {
    if (_maxPage != null && _maxPage! >= 1) {
      if ((_data[_maxPage!]?.isNotEmpty ?? false) || _maxPage == 1) {
        return _maxPage!;
      }
      for (int p = _maxPage!; p >= 1; p--) {
        if (_data[p]?.isNotEmpty ?? false) {
          return p;
        }
      }
    }
    return 1;
  }

  @override
  void dispose() {
    widget.titleVisibility?.value = true;
    _generation++;
    _prefetchTimer?.cancel();
    _hLongPressGuardTimer?.cancel();
    _hPageController.dispose();
    ComicFilter.instance.removeListener(_onFilterChanged);
    if (_cachedPane != null) {
      QuickNavController.instance.unregister(
        _cachedPane!,
        this,
        desktopId: _desktopId,
      );
    }
    super.dispose();
  }

  void _onFilterChanged() {
    if (!mounted) return;
    if (_loading.values.any((e) => e == true)) return;
    _chainCount = 0;
    setState(() {});
    _checkAutoLoadNext();
  }

  bool _hasActiveFilterRules() {
    final enabled = appdata.settings['comicFilterEnabled'] as bool? ?? true;
    if (!enabled) return false;

    if (widget.filterScope == FilterScope.local) {
      final applyToLocal =
          appdata.settings['comicFilterApplyToLocal'] as bool? ?? false;
      if (!applyToLocal) return false;
    }

    if (widget.filterContext != null) {
      final ctxSettings = ComicFilter.instance.getContextSettings(
        widget.filterContext!,
      );
      if (!ctxSettings.enabled) return false;
    }

    final blockedWordsRaw = appdata.settings['blockedWords'];
    if (blockedWordsRaw is List &&
        blockedWordsRaw.whereType<String>().any((s) => s.trim().isNotEmpty)) {
      return true;
    }

    final rulesRaw = appdata.settings['comicFilterRules'];
    if (rulesRaw is List && rulesRaw.isNotEmpty) {
      return true;
    }

    return false;
  }

  void _checkAutoLoadNext() {
    if (!mounted || widget.disableAutoFill || _revalidatingInitial) return;
    final type = appdata.settings['comicListDisplayMode'];
    if (type == 'paging') return;

    final allComics = _data.values.expand((element) => element).toList();
    final visibleComics = _tempShowFilter
        ? allComics
        : allComics
              .where(
                (c) => !ComicFilter.instance.shouldHide(
                  c,
                  scope: widget.filterScope,
                  context: widget.filterContext,
                ),
              )
              .toList();

    final hasNext = _maxPage == null || _data.length < _maxPage!;
    final isLoading = _loading.values.any((e) => e == true);

    final shouldAuto = shouldAutoLoadNext(
      visibleCount: visibleComics.length,
      minThreshold: 8,
      hasNextPage: hasNext,
      isLoading: isLoading,
      inFlight: _inFlightAutoFill,
      chainCount: _chainCount,
      maxChainCount: 5,
      isTempShowFilter: _tempShowFilter,
      hasActiveFilterRules: _hasActiveFilterRules(),
    );

    if (shouldAuto) {
      _inFlightAutoFill = true;
      _chainCount++;
      final gen = _generation;
      _loadPage(_data.length + 1).then((_) {
        if (gen != _generation) return; // refresh superseded this fill
        _inFlightAutoFill = false;
        if (mounted && _error == null) {
          Future.microtask(() => _checkAutoLoadNext());
        }
      });
    }
  }

  void restoreState(Map<String, dynamic>? state) {
    if (state == null || !enablePageStorage) {
      return;
    }
    if (_revalidatingInitial) return;
    _maxPage = state['maxPage'];
    _data.clear();
    _data.addAll(state['data']);
    _page = state['page'];
    _error = state['error'];
    _loading.clear();
    _loading.addAll(state['loading']);
    _nextUrl = state['nextUrl'];
    _scrollStorageEpoch = state['scrollStorageEpoch'] as int? ?? 0;
    // A restored error retries the restored page, never a stale
    // optimistic-turn target from before the restore.
    _failedPageTarget = null;
    _maxBuiltItemIndex = 0;
    _viewedPage = _page;
    _continuousPrefetchChainCount = 0;
    _prefetchFailedPages.clear();
    _silentLoadingPages.clear();
    _inFlightLoadFutures.clear();
  }

  void storeState() {
    if (enablePageStorage) {
      PageStorage.of(context).writeState(context, state);
    }
  }

  void refresh() {
    // Invalidate the PageStorage scroll offset before the scrollable
    // is torn down: zero the current entry (same identifier the
    // Scrollable uses, via the scroll provider's context) and bump
    // the epoch so every page's key changes. Without this, Explore /
    // network-favorites reloads restored the pre-refresh offset
    // instead of returning to the top. The epoch is persisted by
    // storeState below, so a remount keeps the invalidated offset.
    if (enablePageStorage) {
      final scrollContext = _smoothScrollKey.currentState?.context;
      if (scrollContext != null) {
        try {
          PageStorage.of(scrollContext).writeState(scrollContext, 0.0);
        } catch (_) {}
      }
      _scrollStorageEpoch++;
    }
    _hResetViewport();
    _hHeaderExtents.clear();
    _resetHDragGuard();
    // Supersede any in-flight optimistic turn / autofill / prefetch:
    // their completions check generation/token and must not roll
    // back, re-fill, or clear flags belonging to the refreshed list.
    _pageTurnToken++;
    _revalidatingInitial = false;
    _isPageTurning = false;
    _inFlightAutoFill = false;
    _isPagingPrefetching = false;
    _prefetchTimer?.cancel();
    _prefetchTimer = null;
    _generation++;
    _data.clear();
    _page = 1;
    _maxPage = null;
    _error = null;
    // Clear the stale optimistic-turn target: if the refreshed first
    // page then fails, Retry must retry page 1, not jump to the old
    // failed page.
    _failedPageTarget = null;
    _nextUrl = null;
    _loading.clear();
    _chainCount = 0;
    _tempShowFilter = false;
    _maxBuiltItemIndex = 0;
    _viewedPage = 1;
    _continuousPrefetchChainCount = 0;
    _prefetchFailedPages.clear();
    _silentLoadingPages.clear();
    _inFlightLoadFutures.clear();
    _pendingInitialScrollOffset = null;
    _restoringTargetPage = null;
    _pageOffsets.clear();
    _continuousSavedOffset = null;
    _accumulatedScrollDelta = 0;
    storeState();
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    restoreState(PageStorage.of(context).readState(context));
    widget.refreshHandlerCallback?.call(refresh);
    _updateQuickNavRegistration();
  }

  void remove(Comic c) {
    if (_data[_page] == null || !_data[_page]!.remove(c)) {
      for (var page in _data.values) {
        if (page.remove(c)) {
          break;
        }
      }
    }
    setState(() {});
  }

  Widget _buildPageSelector() {
    return Row(
      children: [
        ListPageButton(
          onPressed: _page > 1 && !_isPageTurning
              ? () => _goToPageOptimistic(_page - 1, restoreOffset: true)
              : null,
          label: "Back".tl,
        ),
        Expanded(
          child: Center(
            child: Material(
              color: Theme.of(context).colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  String value = '';
                  showDialog(
                    context: App.rootContext,
                    builder: (context) {
                      return ContentDialog(
                        title: "Jump to page".tl,
                        content: TextField(
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(labelText: "Page".tl),
                          inputFormatters: <TextInputFormatter>[
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onChanged: (v) {
                            value = v;
                          },
                        ).paddingHorizontal(16),
                        actions: [
                          Button.filled(
                            onPressed: () {
                              Navigator.of(context).pop();
                              var page = int.tryParse(value);
                              if (page == null) {
                                context.showMessage(message: "Invalid page".tl);
                              } else {
                                if (page > 0 &&
                                    (_maxPage == null || page <= _maxPage!)) {
                                  _goToPageOptimistic(
                                    page,
                                    restoreOffset: true,
                                  );
                                } else {
                                  context.showMessage(
                                    message: "Invalid page".tl,
                                  );
                                }
                              }
                            },
                            child: Text("Jump".tl),
                          ),
                        ],
                      );
                    },
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Text("Page $_page / ${_maxPage ?? '?'}"),
                ),
              ),
            ),
          ),
        ),
        ListPageButton(
          onPressed: _page < (_maxPage ?? (_page + 1)) && !_isPageTurning
              ? () => _goToPageOptimistic(_page + 1, restoreOffset: true)
              : null,
          label: "Next".tl,
        ),
      ],
    ).paddingVertical(8).paddingHorizontal(16);
  }

  Widget _buildSliverPageSelector() {
    return SliverToBoxAdapter(child: _buildPageSelector());
  }

  Future<void> _loadPage(int page, {bool silent = false}) async {
    final currentGen = _generation;
    if (widget.loadPage == null && widget.loadNext == null) {
      if (!silent) {
        _error = "loadPage and loadNext can't be null at the same time";
        Future.microtask(() {
          if (mounted && currentGen == _generation) setState(() {});
        });
      }
      return;
    }
    if (_data[page] != null) {
      return;
    }
    if (_inFlightLoadFutures.containsKey(page)) {
      if (!silent) {
        _silentLoadingPages.remove(page);
        QuickNavController.instance.notifyListenersPostFrame();
      }
      await _inFlightLoadFutures[page];
      return;
    }

    final completer = Completer<void>();
    _inFlightLoadFutures[page] = completer.future;
    _loading[page] = true;
    final requestStartTime = DateTime.now().millisecondsSinceEpoch;
    if (kDebugMode) {
      print(
        '[QuickNav] Request sent: page $page, time=${requestStartTime}ms, silent=$silent, mode=${isPagingMode ? "paging" : "continuous"}',
      );
    }
    if (silent) {
      _silentLoadingPages.add(page);
    } else {
      QuickNavController.instance.notifyListenersPostFrame();
    }

    int? rawCount;
    int? filteredCount;
    final isLoadNext = widget.loadPage == null;

    try {
      if (widget.loadPage != null) {
        var res = await widget.loadPage!(page);
        if (!mounted || currentGen != _generation) return;
        if (res.success) {
          final reportedMax = res.subData is int ? res.subData as int : null;
          final isRestoringThisPage =
              _restoringTargetPage != null && page == _restoringTargetPage;
          if (isRestoringThisPage &&
              page > 1 &&
              (res.data.isEmpty ||
                  (reportedMax != null &&
                      reportedMax >= 1 &&
                      page > reportedMax))) {
            _pendingInitialScrollOffset = null;
            int fallbackPage = 1;
            if (reportedMax != null && reportedMax >= 1 && reportedMax < page) {
              _maxPage = reportedMax;
              fallbackPage = reportedMax;
            } else if (reportedMax != null && reportedMax >= 1) {
              _maxPage = reportedMax;
            }
            _restoringTargetPage = fallbackPage > 1 ? fallbackPage : null;
            if (!silent) {
              setState(() {
                _page = fallbackPage;
              });
            } else {
              _page = fallbackPage;
            }
            return;
          }
          if (isRestoringThisPage) {
            _restoringTargetPage = null;
          }
          rawCount = res.data.length;
          filteredCount = res.data
              .where(
                (c) => !ComicFilter.instance.shouldHide(
                  c,
                  scope: widget.filterScope,
                  context: widget.filterContext,
                ),
              )
              .length;
          if (silent) {
            if (kDebugMode) {
              print(
                '[QuickNav] Prefetch completed: page $page (${isPagingMode ? "paging" : "continuous"})',
              );
            }
            if (res.data.isEmpty) {
              _data[page] = const [];
              _maxPage ??= page;
            } else {
              _data[page] = res.data;
              if (res.subData != null && res.subData is int) {
                _maxPage = res.subData;
              }
              _observePageTags(res.data);
              try {
                ComicMetaCache().observeComics(res.data);
              } catch (_) {}
            }
          } else {
            if (res.data.isEmpty) {
              setState(() {
                _data[page] = const [];
                _maxPage ??= page;
              });
            } else {
              setState(() {
                _data[page] = res.data;
                if (res.subData != null && res.subData is int) {
                  _maxPage = res.subData;
                }
              });
              _observePageTags(res.data);
              try {
                ComicMetaCache().observeComics(res.data);
              } catch (_) {}
            }
          }
          widget.onDataUpdated?.call(
            Map<int, List<Comic>>.from(_data),
            _maxPage,
          );
        } else {
          if (silent) {
            _prefetchFailedPages.add(page);
            if (kDebugMode) {
              print(
                '[QuickNav] Prefetch failed: page $page (${isPagingMode ? "paging" : "continuous"})',
              );
            }
          } else {
            setState(() {
              _error = res.errorMessage ?? "Unknown error".tl;
            });
          }
        }
      } else {
        try {
          if (_maxPage != null && page > _maxPage!) {
            if (_restoringTargetPage == page && page > 1) {
              _restoringTargetPage = null;
              _pendingInitialScrollOffset = null;
              final fallbackPage = _resolveFallbackPage();
              if (!silent && mounted) {
                setState(() {
                  _page = fallbackPage;
                });
              } else {
                _page = fallbackPage;
              }
            }
            return;
          }
          while (_data[page] == null) {
            if (_maxPage != null && _data.length >= _maxPage!) {
              break;
            }
            await _fetchNext();
            if (!mounted || currentGen != _generation) return;
          }
          if (_data[page] == null) {
            if ((_restoringTargetPage == page || _maxPage != null) &&
                page > 1) {
              _restoringTargetPage = null;
              _pendingInitialScrollOffset = null;
              final fallbackPage = _resolveFallbackPage();
              if (!silent && mounted) {
                setState(() {
                  _page = fallbackPage;
                });
              } else {
                _page = fallbackPage;
              }
            }
            return;
          }
          if (_restoringTargetPage == page) {
            _restoringTargetPage = null;
          }
          final pageData = _data[page] ?? const [];
          rawCount = pageData.length;
          filteredCount = pageData
              .where(
                (c) => !ComicFilter.instance.shouldHide(
                  c,
                  scope: widget.filterScope,
                  context: widget.filterContext,
                ),
              )
              .length;
          widget.onDataUpdated?.call(
            Map<int, List<Comic>>.from(_data),
            _maxPage,
          );
          final hasMore = _nextUrl != null && _maxPage == null;
          widget.onCursorDataUpdated?.call(
            Map<int, List<Comic>>.from(_data),
            _nextUrl,
            hasMore,
          );
          if (silent) {
            if (kDebugMode) {
              print(
                '[QuickNav] Prefetch completed: page $page (${isPagingMode ? "paging" : "continuous"})',
              );
            }
          } else if (mounted) {
            setState(() {});
          }
        } catch (e) {
          // A cursor load that fails after refresh must not stamp its
          // error onto the refreshed list.
          if (currentGen != _generation) return;
          if (silent) {
            _prefetchFailedPages.add(page);
            if (kDebugMode) {
              print(
                '[QuickNav] Prefetch failed: page $page (${isPagingMode ? "paging" : "continuous"})',
              );
            }
          } else if (mounted) {
            setState(() {
              _error = e.toString();
            });
          }
        }
      }
    } finally {
      if (currentGen == _generation) {
        if (kDebugMode && rawCount != null) {
          final totalDataComics = _data.values.fold<int>(
            0,
            (prev, list) => prev + list.length,
          );
          print(
            '[QuickNav] LoadPage completed: page $page, mode=${isPagingMode ? "paging" : "continuous"}, silent=$silent, rawCount=$rawCount, filteredCount=$filteredCount, totalDataComics=$totalDataComics, isLoadNext=$isLoadNext, duration=${DateTime.now().millisecondsSinceEpoch - requestStartTime}ms',
          );
        }
        _lastLoadCompletedTime = DateTime.now().millisecondsSinceEpoch;
        _loading[page] = false;
        _silentLoadingPages.remove(page);
        _inFlightLoadFutures.remove(page);
        if (!completer.isCompleted) {
          completer.complete();
        }
        storeState();
        if (mounted) {
          if (!silent) {
            _checkAutoLoadNext();
            if (isPagingMode) {
              _checkPagingPrefetch();
            } else if (_error == null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _error == null) {
                  _checkContinuousPrefetch();
                }
              });
            }
            QuickNavController.instance.notifyListenersPostFrame();
          }
        }
      } else {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }
    }
  }

  Future<void> _fetchNext() async {
    final gen = _generation;
    var res = await widget.loadNext!(_nextUrl);
    // Refresh cleared _data/_nextUrl while this was in flight: the
    // stale cursor page must not be written into the refreshed list.
    if (!mounted || gen != _generation) return;
    try {
      ComicMetaCache().observeComics(res.data);
    } catch (_) {}
    _data[_data.length + 1] = res.data;
    if (res.data.isEmpty || res.subData == null) {
      _maxPage = _data.length;
      _nextUrl = null;
    } else {
      _nextUrl = res.subData?.toString();
    }
  }

  void _observePageTags(List<Comic> pageComics) {
    if (widget.filterContext == null || pageComics.isEmpty) return;
    final Map<String, List<Comic>> sourceGroups = {};
    for (final comic in pageComics) {
      if (comic.sourceKey.isNotEmpty) {
        sourceGroups.putIfAbsent(comic.sourceKey, () => []).add(comic);
      }
    }
    sourceGroups.forEach((sKey, comics) {
      final obs = evaluatePageTagObservation(comics);
      if (obs != null) {
        ComicFilter.instance.updateTagObservation(
          sKey,
          widget.filterContext!,
          obs,
        );
      }
    });
  }

  Widget? _buildTopBanner(int hiddenTotalCount) {
    if (widget.disableHiddenIndicator || widget.filterContext == null) {
      return null;
    }

    final String? nativeExclusionText = widget.nativeExclusionCount > 0
        ? 'Excluded @a tag rules via site syntax'.tlParams({
            'a': widget.nativeExclusionCount,
          })
        : null;

    final allRawComics = _data.values.expand((e) => e).toList();
    if (allRawComics.isEmpty && nativeExclusionText == null) return null;

    final sourcesInList = allRawComics
        .map((c) => c.sourceKey)
        .where((s) => s.isNotEmpty)
        .toSet();

    bool isObservedTagless = false;
    String? taglessSourceKey;
    if (sourcesInList.isNotEmpty) {
      for (final sKey in sourcesInList) {
        if (ComicFilter.instance.getTagObservation(
              sKey,
              widget.filterContext!,
            ) ==
            false) {
          isObservedTagless = true;
          taglessSourceKey = sKey;
          break;
        }
      }
    }

    final rulesRaw = appdata.settings['comicFilterRules'];
    final rules = <ComicFilterRule>[];
    if (rulesRaw is List) {
      for (final e in rulesRaw) {
        try {
          if (e is Map<String, dynamic>) {
            rules.add(ComicFilterRule.fromJson(e));
          } else if (e is Map) {
            rules.add(ComicFilterRule.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {}
      }
    }

    final strictInclude =
        appdata.settings['comicFilterStrictInclude'] as bool? ?? false;
    final int applicableTagRuleCount = taglessSourceKey == null
        ? 0
        : countApplicableTagRules(
            rules,
            sourceKey: taglessSourceKey,
            context: widget.filterContext!,
          );
    final int applicableIncludeRuleCount = taglessSourceKey == null
        ? 0
        : countApplicableTagRules(
            rules,
            sourceKey: taglessSourceKey,
            context: widget.filterContext!,
            mode: FilterMode.include,
          );

    final bool isStrictIncludeTriggered =
        strictInclude && isObservedTagless && applicableIncludeRuleCount > 0;
    final bool isNormalTaglessTriggered =
        isObservedTagless &&
        applicableTagRuleCount > 0 &&
        !isStrictIncludeTriggered;

    if (!isStrictIncludeTriggered &&
        !isNormalTaglessTriggered &&
        hiddenTotalCount == 0 &&
        nativeExclusionText == null) {
      return null;
    }

    if (isStrictIncludeTriggered) {
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
        decoration: BoxDecoration(
          color: Theme.of(
            context,
          ).colorScheme.errorContainer.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              size: 16,
              color: Theme.of(context).colorScheme.onErrorContainer,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Strict Include Mode is enabled and this list contains no tags. Items will be completely hidden. You can disable Strict Include Mode in Content Filter.'
                    .tl,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () {
                openContentFilterPage(
                  context,
                  initialContext: widget.filterContext,
                );
              },
              child: Text('Open Content Filter'.tl),
            ),
          ],
        ),
      );
    }

    String bannerText = '';
    if (isNormalTaglessTriggered) {
      bannerText =
          'Comics in this list do not contain tags. @a tag rules are inactive · Keyword rules are still active'
              .tlParams({'a': applicableTagRuleCount});
    }

    if (hiddenTotalCount > 0) {
      final hiddenText = _tempShowFilter
          ? 'Temporarily showing @a items · Restore filter'.tlParams({
              'a': hiddenTotalCount,
            })
          : 'Hidden @a items · Show temporarily'.tlParams({
              'a': hiddenTotalCount,
            });
      if (bannerText.isNotEmpty) {
        bannerText = '$bannerText · $hiddenText';
      } else {
        bannerText = hiddenText;
      }
    }

    if (nativeExclusionText != null) {
      if (bannerText.isNotEmpty) {
        bannerText = '$nativeExclusionText · $bannerText';
      } else {
        bannerText = nativeExclusionText;
      }
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: hiddenTotalCount > 0
            ? () {
                setState(() {
                  _tempShowFilter = !_tempShowFilter;
                  _chainCount = 0;
                });
                _checkAutoLoadNext();
              }
            : null,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _tempShowFilter
                    ? Icons.filter_alt_off_outlined
                    : Icons.filter_alt_outlined,
                size: 16,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  bannerText,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              if (nativeExclusionText != null) ...[
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () {
                    showInfoDialog(
                      context: context,
                      title: 'Site Exclusion Info'.tl,
                      content:
                          'Content excluded via site syntax is not affected by Show Temporarily. To view it, please disable site exclusion in Content Filter.'
                              .tl,
                    );
                  },
                  child: Icon(
                    Icons.info_outline,
                    size: 16,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    var type = appdata.settings['comicListDisplayMode'];
    if (isHorizontalList) return buildHorizontalMode();
    if (_lastTopBlank != null) {
      _lastTopBlank = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.titleVisibility?.value = true;
      });
    }
    // Vertical list: unbound horizontal swipe toggles title overlay
    // (swipe right shows, left hides), vertical scroll also controls.
    return Listener(
      onPointerDown: (e) {
        final w = MediaQuery.sizeOf(context).width;
        // Edge starts are system back/drawer gestures in every mode
        // (incl. swipe-page): never double-trigger flip + pop.
        _swipeDown(
          e,
          fromEdge: e.localPosition.dx < 24 || e.localPosition.dx > w - 24,
        );
      },
      onPointerMove: (e) {
        if (!_swipeMoveGuard(e)) return;
        _swipeTotal += e.delta;
        if (_swipeTotal.dx.abs() < _swipeTotal.dy.abs() * 1.5) return;
        _crossDrag = _swipeTotal.dx;
        // Swipe-page mode: horizontal swipe (>=64, dominant) only
        // flips data page, everywhere incl. edges. No cross-axis
        // title gesture here: title shows on scroll down / hides
        // on scroll up (Appbar scroll notification), filter via
        // title tap.
        if (isVerticalSwipePage) {
          if (!_swipePageFired && _crossDrag.abs() >= 64) {
            _swipePageFired = true;
            _swipeFlipPage(_crossDrag > 0 ? 1 : -1);
            _crossDrag = 0;
          }
          return;
        }
        if (_crossDrag.abs() < 28) return;
        // Vertical list: swipe right shows title, again -> filter.
        _handleTitleCrossGesture(Offset(_crossDrag > 0 ? 1 : -1, 0));
        _crossDrag = 0;
      },
      onPointerUp: _swipeEnd,
      onPointerCancel: _swipeEnd,
      child: type == 'paging' ? buildPagingMode() : buildContinuousMode(),
    );
  }

  Widget buildHorizontalMode() {
    // Reuse vertical loading/error states. Title must stay reachable
    // there (no scroll/gesture to re-show a hidden title).
    if ((isPagingMode && (_error != null || _data[_page] == null)) ||
        (!isPagingMode &&
            ((_error != null && _data.isEmpty) || _data[1] == null))) {
      // The horizontal Listener is not in the tree in loading/error
      // states, so a pointer-up there would never unblock the guard.
      _resetHDragGuard();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.titleVisibility?.value = true;
      });
      return isPagingMode ? buildPagingMode() : buildContinuousMode();
    }
    final comics = <Comic>[];
    var hidden = 0;
    final pages = isPagingMode
        ? [_page]
        : [for (int p = 1; p <= _data.length; p++) p];
    for (final p in pages) {
      for (final c in _data[p] ?? const <Comic>[]) {
        final hide = ComicFilter.instance.shouldHide(
          c,
          scope: widget.filterScope,
          context: widget.filterContext,
        );
        if (hide) {
          hidden++;
          if (_tempShowFilter) comics.add(c);
        } else
          comics.add(c);
      }
    }
    return LayoutBuilder(
      builder: (context, cons) {
        // Self-heal a guard left blocked by a pointer whose up/cancel
        // was delivered while this Listener was out of the tree.
        if (_hDragBlocked && _activePointers.isEmpty && !_hPanZoomBlocked) {
          _hDragBlocked = false;
        }
        final brief = appdata.settings['comicDisplayMode'] == 'brief';
        final scale =
            (appdata.settings['comicTileScale'] as num?)?.toDouble() ?? 1.0;
        // Real measured header height (no fixed estimate). Until every
        // header part is measured, first viewport holds no cards so
        // nothing can be truncated; measurement triggers a rebuild.
        final banner = _buildTopBanner(hidden);
        final headerParts = <String>[
          if (widget.leadingSliver != null) 'leading',
          if (banner != null) 'banner',
        ];
        _hHeaderExtents.removeWhere((k, _) => !headerParts.contains(k));
        final headerMeasured = headerParts.every(_hHeaderExtents.containsKey);
        final headerHeight = headerParts.fold<double>(
          0,
          (a, k) => a + (_hHeaderExtents[k] ?? 0),
        );
        // No side buttons / lanes: full width for cards, navigation via
        // the existing gesture (quick-nav) buttons.
        // Bottom fixed paging bar (last/single viewport) reserves height
        // in geometry so it never covers the last row. The continuous
        // later-page error/retry bar reserves the same way.
        final showContinuousError =
            !isPagingMode && _error != null && _data.isNotEmpty;
        final bottomBar = (isPagingMode && _maxPage != 1) || showContinuousError
            ? 64.0
            : 0.0;
        final effHeight = (cons.maxHeight - bottomBar).clamp(
          1.0,
          cons.maxHeight,
        );
        final gFirst = horizontalViewportGeometry(
          width: cons.maxWidth,
          height: (effHeight - headerHeight).clamp(1, effHeight),
          brief: brief,
          scale: scale,
        );
        final g = horizontalViewportGeometry(
          width: cons.maxWidth,
          height: effHeight,
          brief: brief,
          scale: scale,
        );
        // Header leaves less than one row: header-only first viewport,
        // no cards lost below the fold.
        final headerOnlyFirst =
            headerMeasured &&
            headerHeight > 0 &&
            effHeight - headerHeight < g.itemHeight;
        // Page chunks: first viewport smaller (header), rest full capacity.
        final chunks = <List<Comic>>[];
        var i = 0;
        if (comics.isNotEmpty) {
          final n = !headerMeasured || headerOnlyFirst
              ? 0
              : gFirst.capacity.clamp(1, comics.length);
          chunks.add(comics.sublist(0, n));
          i = n;
          while (i < comics.length) {
            final end = (i + g.capacity).clamp(0, comics.length);
            chunks.add(comics.sublist(i, end));
            i = end;
          }
        } else {
          chunks.add(const []);
        }
        _hPageCount = chunks.length;
        // Blank-space use: single viewport with enough bottom blank ->
        // shift results down by the title height so the title overlay
        // auto-shows in the top blank without covering cards.
        // Bottom-aligned grid: blank collects at top for the title.
        // First-viewport geometry (header deducted) drives used height.
        final usedRows = comics.isEmpty
            ? 0
            : (chunks.first.length + gFirst.cols - 1) ~/ gFirst.cols;
        final usedHeight = headerHeight + usedRows * gFirst.itemHeight;
        const titleShift = 64.0;
        final topBlank =
            widget.titleVisibility != null &&
            chunks.length == 1 &&
            headerMeasured &&
            cons.maxHeight - bottomBar - usedHeight >= titleShift;
        if (_lastTopBlank != topBlank) {
          _lastTopBlank = topBlank;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.titleVisibility?.value = topBlank;
          });
        }
        double topPadFor(int idx) {
          final geo = idx == 0 ? gFirst : g;
          final rows = chunks[idx].isEmpty
              ? 0
              : (chunks[idx].length + geo.cols - 1) ~/ geo.cols;
          final used = (idx == 0 ? headerHeight : 0) + rows * geo.itemHeight;
          return (effHeight - used).clamp(0.0, effHeight);
        }

        if (_hPendingLast && headerMeasured) {
          _hPendingLast = false;
          _hIndex = _hPageCount - 1;
          final target = _hIndex;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _hPageController.hasClients) {
              _hPageController.jumpToPage(target);
            }
          });
        }
        if (_hIndex >= _hPageCount) _hIndex = _hPageCount - 1;
        // Size/card-type change: restore viewport containing anchor comic.
        final sig =
            '${cons.maxWidth}x${cons.maxHeight}|$brief|$scale|'
            '${gFirst.capacity}|${g.capacity}|${comics.length}';
        if (_hLayoutSig != null && _hLayoutSig != sig && headerMeasured) {
          final target = horizontalAnchorChunk(
            [
              for (final c in chunks)
                [for (final x in c) '${x.sourceKey}@${x.id}'],
            ],
            _hAnchorKey,
            _hAnchorIndex,
          );
          if (target != _hIndex) {
            _hIndex = target;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _hPageController.hasClients) {
                _hPageController.jumpToPage(target);
              }
            });
          }
        }
        if (headerMeasured) _hLayoutSig = sig;
        // Track anchor = first comic of current viewport.
        var start = 0;
        for (var k = 0; k < _hIndex && k < chunks.length; k++) {
          start += chunks[k].length;
        }
        if (_hIndex < chunks.length && chunks[_hIndex].isNotEmpty) {
          final a = chunks[_hIndex].first;
          _hAnchorKey = '${a.sourceKey}@${a.id}';
          _hAnchorIndex = start;
        }
        // Continuous: near end viewport triggers next data load.
        if (!isPagingMode &&
            _hIndex >= _hPageCount - 2 &&
            hasMorePages &&
            !isCurrentlyLoading &&
            _error == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _checkAndLoadNextPage();
          });
        }
        Widget page(int idx) {
          final items = chunks[idx];
          return Padding(
            padding: EdgeInsets.only(top: topPadFor(idx)),
            child: CustomScrollView(
              physics: cons.maxHeight < g.itemHeight
                  ? const AlwaysScrollableScrollPhysics()
                  : const NeverScrollableScrollPhysics(),
              slivers: [
                if (idx == 0 && widget.leadingSliver != null)
                  _MeasuredSliver(
                    onExtent: (e) => _hMeasureHeader('leading', e),
                    child: widget.leadingSliver!,
                  ),
                if (idx == 0 && banner != null)
                  _MeasuredSliver(
                    onExtent: (e) => _hMeasureHeader('banner', e),
                    child: SliverToBoxAdapter(child: banner),
                  ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(
                    horizontal: math.max(
                      0,
                      (cons.maxWidth -
                              (idx == 0 ? gFirst : g).cols *
                                  (idx == 0 ? gFirst : g).itemWidth) /
                          2,
                    ),
                  ),
                  sliver: SliverGridComics(
                    comics: items,
                    filterScope: widget.filterScope,
                    filterContext: widget.filterContext,
                    disableFilter: true,
                    menuBuilder: widget.menuBuilder,
                    titleCleanSurface: widget.effectiveTitleCleanSurface,
                    fittedCols: (idx == 0 ? gFirst : g).cols,
                    fittedItemWidth: (idx == 0 ? gFirst : g).itemWidth,
                    fittedItemHeight: (idx == 0 ? gFirst : g).itemHeight,
                  ),
                ),
                if (idx == chunks.length - 1 && widget.trailingSliver != null)
                  widget.trailingSliver!,
              ],
            ),
          );
        }

        // No side buttons: existing gesture buttons drive _hGo via
        // QuickNav. Vertical drag toggles the top title bar (horizontal
        // paging must not); dispatch a vertical scroll notification the
        // Appbar observer understands.
        return Listener(
          onPointerDown: (e) {
            final size = MediaQuery.sizeOf(context);
            if (_activePointers.isEmpty) _hIndexAtPointerDown = _hIndex;
            // All four edges are system-gesture zones: a horizontal
            // edge drag is system back/forward and must not also flip
            // the viewport; top/bottom edges likewise for the title
            // gesture. Editable starts (search field) are invalid too
            // via _swipeDown, as are secondary-button drags.
            _swipeDown(
              e,
              fromEdge:
                  e.localPosition.dx < 24 ||
                  e.localPosition.dx > size.width - 24 ||
                  e.localPosition.dy < 24 ||
                  e.localPosition.dy > size.height - 24,
            );
            if (_activePointers.length > 1) {
              // Multi-touch: cancel any in-progress viewport drag and
              // snap back to the viewport where the gesture started.
              _hLongPressGuardTimer?.cancel();
              _setHDragBlocked(true, snapBack: true);
            } else if (_swipeInvalid) {
              _setHDragBlocked(true);
            } else {
              // Long-press-then-drag: block at the long-press timeout
              // itself (when the tile menu appears), before any move
              // event can start a viewport drag. A drag that already
              // moved early is a real swipe and stays unblocked.
              _hLongPressGuardTimer?.cancel();
              final pointer = e.pointer;
              _hLongPressGuardTimer = Timer(kLongPressTimeout, () {
                if (!mounted ||
                    _swipePointer != pointer ||
                    _activePointers.length != 1) {
                  return;
                }
                if (_swipeMovedEarly || _swipeTotal.distance > 12) return;
                _swipeInvalid = true;
                _setHDragBlocked(true, snapBack: true);
              });
            }
          },
          onPointerMove: (e) {
            if (!_swipeMoveGuard(e)) return;
            _swipeTotal += e.delta;
            if (_swipeTotal.dy.abs() < _swipeTotal.dx.abs() * 1.5) return;
            _hVerticalDrag = _swipeTotal.dy;
            if (_hVerticalDrag.abs() < 28) return;
            // Horizontal list: swipe down shows title, again -> filter.
            _handleTitleCrossGesture(Offset(0, _hVerticalDrag > 0 ? 1 : -1));
            _hVerticalDrag = 0;
          },
          onPointerUp: (e) {
            _swipeEnd(e);
            if (_activePointers.isEmpty) {
              _hLongPressGuardTimer?.cancel();
              _setHDragBlocked(false);
            }
          },
          onPointerCancel: (e) {
            _swipeEnd(e);
            if (_activePointers.isEmpty) {
              _hLongPressGuardTimer?.cancel();
              _setHDragBlocked(false);
            }
          },
          onPointerPanZoomStart: (e) {
            // Trackpad pan starting on an edge / in the search field
            // must not flip the viewport either.
            final size = MediaQuery.sizeOf(context);
            if (e.localPosition.dx < 24 ||
                e.localPosition.dx > size.width - 24 ||
                _startsInEditable(e)) {
              _hIndexAtPointerDown = _hIndex;
              _hPanZoomBlocked = true;
              _setHDragBlocked(true);
            }
          },
          onPointerPanZoomEnd: (_) {
            _hPanZoomBlocked = false;
            if (_activePointers.isEmpty) _setHDragBlocked(false);
          },
          child: Stack(
            children: [
              PageView.builder(
                key: const ValueKey('horizontal-comic-list'),
                controller: _hPageController,
                physics: _GuardedPageScrollPhysics(
                  isBlocked: () => _hDragBlocked,
                ),
                itemCount: chunks.length,
                onPageChanged: (v) => setState(() => _hIndex = v),
                itemBuilder: (_, idx) => page(idx),
              ),
              // Bottom fixed paging controls at last (incl. single)
              // viewport, like vertical Back/Page/Next; no side buttons.
              if (isPagingMode && _maxPage != 1 && _hIndex >= chunks.length - 1)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 8,
                  child: Material(
                    key: const ValueKey('h-bottom-paging'),
                    color: Theme.of(
                      context,
                    ).colorScheme.surface.withOpacity(0.92),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: _buildPageSelector(),
                    ),
                  ),
                ),
              // Continuous mode, later page failed: loaded viewports stay
              // usable and the failed page gets an explicit retry entry
              // instead of _error silently blocking all further loading.
              if (showContinuousError)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 8,
                  child: Material(
                    key: const ValueKey('h-continuous-error'),
                    color: Theme.of(
                      context,
                    ).colorScheme.errorContainer.withValues(alpha: 0.95),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 18,
                            color: Theme.of(
                              context,
                            ).colorScheme.onErrorContainer,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _error!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton(
                            key: const ValueKey('h-continuous-retry'),
                            onPressed: _retryContinuousLoad,
                            child: Text("Retry".tl),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget buildPagingMode() {
    if (_error != null || _data[_page] == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.titleVisibility?.value = true;
      });
    }
    if (_error != null) {
      return Column(
        children: [
          if (widget.errorLeading != null) widget.errorLeading!,
          _buildPageSelector(),
          Expanded(
            child: NetworkError(
              withAppbar: false,
              message: _error!,
              retry: () {
                // Failed optimistic turn retries its target; any other
                // error (e.g. refreshed first page) retries the
                // current page. refresh() clears _failedPageTarget,
                // so this can never jump to a pre-refresh page.
                _goToPageOptimistic(_failedPageTarget ?? _page);
              },
            ),
          ),
        ],
      );
    }
    if (_data[_page] == null) {
      _loadPage(_page);
      return Column(
        children: [
          if (widget.errorLeading != null) widget.errorLeading!,
          _buildPageSelector(),
          const Expanded(
            child: Center(
              child: CircularProgressIndicator(
                key: ValueKey('comic-list-page-loading'),
              ),
            ),
          ),
        ],
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkPagingPrefetch();
    });
    _applyPendingInitialScrollOffsetIfNeeded();

    final currentPageRaw = _data[_page] ?? const [];
    final hiddenInPage = currentPageRaw
        .where(
          (c) => ComicFilter.instance.shouldHide(
            c,
            scope: widget.filterScope,
            context: widget.filterContext,
          ),
        )
        .length;

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollEndNotification && notification.depth == 0) {
          QuickNavController.instance.notifyListenersPostFrame();
        }
        return false;
      },
      child: wrapWithPreloadLayout(
        context: context,
        builder: (context, cacheExtent) {
          if (kDebugMode) {
            final preload = appdata.settings['quickNavPreloadScreens'] ?? 0;
            final allRawComics = _data.values.expand((e) => e).toList();
            print(
              '[QuickNav] ComicList build: preloadScreens=$preload, cacheExtent=$cacheExtent, mode=paging, rawCount=${currentPageRaw.length}, filteredCount=${currentPageRaw.length - hiddenInPage}, hiddenCount=$hiddenInPage, displayComics=${currentPageRaw.length}, allRawComics=${allRawComics.length}',
            );
          }
          return SmoothCustomScrollView(
            key: _scrollStorageKey,
            providerKey: _smoothScrollKey,
            controller: widget.controller,
            cacheExtent: cacheExtent,
            slivers: [
              if (widget.leadingSliver != null) widget.leadingSliver!,
              if (_maxPage != 1) _buildSliverPageSelector(),
              if (_buildTopBanner(hiddenInPage) != null)
                SliverToBoxAdapter(child: _buildTopBanner(hiddenInPage)!),
              SliverGridComics(
                comics: currentPageRaw,
                filterScope: widget.filterScope,
                filterContext: widget.filterContext,
                disableFilter: true,
                menuBuilder: widget.menuBuilder,
                titleCleanSurface: widget.effectiveTitleCleanSurface,
              ),
              if (currentPageRaw.length > 6 && _maxPage != 1)
                _buildSliverPageSelector(),
              if (widget.trailingSliver != null) widget.trailingSliver!,
            ],
          );
        },
      ),
    );
  }

  Widget buildContinuousMode() {
    if ((_error != null && _data.isEmpty) || _data[1] == null) {
      // No scrollable in loading/error: title (back/filter) must
      // stay reachable in continuous mode too.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.titleVisibility?.value = true;
      });
    }
    if (_error != null && _data.isEmpty) {
      return Column(
        children: [
          if (widget.errorLeading != null) widget.errorLeading!,
          _buildPageSelector(),
          Expanded(
            child: NetworkError(
              withAppbar: false,
              message: _error!,
              retry: _retryContinuousLoad,
            ),
          ),
        ],
      );
    }
    if (_data[1] == null) {
      _loadPage(1);
      return Column(
        children: [
          if (widget.errorLeading != null) widget.errorLeading!,
          const Expanded(child: Center(child: CircularProgressIndicator())),
        ],
      );
    }

    _applyPendingInitialScrollOffsetIfNeeded();

    final currentPrefetchN = prefetchPages;
    if (_lastPrefetchPages == 0 && currentPrefetchN > 0) {
      _lastPrefetchPages = currentPrefetchN;
      _continuousPrefetchChainCount = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkContinuousPrefetch();
      });
    } else {
      _lastPrefetchPages = currentPrefetchN;
    }

    final currentSize = MediaQuery.sizeOf(context);
    if (_lastWindowSize != null && _lastWindowSize != currentSize) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkContinuousPrefetch();
      });
    }
    _lastWindowSize = currentSize;

    if (_data.isNotEmpty &&
        _viewedPage == 1 &&
        _continuousPrefetchChainCount == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkContinuousPrefetch();
      });
    }

    final displayComics = <Comic>[];
    final filteredCounts = <int>[];
    int hiddenTotalCount = 0;

    for (int p = 1; p <= _data.length; p++) {
      final pageComics = _data[p];
      if (pageComics == null) continue;
      int pageVisibleCount = 0;
      for (final comic in pageComics) {
        final hide = ComicFilter.instance.shouldHide(
          comic,
          scope: widget.filterScope,
          context: widget.filterContext,
        );
        if (hide) {
          hiddenTotalCount++;
          if (_tempShowFilter) {
            displayComics.add(comic);
            pageVisibleCount++;
          }
        } else {
          displayComics.add(comic);
          pageVisibleCount++;
        }
      }
      filteredCounts.add(pageVisibleCount);
    }
    _filteredCounts = filteredCounts;

    return NotificationListener<Notification>(
      onNotification: (notification) {
        if (notification is ScrollMetricsNotification) {
          if (notification.depth == 0 &&
              notification.metrics.axis == Axis.vertical) {
            _checkContinuousPrefetch();
          }
        } else if (notification is ScrollNotification) {
          if (notification.depth == 0 &&
              notification.metrics.axis == Axis.vertical) {
            if (notification is ScrollUpdateNotification) {
              final delta = notification.scrollDelta ?? 0.0;
              _accumulatedScrollDelta += delta.abs();
              if (_accumulatedScrollDelta >= 20.0) {
                _accumulatedScrollDelta = 0.0;
                _continuousPrefetchChainCount = 0;
                _checkContinuousPrefetch();
                final m = notification.metrics;
                if (shouldTriggerBottomPagination(
                  extentAfter: m.extentAfter,
                  viewportDimension: m.viewportDimension,
                  isLoading: isCurrentlyLoading,
                  hasError: _error != null,
                  hasMore: hasMorePages,
                )) {
                  _checkAndLoadNextPage();
                }
              }
            } else if (notification is ScrollEndNotification) {
              _accumulatedScrollDelta = 0.0;
              _continuousPrefetchChainCount = 0;
              QuickNavController.instance.notifyListenersPostFrame();
              _checkContinuousPrefetch();
              final m = notification.metrics;
              if (shouldTriggerBottomPagination(
                extentAfter: m.extentAfter,
                viewportDimension: m.viewportDimension,
                isLoading: isCurrentlyLoading,
                hasError: _error != null,
                hasMore: hasMorePages,
              )) {
                _checkAndLoadNextPage();
              }
            }
          }
        }
        return false;
      },
      child: wrapWithPreloadLayout(
        context: context,
        builder: (context, cacheExtent) {
          if (_lastCacheExtent != null && _lastCacheExtent != cacheExtent) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _checkContinuousPrefetch();
            });
          }
          _lastCacheExtent = cacheExtent;

          if (kDebugMode) {
            final preload = appdata.settings['quickNavPreloadScreens'] ?? 0;
            final allRawComics = _data.values
                .expand((element) => element)
                .toList();
            print(
              '[QuickNav] ComicList build: preloadScreens=$preload, cacheExtent=$cacheExtent, mode=continuous, displayComics=${displayComics.length}, allRawComics=${allRawComics.length}',
            );
          }
          return SmoothCustomScrollView(
            key: _scrollStorageKey,
            providerKey: _smoothScrollKey,
            controller: widget.controller,
            cacheExtent: cacheExtent,
            slivers: [
              if (widget.leadingSliver != null) widget.leadingSliver!,
              if (_buildTopBanner(hiddenTotalCount) != null)
                SliverToBoxAdapter(child: _buildTopBanner(hiddenTotalCount)!),
              SliverGridComics(
                comics: displayComics,
                filterScope: widget.filterScope,
                filterContext: widget.filterContext,
                disableFilter: true,
                menuBuilder: widget.menuBuilder,
                titleCleanSurface: widget.effectiveTitleCleanSurface,
                onItemBuild: _onItemBuild,
                onLastItemBuild: _checkAndLoadNextPage,
              ),
              if (_error != null)
                SliverToBoxAdapter(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.error_outline),
                          const SizedBox(width: 8),
                          Expanded(child: Text(_error!, maxLines: 3)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Center(
                        child: OutlinedButton(
                          onPressed: _retryContinuousLoad,
                          child: Text("Retry".tl),
                        ),
                      ),
                    ],
                  ).paddingHorizontal(16).paddingVertical(8),
                )
              else if (_maxPage == null || _data.length < _maxPage!)
                const SliverListLoadingIndicator(),
              if (widget.trailingSliver != null) widget.trailingSliver!,
            ],
          );
        },
      ),
    );
  }
}

class StarRating extends StatelessWidget {
  const StarRating({
    super.key,
    required this.value,
    this.onTap,
    this.size = 20,
  });

  final double value; // 0-5

  final VoidCallback? onTap;

  final double size;

  @override
  Widget build(BuildContext context) {
    var interval = size * 0.1;
    var value = this.value;
    if (value.isNaN) {
      value = 0;
    }
    var child = SizedBox(
      height: size,
      width: size * 5 + interval * 4,
      child: Row(
        children: [
          for (var i = 0; i < 5; i++)
            _Star(
              value: (value - i).clamp(0.0, 1.0),
              size: size,
            ).paddingRight(i == 4 ? 0 : interval),
        ],
      ),
    );
    return onTap == null ? child : GestureDetector(onTap: onTap, child: child);
  }
}

class _Star extends StatelessWidget {
  const _Star({required this.value, required this.size});

  final double value; // 0-1

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Icon(
            Icons.star_outline,
            size: size,
            color: context.colorScheme.secondary,
          ),
          ClipRect(
            clipper: _StarClipper(value),
            child: Icon(
              Icons.star,
              size: size,
              color: context.colorScheme.secondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _StarClipper extends CustomClipper<Rect> {
  final double value;

  _StarClipper(this.value);

  @override
  Rect getClip(Size size) {
    return Rect.fromLTWH(0, 0, size.width * value, size.height);
  }

  @override
  bool shouldReclip(covariant CustomClipper<Rect> oldClipper) {
    return oldClipper is! _StarClipper || oldClipper.value != value;
  }
}

class RatingWidget extends StatefulWidget {
  /// star number
  final int count;

  /// Max score
  final double maxRating;

  /// Current score value
  final double value;

  /// Star size
  final double size;

  /// Space between the stars
  final double padding;

  /// Whether the score can be modified by sliding
  final bool selectable;

  /// Callbacks when ratings change
  final ValueChanged<double> onRatingUpdate;

  const RatingWidget({
    super.key,
    this.maxRating = 10.0,
    this.count = 5,
    this.value = 10.0,
    this.size = 20,
    required this.padding,
    this.selectable = false,
    required this.onRatingUpdate,
  });

  @override
  State<RatingWidget> createState() => _RatingWidgetState();
}

class _RatingWidgetState extends State<RatingWidget> {
  double value = 10;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (PointerDownEvent event) {
        double x = event.localPosition.dx;
        if (x < 0) x = 0;
        pointValue(x);
      },
      onPointerMove: (PointerMoveEvent event) {
        double x = event.localPosition.dx;
        if (x < 0) x = 0;
        pointValue(x);
      },
      onPointerUp: (_) {},
      behavior: HitTestBehavior.deferToChild,
      child: buildRowRating(),
    );
  }

  pointValue(double dx) {
    if (!widget.selectable) {
      return;
    }
    if (dx >=
        widget.size * widget.count + widget.padding * (widget.count - 1)) {
      value = widget.maxRating;
    } else {
      for (double i = 1; i < widget.count + 1; i++) {
        if (dx > widget.size * i + widget.padding * (i - 1) &&
            dx < widget.size * i + widget.padding * i) {
          value = i * (widget.maxRating / widget.count);
          break;
        } else if (dx > widget.size * (i - 1) + widget.padding * (i - 1) &&
            dx < widget.size * i + widget.padding * i) {
          value =
              (dx - widget.padding * (i - 1)) /
              (widget.size * widget.count) *
              widget.maxRating;
          break;
        }
      }
    }
    if (value % 1 >= 0.5) {
      value = value ~/ 1 + 1;
    } else {
      value = (value ~/ 1).toDouble();
    }
    if (value < 0) {
      value = 0;
    } else if (value > 10) {
      value = 10;
    }
    setState(() {
      widget.onRatingUpdate(value);
    });
  }

  int fullStars() {
    return (value / (widget.maxRating / widget.count)).floor();
  }

  double star() {
    if (widget.count / fullStars() == widget.maxRating / value) {
      return 0;
    }
    return (value % (widget.maxRating / widget.count)) /
        (widget.maxRating / widget.count);
  }

  List<Widget> buildRow() {
    int full = fullStars();
    List<Widget> children = [];
    for (int i = 0; i < full; i++) {
      children.add(
        Icon(
          Icons.star,
          size: widget.size,
          color: context.colorScheme.secondary,
        ),
      );
      if (i < widget.count - 1) {
        children.add(SizedBox(width: widget.padding));
      }
    }
    if (full < widget.count) {
      children.add(
        ClipRect(
          clipper: _SMClipper(rating: star() * widget.size),
          child: Icon(
            Icons.star,
            size: widget.size,
            color: context.colorScheme.secondary,
          ),
        ),
      );
    }

    return children;
  }

  List<Widget> buildNormalRow() {
    List<Widget> children = [];
    for (int i = 0; i < widget.count; i++) {
      children.add(
        Icon(
          Icons.star_border,
          size: widget.size,
          color: context.colorScheme.secondary,
        ),
      );
      if (i < widget.count - 1) {
        children.add(SizedBox(width: widget.padding));
      }
    }
    return children;
  }

  Widget buildRowRating() {
    return Stack(
      children: <Widget>[
        Row(children: buildNormalRow()),
        Row(children: buildRow()),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    value = widget.value;
  }
}

class _SMClipper extends CustomClipper<Rect> {
  final double rating;

  _SMClipper({required this.rating});

  @override
  Rect getClip(Size size) {
    return Rect.fromLTWH(0.0, 0.0, rating, size.height);
  }

  @override
  bool shouldReclip(_SMClipper oldClipper) {
    return rating != oldClipper.rating;
  }
}

class SimpleComicTile extends StatelessWidget {
  const SimpleComicTile({
    super.key,
    required this.comic,
    this.onTap,
    this.withTitle = false,
    this.heroID,
    this.titleCleanSurface = TitleCleanSurface.globalOther,
  });

  final Comic comic;
  final TitleCleanSurface titleCleanSurface;

  final void Function()? onTap;

  final bool withTitle;

  final int? heroID;

  @override
  Widget build(BuildContext context) {
    var image = _findImageProvider(comic);

    Widget child = image == null
        ? const SizedBox()
        : AnimatedImage(
            image: image,
            width: double.infinity,
            height: double.infinity,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          );

    child = Container(
      width: 98,
      height: 136,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: Theme.of(context).colorScheme.secondaryContainer,
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );

    if (heroID != null || comic.id.isNotEmpty) {
      child = Hero(
        tag: comicCoverHeroTag(comic.sourceKey, comic.id, heroID),
        child: child,
      );
    }

    final tappableChild = AnimatedTapRegion(
      borderRadius: 8,
      onTap:
          onTap ??
          () {
            TabRouter.openComic(
              id: comic.id,
              sourceKey: comic.sourceKey,
              cover: comic.cover,
              title: comic.title,
              heroID: heroID,
            );
          },
      child: child,
    );

    if (TabletDualPaneController.enabled) {
      child = LongPressDraggable<Comic>(
        data: comic,
        delay: const Duration(milliseconds: 120),
        feedback: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(12),
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.menu_book,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Text(
                  comic.title,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.52, child: tappableChild),
        child: tappableChild,
      );
    } else {
      child = tappableChild;
    }

    if (withTitle) {
      child = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          child,
          const SizedBox(height: 4),
          SizedBox(
            width: 92,
            child: Center(
              child: ValueListenableBuilder<TitleCleanConfig>(
                valueListenable: TopicRepository.titleCleanListenable,
                builder: (context, cfg, _) => Text(
                  _cleanedComicTitle(comic, cfg, titleCleanSurface),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ],
      );
    }

    return child;
  }
}
