import 'package:flutter/material.dart';
import 'package:memex/domain/models/source_backed_answer.dart';
import 'package:memex/ui/core/themes/app_colors.dart';
import 'package:memex/utils/user_storage.dart';

class SourceBackedAnswerView extends StatelessWidget {
  const SourceBackedAnswerView({
    super.key,
    required this.answer,
    required this.sources,
    required this.onOpenSource,
    this.ambiguous = false,
  });

  final SourceBackedAnswer answer;
  final List<ResolvedSource> sources;
  final void Function(ResolvedSource source) onOpenSource;
  final bool ambiguous;

  @override
  Widget build(BuildContext context) {
    final l10n = UserStorage.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          answer.insufficientEvidence
              ? l10n.sourceBackedInsufficient
              : answer.text,
          key: answer.insufficientEvidence
              ? const ValueKey('source_backed_insufficient')
              : const ValueKey('source_backed_text'),
          style: const TextStyle(
            fontSize: 14,
            color: AppColors.textSecondary,
            height: 1.5,
          ),
        ),
        if (ambiguous)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l10n.sourceBackedUncertain,
              key: const ValueKey('source_backed_uncertain'),
            ),
          ),
        for (final source in sources)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton(
              key: ValueKey('source_link_${source.factId}'),
              onPressed: () => onOpenSource(source),
              child: Text(
                '${l10n.sourceBackedOpenSource} · ${_formatDate(source.timestamp)}',
              ),
            ),
          ),
      ],
    );
  }

  String _formatDate(int timestamp) {
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000, isUtc: true);
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }
}
