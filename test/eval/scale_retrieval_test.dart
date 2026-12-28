import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/file_operation_service.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/data/services/search_service.dart';
import 'package:memex/db/app_database.dart';
import 'package:memex/domain/models/card_model.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:memex/utils/user_storage.dart';

import 'recall_fixture.dart';
import 'recall_workspace.dart';
import 'retrieval_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late RecallFixture fixture;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await UserStorage.initL10n();
    fixture = await RecallFixture.load(File('test/fixtures/recall-seed.json'));
  });

  test('scale, mutation, and workspace-switch retrieval stay measurable',
      () async {
    final workspace = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'recall_scale',
    );

    final adapter = RetrievalAdapter(
      userId: workspace.userId,
      aliasByFactId: {
        for (final entry in workspace.aliasToFactId.entries)
          entry.value: entry.key,
      },
    );

    const currentQuery = 'When is the Atlas pilot now scheduled?';
    final report = <String, dynamic>{
      'schema': 'scale-retrieval-0.1',
      'query': currentQuery,
      'required_alias': 'a3',
    };

    report['baseline'] = await _measure(adapter, currentQuery, 'a3');

    await _addIrrelevant(workspace, count: 100, start: 0);
    report['scale_100'] = await _measure(adapter, currentQuery, 'a3');

    await _addIrrelevant(workspace, count: 900, start: 100);
    report['scale_1000'] = await _measure(adapter, currentQuery, 'a3');

    final emptyPkm = await SearchService.instance.searchPkmFiles(
      workspace.userId,
      '   ',
    );
    final emptyCards = await SearchService.instance.searchCards('');
    report['empty_query'] = {
      'pkm_hits': emptyPkm.length,
      'card_hits': emptyCards.length,
    };
    expect(emptyPkm, isEmpty);
    expect(emptyCards, isEmpty);

    final a3 = fixture.records.firstWhere((record) => record.alias == 'a3');
    await FileSystemService.instance.deleteCard(workspace.userId, a3.factId);
    final a3Pkm = p.join(
      FileSystemService.instance.getPkmPath(workspace.userId),
      'Resources',
      'recall',
      'a3.md',
    );
    final a3PkmFile = File(a3Pkm);
    if (await a3PkmFile.exists()) {
      await a3PkmFile.delete();
    }
    await SearchService.instance.rebuildAll(workspace.userId);
    final afterDelete = await adapter.searchServiceRaw('January 19');
    report['deleted_a3'] = {
      'query': 'January 19',
      'resolved_ids':
          afterDelete.hits.expand((hit) => hit.resolvedIds).toList(),
      'elapsed_ms': afterDelete.elapsedMs,
      'still_returns_a3': afterDelete.hits
          .expand((hit) => hit.resolvedIds)
          .contains('a3'),
    };

    const editedText =
        'Atlas pilot moved to January 26. This replaces January 19.';
    await FileSystemService.instance.safeWriteCardFile(
      workspace.userId,
      a3.factId,
      CardData(
        factId: a3.factId,
        timestamp: a3.factId.hashCode,
        createdAt: a3.factId.hashCode,
        status: 'completed',
        tags: const [],
        uiConfigs: [
          const UiConfig(
            templateId: 'classic_card',
            data: {'content': editedText},
          ),
        ],
        title: 'a3',
        fact: editedText,
      ),
    );
    await FileOperationService.instance.writeFile(
      filePath: a3Pkm,
      workingDirectory: workspace.workspacePath,
      content: '$editedText\n<!-- fact_id: ${a3.factId} -->\n',
    );
    await SearchService.instance.rebuildAll(workspace.userId);
    final afterEdit = await adapter.searchServiceRaw('January 26');
    report['edited_a3'] = {
      'query': 'January 26',
      'resolved_ids': afterEdit.hits.expand((hit) => hit.resolvedIds).toList(),
      'elapsed_ms': afterEdit.elapsedMs,
      'returns_a3':
          afterEdit.hits.expand((hit) => hit.resolvedIds).contains('a3'),
    };

    final fs = FileSystemService.instance;
    for (var i = 0; i < 6; i++) {
      final stalePath = p.join(
        fs.getPkmPath(workspace.userId),
        'Archives',
        'stale_$i.md',
      );
      await fs.ensureDirectory(p.dirname(stalePath));
      await FileOperationService.instance.writeFile(
        filePath: stalePath,
        workingDirectory: workspace.workspacePath,
        content: 'Atlas archive note $i. Atlas Atlas Atlas.\n',
      );
    }
    await SearchService.instance.rebuildPkmFtsIndex(workspace.userId);
    final staleLimited = await SearchService.instance.searchPkmFiles(
      workspace.userId,
      'Atlas',
      limit: 3,
    );
    report['stale_limit_3'] = {
      'hit_count': staleLimited.length,
      'paths': staleLimited.map((row) => row['path']).toList(),
    };
    expect(staleLimited, hasLength(3));

    await workspace.dispose();

    final workspaceA = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'recall_scale_a',
    );
    final rootA = workspaceA.root.path;
    final workspaceB = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'B',
      userId: 'recall_scale_b',
    );
    await FileSystemService.init(rootA);
    AppDatabase.setTestInstance(workspaceA.database);
    SearchService.instance.init('recall_scale_a');
    final pending = SearchService.instance.searchPkmFiles(
      'recall_scale_a',
      'Atlas',
    );
    await FileSystemService.init(workspaceB.root.path);
    AppDatabase.setTestInstance(workspaceB.database);
    SearchService.instance.init('recall_scale_b');
    final during = await pending;
    final afterSwitch = await SearchService.instance.searchPkmFiles(
      'recall_scale_b',
      'Atlas',
    );
    report['workspace_switch'] = {
      'during_contains_b_budget': during
          .map((row) => '${row['snippet']}')
          .join('\n')
          .contains('EUR 800'),
      'after_contains_a_january19': afterSwitch
          .map((row) => '${row['snippet']}')
          .join('\n')
          .contains('January 19'),
      'during_hit_count': during.length,
      'after_hit_count': afterSwitch.length,
    };
    expect(report['workspace_switch']['during_contains_b_budget'], isFalse);
    expect(report['workspace_switch']['after_contains_a_january19'], isFalse);

    await workspaceB.dispose();
    await FileSystemService.init(rootA);
    await workspaceA.dispose();

    final out = Platform.environment['MEMEX_SCALE_OUT'];
    if (out != null && out.isNotEmpty) {
      await File(out).writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
      );
    }
  });
}

Future<Map<String, dynamic>> _measure(
  RetrievalAdapter adapter,
  String query,
  String requiredAlias,
) async {
  final started = DateTime.now();
  final run = await adapter.searchServiceRaw(query);
  final ids = run.hits.expand((hit) => hit.resolvedIds).toList();
  return {
    'resolved_ids': ids,
    'hit_required': ids.contains(requiredAlias),
    'elapsed_ms': DateTime.now().difference(started).inMilliseconds,
    'error': run.error,
  };
}

Future<void> _addIrrelevant(
  RecallWorkspace workspace, {
  required int count,
  required int start,
}) async {
  final fs = FileSystemService.instance;
  for (var i = 0; i < count; i++) {
    final n = start + i;
    final alias = 'irr_${n.toString().padLeft(4, '0')}';
    final factId = '2027/03/01.md#ts_${n + 1}';
    final text = 'Warehouse crate $n was counted. No project decision.';
    await fs.safeWriteCardFile(
      workspace.userId,
      factId,
      CardData(
        factId: factId,
        timestamp: 1800000000 + n,
        createdAt: 1800000000 + n,
        status: 'completed',
        tags: const [],
        uiConfigs: [
          UiConfig(templateId: 'classic_card', data: {'content': text}),
        ],
        title: alias,
        fact: text,
      ),
    );
    final pkmPath = p.join(
      fs.getPkmPath(workspace.userId),
      'Resources',
      'noise',
      '$alias.md',
    );
    await fs.ensureDirectory(p.dirname(pkmPath));
    await FileOperationService.instance.writeFile(
      filePath: pkmPath,
      workingDirectory: workspace.workspacePath,
      content: '$text\n<!-- fact_id: $factId -->\n',
    );
  }
  await SearchService.instance.rebuildAll(workspace.userId);
}
