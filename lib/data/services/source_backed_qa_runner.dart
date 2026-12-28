import 'dart:convert';

import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/data/services/search_service.dart';
import 'package:memex/data/services/source_backed_answer_validator.dart';
import 'package:memex/domain/models/source_backed_answer.dart';

class RetrievedSnippet {
  const RetrievedSnippet({
    required this.factId,
    required this.text,
  });

  final String factId;
  final String text;
}

/// Fake or scripted model boundary. The model sees the query and retrieved
/// snippets only. Expected labels stay outside this call.
abstract class SourceBackedQaModel {
  Future<String> complete({
    required String query,
    required List<RetrievedSnippet> snippets,
  });
}

class SourceBackedQaResult {
  const SourceBackedQaResult({
    required this.answer,
    required this.sources,
    required this.allowedFactIds,
    required this.userId,
  });

  final SourceBackedAnswer answer;
  final List<ResolvedSource> sources;
  final Set<String> allowedFactIds;
  final String userId;
}

/// Default-off read-only Q&A slice. Retrieves from the current workspace,
/// asks a model for a structured answer, then resolves claimed IDs only
/// against this request's allowed results.
class SourceBackedQaRunner {
  SourceBackedQaRunner({
    FileSystemService? fileSystem,
    SearchService? search,
  })  : _fileSystem = fileSystem ?? FileSystemService.instance,
        _search = search ?? SearchService.instance;

  final FileSystemService _fileSystem;
  final SearchService _search;

  static String keywordFromQuery(String query) {
    final latin = RegExp(r'[A-Za-z][A-Za-z0-9_-]{2,}')
        .allMatches(query)
        .map((match) => match.group(0)!)
        .where((word) => !_stopWords.contains(word.toLowerCase()))
        .toList();
    if (latin.isNotEmpty) {
      latin.sort((a, b) => b.length.compareTo(a.length));
      return latin.first;
    }
    final persian = RegExp(r'[\u0600-\u06FF]{2,}').firstMatch(query);
    if (persian != null) return persian.group(0)!;
    return query.trim();
  }

  Future<List<RetrievedSnippet>> retrieve(String userId, String query) async {
    final keyword = keywordFromQuery(query);
    if (keyword.isEmpty) return const [];

    final seen = <String>{};
    final snippets = <RetrievedSnippet>[];

    Future<void> addFact(String factId) async {
      if (!seen.add(factId)) return;
      if (!_looksLikeFactId(factId)) return;
      final card = await _fileSystem.readCardFile(userId, factId);
      if (card == null || card.deleted == true) return;
      snippets.add(RetrievedSnippet(factId: factId, text: card.fact ?? ''));
    }

    final cardHits = await _search.searchCards(keyword, limit: 8);
    for (final hit in cardHits) {
      final factId = hit['fact_id'] as String?;
      if (factId != null) await addFact(factId);
    }

    final pkmHits = await _search.searchPkmFiles(userId, keyword, limit: 8);
    for (final hit in pkmHits) {
      final content = '${hit['content'] ?? hit['snippet'] ?? ''}';
      final match = RegExp(r'fact_id:\s*(\d{4}/\d{2}/\d{2}\.md#ts_\d+)')
          .firstMatch(content);
      if (match != null) await addFact(match.group(1)!);
    }

    final cardFiles = await _fileSystem.listAllCardFiles(userId);
    for (final path in cardFiles) {
      final factId = _fileSystem.factIdFromCardPath(path);
      if (factId == null) continue;
      final card = await _fileSystem.readCardFile(userId, factId);
      final fact = card?.fact ?? '';
      if (fact.toLowerCase().contains(keyword.toLowerCase())) {
        await addFact(factId);
      }
    }

    return snippets;
  }

  Future<SourceBackedQaResult> answer({
    required String userId,
    required String query,
    required SourceBackedQaModel model,
  }) async {
    final snippets = await retrieve(userId, query);
    final allowed = {for (final snippet in snippets) snippet.factId};
    final raw = await model.complete(query: query, snippets: snippets);
    final parsed = parseModelOutput(raw);
    final validator = SourceBackedAnswerValidator(
      userId: userId,
      allowedFactIds: allowed,
    );
    final sources = await validator.resolve(parsed);
    return SourceBackedQaResult(
      answer: parsed,
      sources: sources,
      allowedFactIds: allowed,
      userId: userId,
    );
  }

  static SourceBackedAnswer parseModelOutput(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const SourceBackedAnswer(
        text: '',
        claims: [],
        insufficientEvidence: true,
      );
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) {
        return SourceBackedAnswer.fromJson(decoded);
      }
      if (decoded is Map) {
        return SourceBackedAnswer.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      // Plain model text stays untrusted and carries no source IDs.
    }
    return SourceBackedAnswer(
      text: trimmed,
      claims: const [],
      insufficientEvidence: false,
    );
  }

  static bool _looksLikeFactId(String value) {
    return RegExp(r'^\d{4}/\d{2}/\d{2}\.md#ts_\d+$').hasMatch(value);
  }
}

const _stopWords = {
  'the',
  'and',
  'for',
  'was',
  'what',
  'when',
  'who',
  'how',
  'did',
  'does',
  'now',
  'that',
  'this',
  'with',
  'from',
  'original',
  'scheduled',
  'change',
  'launch',
  'date',
  'pilot',
};
