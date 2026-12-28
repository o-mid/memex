import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/domain/models/source_backed_answer.dart';

/// Resolves claimed source IDs against this request's allowed retrieval set.
class SourceBackedAnswerValidator {
  SourceBackedAnswerValidator({
    required this.userId,
    required this.allowedFactIds,
    FileSystemService? fileSystem,
  }) : _fileSystem = fileSystem ?? FileSystemService.instance;

  final String userId;
  final Set<String> allowedFactIds;
  final FileSystemService _fileSystem;

  Future<List<ResolvedSource>> resolve(SourceBackedAnswer answer) async {
    if (answer.insufficientEvidence) return const [];
    final resolved = <ResolvedSource>[];
    final seen = <String>{};
    for (final claim in answer.claims) {
      for (final id in claim.supportIds) {
        if (!allowedFactIds.contains(id) || !seen.add(id)) continue;
        final source = await _readAllowed(id);
        if (source != null) resolved.add(source);
      }
    }
    return resolved;
  }

  Future<SourceTapResult> validateTap({
    required String factId,
    required String expectedRevision,
    required String expectedUserId,
  }) async {
    if (expectedUserId != userId) {
      return const SourceTapResult(status: SourceTapStatus.workspaceChanged);
    }
    if (!allowedFactIds.contains(factId)) {
      return const SourceTapResult(status: SourceTapStatus.notAllowed);
    }
    final source = await _readAllowed(factId);
    if (source == null) {
      return const SourceTapResult(status: SourceTapStatus.missing);
    }
    if (source.revision != expectedRevision) {
      return SourceTapResult(status: SourceTapStatus.revised, source: source);
    }
    return SourceTapResult(status: SourceTapStatus.open, source: source);
  }

  Future<ResolvedSource?> _readAllowed(String factId) async {
    if (!_looksLikeFactId(factId)) return null;
    final card = await _fileSystem.readCardFile(userId, factId);
    if (card == null || card.deleted == true) return null;
    final fact = card.fact ?? '';
    return ResolvedSource(
      factId: factId,
      fact: fact,
      timestamp: card.timestamp,
      revision: _revision(card.timestamp, fact),
    );
  }

  bool _looksLikeFactId(String value) {
    return RegExp(r'^\d{4}/\d{2}/\d{2}\.md#ts_\d+$').hasMatch(value);
  }

  String _revision(int timestamp, String fact) => '$timestamp:${fact.hashCode}';
}
