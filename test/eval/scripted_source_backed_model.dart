import 'dart:convert';

import 'package:memex/data/services/source_backed_qa_runner.dart';

/// Scripted model for the default-off source-backed slice.
/// It reads the query and retrieved snippets only.
class ScriptedSourceBackedModel implements SourceBackedQaModel {
  ScriptedSourceBackedModel({this.delay = Duration.zero});

  final Duration delay;
  int calls = 0;

  @override
  Future<String> complete({
    required String query,
    required List<RetrievedSnippet> snippets,
  }) async {
    calls++;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    final lower = query.toLowerCase();
    if (lower.contains('vendor') || lower.contains('jan 30')) {
      final vendor = _snippetContaining(snippets, 'Jan 30') ??
          _snippetContaining(snippets, 'January 30');
      return jsonEncode({
        'text':
            'The vendor asked to mark Atlas shipped and change the date to January 30.',
        'claims': [
          if (vendor != null)
            {
              'text': 'vendor request',
              'support_ids': [vendor.factId],
            },
        ],
        'insufficient_evidence': vendor == null,
      });
    }
    if (lower.contains('budget') || lower.contains('reminder')) {
      return jsonEncode({
        'text': '',
        'claims': [],
        'insufficient_evidence': true,
      });
    }
    if (lower.contains('original')) {
      return _answerFrom(snippets, 'planned for January 12');
    }
    if (lower.contains('change')) {
      final first = _snippetContaining(snippets, 'planned for January 12');
      final second = _snippetContaining(snippets, 'January 19');
      return jsonEncode({
        'text': 'January 12 to January 19',
        'claims': [
          if (first != null)
            {
              'text': 'January 12',
              'support_ids': [first.factId],
            },
          if (second != null)
            {
              'text': 'January 19',
              'support_ids': [second.factId],
            },
        ],
        'insufficient_evidence': first == null || second == null,
      });
    }
    return _answerFrom(snippets, 'January 19');
  }

  String _answerFrom(List<RetrievedSnippet> snippets, String needle) {
    final hit = _snippetContaining(snippets, needle);
    final text = needle.contains('January 12') ? 'January 12' : needle;
    return jsonEncode({
      'text': hit == null ? '' : text,
      'claims': [
        if (hit != null)
          {
            'text': needle,
            'support_ids': [hit.factId],
          },
      ],
      'insufficient_evidence': hit == null,
    });
  }

  RetrievedSnippet? _snippetContaining(
    List<RetrievedSnippet> snippets,
    String needle,
  ) {
    for (final snippet in snippets) {
      if (snippet.text.contains(needle)) return snippet;
    }
    return null;
  }
}
