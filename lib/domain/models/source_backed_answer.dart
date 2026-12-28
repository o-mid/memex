/// Structured answer payload for read-only Q&A.
///
/// Model text stays untrusted. Support IDs are claims until the validator
/// resolves them against this request's allowed retrieval results.
class SourceBackedAnswer {
  const SourceBackedAnswer({
    required this.text,
    required this.claims,
    required this.insufficientEvidence,
    this.schema = currentSchema,
  });

  static const currentSchema = 'source-backed-answer-0.1';

  final String schema;
  final String text;
  final List<SourceClaim> claims;
  final bool insufficientEvidence;

  factory SourceBackedAnswer.fromJson(Map<String, dynamic> json) {
    final claimsRaw = json['claims'];
    final claims = <SourceClaim>[];
    if (claimsRaw is List) {
      for (final item in claimsRaw) {
        if (item is Map<String, dynamic>) {
          claims.add(SourceClaim.fromJson(item));
        } else if (item is Map) {
          claims.add(SourceClaim.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return SourceBackedAnswer(
      schema: json['schema'] as String? ?? 'legacy',
      text: json['text'] as String? ?? json['answer'] as String? ?? '',
      claims: claims,
      insufficientEvidence: json['insufficient_evidence'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'schema': schema,
        'text': text,
        'claims': claims.map((claim) => claim.toJson()).toList(),
        'insufficient_evidence': insufficientEvidence,
      };
}

class SourceClaim {
  const SourceClaim({
    required this.text,
    required this.supportIds,
  });

  final String text;
  final List<String> supportIds;

  factory SourceClaim.fromJson(Map<String, dynamic> json) {
    final ids = json['support_ids'] ?? json['source_ids'];
    return SourceClaim(
      text: json['text'] as String? ?? '',
      supportIds: ids is List
          ? ids.map((id) => id.toString()).toList()
          : const <String>[],
    );
  }

  Map<String, dynamic> toJson() => {
        'text': text,
        'support_ids': supportIds,
      };
}

class ResolvedSource {
  const ResolvedSource({
    required this.factId,
    required this.fact,
    required this.timestamp,
    required this.revision,
  });

  final String factId;
  final String fact;
  final int timestamp;
  final String revision;
}

enum SourceTapStatus { open, missing, revised, workspaceChanged, notAllowed }

class SourceTapResult {
  const SourceTapResult({
    required this.status,
    this.source,
  });

  final SourceTapStatus status;
  final ResolvedSource? source;
}
