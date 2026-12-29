import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:memex/data/services/source_backed_answer_validator.dart';
import 'package:memex/domain/models/source_backed_answer.dart';
import 'package:memex/utils/user_storage.dart';

/// Holds one in-flight source-backed answer. Default-off callers use this
/// so a cancelled or restarted request cannot apply a late result.
class SourceBackedAnswerSession {
  static const snapshotSchema = 'source-backed-snapshot-1';

  int _generation = 0;
  bool _cancelled = false;
  SourceBackedAnswer? answer;
  List<ResolvedSource> sources = const [];

  int get generation => _generation;

  static String workspaceIdFor(String dataRoot) {
    return sha256.convert(utf8.encode(dataRoot)).toString();
  }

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

  Future<void> persistOwned({
    required String userId,
    required String workspaceId,
    required Set<String> allowedFactIds,
  }) async {
    final current = answer;
    if (current == null) return;
    final payload = jsonEncode({
      'schema': snapshotSchema,
      'user_id': userId,
      'workspace_id': workspaceId,
      'answer': current.toJson(),
      'allowed_fact_ids': allowedFactIds.toList(),
      'sources': [
        for (final source in sources)
          {
            'fact_id': source.factId,
            'revision': source.revision,
          },
      ],
    });
    await UserStorage.saveSourceBackedLastAnswer(userId, payload);
    final currentUser = await UserStorage.getUserId();
    if (currentUser != userId) return;
  }

  Future<bool> restoreOwned({
    required String userId,
    required String workspaceId,
    required SourceBackedAnswerValidator validator,
  }) async {
    final generation = _generation;
    final raw = await UserStorage.getSourceBackedLastAnswer(userId);
    if (raw == null) return false;
    if (_cancelled || generation != _generation) return false;
    return restoreJson(
      raw: raw,
      validator: validator,
      expectedUserId: userId,
      expectedWorkspaceId: workspaceId,
      generation: generation,
    );
  }

  Future<bool> restoreJson({
    required String raw,
    required SourceBackedAnswerValidator validator,
    required String expectedUserId,
    required String expectedWorkspaceId,
    int? generation,
  }) async {
    final started = generation ?? _generation;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return false;
      final map = Map<String, dynamic>.from(decoded);
      if (map['schema'] != snapshotSchema) return false;
      if (map['user_id'] != expectedUserId) return false;
      if (map['workspace_id'] != expectedWorkspaceId) return false;
      if (validator.userId != expectedUserId) return false;
      final restored = SourceBackedAnswer.fromJson(
        Map<String, dynamic>.from(map['answer'] as Map),
      );
      final resolved = await validator.resolve(restored);
      if (_cancelled || started != _generation) return false;
      return apply(
        generation: started,
        nextAnswer: restored,
        nextSources: resolved,
      );
    } catch (_) {
      return false;
    }
  }
}
