/// Binds source-backed citations to the notes a live read-only turn actually
/// received. Post-hoc retrieval is not treated as model context.
class SourceBackedTurnEvidence {
  SourceBackedTurnEvidence({
    required this.turnId,
    required this.userId,
    required this.workspaceId,
    required this.query,
  });

  final String turnId;
  final String userId;
  final String workspaceId;
  final String query;
  final Set<String> visibleFactIds = <String>{};
  final Map<String, String> traceTurns = <String, String>{};
}

class SourceBackedEvidenceLog {
  final Map<String, SourceBackedTurnEvidence> _turns =
      <String, SourceBackedTurnEvidence>{};

  static final _factId = RegExp(
    r'(?:fact_id:\s*|Cards/)(\d{4}/\d{2}/\d{2}\.md#ts_\d+)',
  );

  void beginTurn({
    required String turnId,
    required String userId,
    required String workspaceId,
    required String query,
  }) {
    _turns[turnId] = SourceBackedTurnEvidence(
      turnId: turnId,
      userId: userId,
      workspaceId: workspaceId,
      query: query,
    );
  }

  void bindOwner({
    required String turnId,
    required String userId,
    required String workspaceId,
  }) {
    final previous = _turns[turnId];
    if (previous == null) return;
    final next = SourceBackedTurnEvidence(
      turnId: turnId,
      userId: userId,
      workspaceId: workspaceId,
      query: previous.query,
    );
    next.visibleFactIds.addAll(previous.visibleFactIds);
    next.traceTurns.addAll(previous.traceTurns);
    _turns[turnId] = next;
  }

  void noteTraceStart({
    required String turnId,
    required String traceId,
  }) {
    final turn = _turns[turnId];
    if (turn == null) return;
    turn.traceTurns[traceId] = turnId;
  }

  void addToolResult({
    required String traceId,
    required String result,
  }) {
    SourceBackedTurnEvidence? owner;
    for (final turn in _turns.values) {
      if (turn.traceTurns[traceId] == turn.turnId) {
        owner = turn;
        break;
      }
    }
    if (owner == null) return;
    owner.visibleFactIds.addAll(factIdsFromToolResult(result));
  }

  SourceBackedTurnEvidence? forTurn(String turnId) => _turns[turnId];

  static Set<String> factIdsFromToolResult(String result) {
    return {
      for (final match in _factId.allMatches(result)) match.group(1)!,
    };
  }
}
