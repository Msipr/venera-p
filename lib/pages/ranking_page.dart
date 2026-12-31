import "package:flutter/material.dart";
import "package:venera/components/components.dart";
import "package:venera/foundation/app.dart";
import "package:venera/foundation/comic_source/comic_source.dart";
import "package:venera/utils/translations.dart";

class RankingPage extends StatefulWidget {
  const RankingPage({required this.categoryKey, super.key});

  final String categoryKey;

  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> {
  late final CategoryComicsData data;
  late final Map<String, String> options;
  late String optionValue;
  final _titleVisibility = TitleBarVisibility();

  void findData() {
    for (final source in ComicSource.all()) {
      if (source.categoryData?.key == widget.categoryKey) {
        data = source.categoryComicsData!;
        options = data.rankingData!.options;
        optionValue = options.keys.first;
        return;
      }
    }
    throw "${widget.categoryKey} Not found";
  }

  @override
  void initState() {
    findData();
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    var topPadding = context.padding.top + 56;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: Appbar(titleVisibility: _titleVisibility,
        title: Text("Ranking".tl),
        filterChips: optionValue == options.keys.first
            ? const []
            : [(options[optionValue] ?? optionValue).tl],
        onTitleTap: () => _showFilterSheet(),
      ),
      // Original top filter panel hidden (duplicate of title panel).
      body: ComicList(surface: 'ranking', titleVisibility: _titleVisibility,
        onTitleShowGestureAgain: (dir) => _showFilterSheet(direction: dir),
        key: Key(optionValue),
        filterContext: FilterContext.ranking,
        errorLeading: SizedBox(height: topPadding),
        leadingSliver: SizedBox(height: topPadding).toSliver(),
        loadPage: data.rankingData!.load == null
            ? null
            : (i) => data.rankingData!.load!(optionValue, i),
        loadNext: data.rankingData!.loadWithNext == null
            ? null
            : (i) => data.rankingData!.loadWithNext!(optionValue, i),
      ),
    );
  }

  Widget buildOptionItem(String text, String value, BuildContext context,
      {void Function()? onChanged}) {
    return OptionChip(
      text: text,
      isSelected: value == optionValue,
      onTap: () {
        if (value == optionValue) return;
        setState(() {
          optionValue = value;
        });
        onChanged?.call();
      },
    );
  }

  void _showFilterSheet({Offset direction = const Offset(0, 1)}) {
    showDirectionalFilterPanel(
      context,
      swipeDirection: direction,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(title: Text('Filter'.tl)),
            buildOptionsBox(onChanged: () => setSheet(() {})),
          ]),
        ),
      ),
    );
  }

  Widget buildOptionsBox({void Function()? onChanged}) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var option in options.entries)
          buildOptionItem(option.value.tl, option.key, context,
              onChanged: onChanged)
      ],
    ).paddingLeft(8).paddingRight(8);
  }

  Widget buildOptions() {
    List<Widget> children = [];
    children.add(Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var option in options.entries)
          buildOptionItem(option.value.tl, option.key, context)
      ],
    ));
    return SliverToBoxAdapter(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [...children, const Divider()],
      ).paddingLeft(8).paddingRight(8),
    );
  }
}
