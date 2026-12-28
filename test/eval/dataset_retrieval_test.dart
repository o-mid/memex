import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/search_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:memex/utils/user_storage.dart';

import 'dataset_workspace.dart';
import 'recall_workspace.dart';
import 'retrieval_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late List<DatasetHistory> histories;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await UserStorage.initL10n();
    final raw = jsonDecode(
      await File('test/fixtures/recall-dataset.json').readAsString(),
    ) as Map<String, dynamic>;
    histories = [
      for (final history in raw['histories'] as List)
        _parseHistory(history as Map<String, dynamic>),
    ];
    expect(histories, hasLength(10));
    expect(
      histories.expand((history) => history.questions),
      hasLength(60),
    );
  });

  test('run the frozen 60-question set through Memex retrieval', () async {
    final cases = <Map<String, dynamic>>[];
    final searchRows = <Map<String, dynamic>>[];
    final grepRows = <Map<String, dynamic>>[];
    final fusionRows = <Map<String, dynamic>>[];

    for (final history in histories) {
      final workspace = await seedDatasetHistory(
        history: history,
        userId: 'recall_${history.historyId}',
      );

      final before = await snapshotWorkspace(workspace.workspacePath);
      final adapter = RetrievalAdapter(
        userId: workspace.userId,
        aliasByFactId: {
          for (final entry in workspace.aliasToFactId.entries)
            entry.value: entry.key,
        },
      );

      for (final question in history.questions) {
        final baseline = await adapter.searchServiceRaw(question.query);
        final grep = await adapter.grepScripted(question.query);
        final pkm = await SearchService.instance.searchPkmFiles(
          workspace.userId,
          question.query,
          limit: 10,
        );
        final cards = await SearchService.instance.searchCards(
          question.query,
          limit: 10,
        );
        final fused = _rrf(
          pkmAliases: [
            for (final row in pkm)
              ..._aliasesFromText(
                '${row['snippet'] ?? ''} ${row['path'] ?? ''}',
                workspace,
              ),
          ],
          cardAliases: [
            for (final row in cards)
              workspace.aliasToFactId.entries
                  .firstWhere(
                    (entry) => entry.value == row['fact_id'],
                    orElse: () => const MapEntry('', ''),
                  )
                  .key,
          ].where((alias) => alias.isNotEmpty).toList(),
        ).take(5).toList();

        final baselineIds =
            baseline.hits.expand((hit) => hit.resolvedIds).toList();
        final grepIds = grep.hits.expand((hit) => hit.resolvedIds).toList();

        cases.add({
          'case_id': question.id,
          'history_id': history.historyId,
          'split': history.split,
          'kind': question.kind,
          'query': question.query,
          'answer': question.answer,
          'required': question.supportIds,
          'search_service': baselineIds,
          'grep_scripted': grepIds,
          'fusion': fused,
          'search_latency_ms': baseline.elapsedMs,
          'grep_latency_ms': grep.elapsedMs,
          'search_error': baseline.error,
          'grep_error': grep.error,
        });

        searchRows.add(_contractRow(
          runId: 'memex-dataset-search',
          provider: 'search_service',
          question: question,
          ranked: baselineIds,
          latencyMs: baseline.elapsedMs,
          error: baseline.error,
        ));
        grepRows.add(_contractRow(
          runId: 'memex-dataset-grep',
          provider: 'quick_query_grep',
          question: question,
          ranked: grepIds,
          latencyMs: grep.elapsedMs,
          error: grep.error,
        ));
        fusionRows.add(_contractRow(
          runId: 'memex-dataset-fusion',
          provider: 'reciprocal_rank_fusion',
          question: question,
          ranked: fused,
          latencyMs: baseline.elapsedMs,
          error: null,
        ));
      }

      final after = await snapshotWorkspace(workspace.workspacePath);
      expect(after, before, reason: '${history.historyId} wrote journal files');
      await workspace.dispose();
    }

    expect(cases, hasLength(60));

    final report = {
      'schema': 'dataset-retrieval-0.1',
      'dataset_sha256':
          '679584965efeda1c0ccc1248a30d38abb811dd0e3e912763531ffacd5fcd8aa5',
      'note':
          'Each history was seeded alone. The 12 smoke cases stayed separate. Held-out rows were recorded once and were not used to change ranking.',
      'cases': cases,
    };

    final out = Platform.environment['MEMEX_DATASET_OUT'];
    if (out != null && out.isNotEmpty) {
      await File(out).writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
      );
    }
    await _writeContract(
      Platform.environment['MEMEX_DATASET_SEARCH_OUT'],
      searchRows,
    );
    await _writeContract(
      Platform.environment['MEMEX_DATASET_GREP_OUT'],
      grepRows,
    );
    await _writeContract(
      Platform.environment['MEMEX_DATASET_FUSION_OUT'],
      fusionRows,
    );
  });
}

DatasetHistory _parseHistory(Map<String, dynamic> raw) {
  final records = <DatasetRecord>[];
  final dateCounts = <String, int>{};
  for (final row in raw['records'] as List) {
    final record = row as Map<String, dynamic>;
    final date = record['date'] as String;
    final next = (dateCounts[date] ?? 0) + 1;
    dateCounts[date] = next;
    records.add(
      DatasetRecord(
        id: record['id'] as String,
        date: date,
        text: record['text'] as String,
        factId: '${date.replaceAll('-', '/')}.md#ts_$next',
      ),
    );
  }
  return DatasetHistory(
    historyId: raw['history_id'] as String,
    split: raw['split'] as String,
    records: records,
    questions: [
      for (final row in raw['questions'] as List)
        DatasetQuestion(
          id: (row as Map<String, dynamic>)['id'] as String,
          query: row['query'] as String,
          answer: row['answer'] as String?,
          supportIds: (row['support_ids'] as List).cast<String>(),
          kind: row['kind'] as String,
          split: raw['split'] as String,
          historyId: raw['history_id'] as String,
        ),
    ],
  );
}

Map<String, dynamic> _contractRow({
  required String runId,
  required String provider,
  required DatasetQuestion question,
  required List<String> ranked,
  required int latencyMs,
  required String? error,
}) {
  return {
    'run_id': runId,
    'repo_sha': Platform.environment['MEMEX_RECALL_SHA'],
    'mode': 'retrieval',
    'provider_or_script': provider,
    'prompt_digest': null,
    'device': 'local-host',
    'corpus_size': 6,
    'case_id': question.id,
    'trial_index': 0,
    'status': error == null ? 'passed' : 'errored',
    'ranked_evidence_ids': ranked,
    'claimed_support_ids': ranked.take(5).toList(),
    'action_audit': {'writes': 0},
    'latency_ms': latencyMs,
    'usage': null,
    'measured_cost': null,
    'cache_state': 'cold',
    'abstained': question.insufficientEvidence && ranked.isEmpty,
  };
}

Future<void> _writeContract(
  String? path,
  List<Map<String, dynamic>> rows,
) async {
  if (path == null || path.isEmpty) return;
  await File(path).writeAsString(
    const JsonEncoder.withIndent('  ').convert({
      'schema': 'recall-result-0.1',
      'results': rows,
    }),
  );
}

List<String> _aliasesFromText(String text, RecallWorkspace workspace) {
  final aliases = <String>[];
  for (final entry in workspace.aliasToFactId.entries) {
    if (text.contains(entry.key) || text.contains(entry.value)) {
      aliases.add(entry.key);
    }
  }
  return aliases;
}

List<String> _rrf({
  required List<String> pkmAliases,
  required List<String> cardAliases,
}) {
  const k = 60;
  final scores = <String, double>{};
  void add(List<String> ranked) {
    final seen = <String>{};
    var rank = 0;
    for (final alias in ranked) {
      if (!seen.add(alias)) continue;
      rank++;
      scores[alias] = (scores[alias] ?? 0) + 1 / (k + rank);
    }
  }

  add(pkmAliases);
  add(cardAliases);
  final ordered = scores.keys.toList()
    ..sort((a, b) {
      final cmp = scores[b]!.compareTo(scores[a]!);
      if (cmp != 0) return cmp;
      return a.compareTo(b);
    });
  return ordered;
}
