import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:memex/utils/user_storage.dart';

import 'dataset_workspace.dart';
import 'recall_workspace.dart';
import 'retrieval_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late List<DatasetHistory> histories;
  late Map<String, List<Map<String, dynamic>>> probesByHistory;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await UserStorage.initL10n();
    final path = Platform.environment['MEMEX_DATASET_V2'] ??
        '/Users/omid/contrib-runs/memex/dataset-v2.json';
    final raw =
        jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
    probesByHistory = {
      for (final history in raw['histories'] as List)
        (history as Map<String, dynamic>)['history_id'] as String: [
          for (final probe
              in history['character_variant_probes'] as List? ?? const [])
            Map<String, dynamic>.from(probe as Map),
        ],
    };
    histories = [
      for (final history in raw['histories'] as List)
        _parseHistory(history as Map<String, dynamic>),
    ];
    expect(histories, hasLength(20));
    expect(histories.where((h) => h.split == 'dev'), hasLength(12));
    expect(histories.where((h) => h.split == 'unseen'), hasLength(8));
    expect(histories.expand((history) => history.questions), hasLength(120));
  });

  test('run the frozen v2 set through Memex retrieval', () async {
    final cases = <Map<String, dynamic>>[];
    final probes = <Map<String, dynamic>>[];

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
        cases.add({
          'case_id': question.id,
          'history_id': history.historyId,
          'split': history.split,
          'kind': question.kind,
          'query': question.query,
          'answer': question.answer,
          'required': question.supportIds,
          'search_service': _aliasesFromRun(baseline, workspace),
          'search_latency_ms': baseline.elapsedMs,
          'search_error': baseline.error,
        });
      }

      for (final probe in probesByHistory[history.historyId] ?? const []) {
        final query = probe['query'] as String;
        final baseline = await adapter.searchServiceRaw(query);
        probes.add({
          'case_id': probe['id'],
          'history_id': history.historyId,
          'split': history.split,
          'kind': probe['kind'],
          'query': query,
          'required': (probe['support_ids'] as List).cast<String>(),
          'search_service': _aliasesFromRun(baseline, workspace),
        });
      }

      final after = await snapshotWorkspace(workspace.workspacePath);
      expect(after, before, reason: '${history.historyId} wrote journal files');
      await workspace.dispose();
    }

    expect(cases, hasLength(120));
    final report = {
      'schema': 'dataset-retrieval-0.2',
      'cases': cases,
      'character_variant_probes': probes,
    };
    final out = Platform.environment['MEMEX_DATASET_V2_OUT'];
    if (out != null && out.isNotEmpty) {
      await File(out).writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
      );
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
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

List<String> _aliasesFromRun(RetrievalRun run, RecallWorkspace workspace) {
  final aliases = <String>[];
  for (final hit in run.hits) {
    aliases.addAll(hit.resolvedIds);
  }
  return aliases;
}
