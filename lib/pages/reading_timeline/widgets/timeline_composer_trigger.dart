import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';

/// Read-only X-style lightweight composer trigger shown in comic contexts.
///
/// Acts strictly as a clickable trigger opening [ReadingEntryEditorPage.show];
/// never renders an editable [TextField], avatar, nickname, or social UI.
class TimelineComposerTrigger extends StatelessWidget {
  final VoidCallback onTap;
  final String hintText;

  TimelineComposerTrigger({
    super.key,
    required this.onTap,
    String? hintText,
  }) : hintText = hintText ?? '记录这部漫画带给你的感受……'.tl;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.rate_review_outlined,
                size: 18,
                color: scheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  hintText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.edit_outlined,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
