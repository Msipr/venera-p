import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/pages/search_page.dart';
import 'package:venera/utils/translations.dart';

class NewTabPage extends StatefulWidget {
  const NewTabPage({super.key});

  @override
  State<NewTabPage> createState() => _NewTabPageState();
}

class _NewTabPageState extends State<NewTabPage> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submitSearch() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    context.to(() => const SearchPage());
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text('New Tab'.tl),
        elevation: 0,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.explore_outlined, size: 64, color: colors.primary),
              const SizedBox(height: 16),
              Text(
                'Search & Discover'.tl,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 24),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: TextField(
                  controller: _controller,
                  decoration: InputDecoration(
                    hintText: 'Search comics, tags, authors...'.tl,
                    prefixIcon: const Icon(Icons.search),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.arrow_forward),
                      onPressed: _submitSearch,
                    ),
                  ),
                  onSubmitted: (_) => _submitSearch(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
