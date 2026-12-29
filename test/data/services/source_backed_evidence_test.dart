import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/source_backed_evidence.dart';

void main() {
  test('citations bind only to fact IDs in that turn tool results', () {
    final log = SourceBackedEvidenceLog();
    log.beginTurn(
      turnId: 'turn-1',
      userId: 'account_a',
      workspaceId: 'ws-a',
      query: 'When is the Atlas pilot now scheduled?',
    );
    log.noteTraceStart(turnId: 'turn-1', traceId: 'grep-1');
    log.addToolResult(
      traceId: 'grep-1',
      result: 'Cards/2027/01/04.md#ts_1\nAtlas pilot moved to January 19.',
    );

    log.beginTurn(
      turnId: 'turn-2',
      userId: 'account_a',
      workspaceId: 'ws-a',
      query: 'Who tests Android?',
    );
    log.noteTraceStart(turnId: 'turn-2', traceId: 'grep-2');
    log.addToolResult(
      traceId: 'grep-2',
      result: '<!-- fact_id: 2027/01/06.md#ts_2 -->\nSara tests Android.',
    );

    expect(
      log.forTurn('turn-1')!.visibleFactIds,
      {'2027/01/04.md#ts_1'},
    );
    expect(
      log.forTurn('turn-2')!.visibleFactIds,
      {'2027/01/06.md#ts_2'},
    );
  });

  test('a tool result without a recorded start is ignored', () {
    final log = SourceBackedEvidenceLog();
    log.beginTurn(
      turnId: 'turn-1',
      userId: 'account_a',
      workspaceId: 'ws-a',
      query: 'Atlas',
    );
    log.addToolResult(
      traceId: 'late-grep',
      result: 'Cards/2027/01/04.md#ts_1',
    );
    expect(log.forTurn('turn-1')!.visibleFactIds, isEmpty);
  });

  test('post-hoc text without a fact marker is not treated as context', () {
    expect(
      SourceBackedEvidenceLog.factIdsFromToolResult(
        'Atlas pilot moved to January 19.',
      ),
      isEmpty,
    );
  });
}
