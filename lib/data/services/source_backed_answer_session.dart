import 'dart:convert';
import 'dart:io';

import 'package:memex/data/services/source_backed_answer_validator.dart';
import 'package:memex/domain/models/source_backed_answer.dart';

/// Holds one in-flight source-backed answer. Default-off callers use this
/// so a cancelled or restarted request cannot apply a late result.
class SourceBackedAnswerSession {
  int _generation = 0;
  bool _cancelled = false;
  SourceBackedAnswer? answer;
  List<ResolvedSource> sources = const [];

  int begin() {
    _cancelled = false;
    answer = null;
    sources = const [];
    return ++_generation;
  }

  void cancel() {
    _cancelled = true;
  }

  bool get isCancelled => _cancelled;

  bool apply({
    required int generation,
    required SourceBackedAnswer nextAnswer,
    required List<ResolvedSource> nextSources,
  }) {
    if (_cancelled || generation != _generation) return false;
    answer = nextAnswer;
    sources = nextSources;
    return true;
  }

  Future<void> persist(File file) async {
    final current = answer;
    if (current == null) return;
    await file.writeAsString(jsonEncode({
      'answer': current.toJson(),
      'sources': [
        for (final source in sources)
          {
            'fact_id': source.factId,
            'revision': source.revision,
          },
      ],
    }));
  }

  Future<bool> restore({
    required File file,
    required SourceBackedAnswerValidator validator,
  }) async {
    if (!await file.exists()) return false;
    return restoreJson(
      raw: await file.readAsString(),
      validator: validator,
    );
  }

  Future<bool> restoreJson({
    required String raw,
    required SourceBackedAnswerValidator validator,
  }) async {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final restored = SourceBackedAnswer.fromJson(
      Map<String, dynamic>.from(decoded['answer'] as Map),
    );
    final resolved = await validator.resolve(restored);
    final generation = begin();
    return apply(
      generation: generation,
      nextAnswer: restored,
      nextSources: resolved,
    );
  }
}
