import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/data/services/search_service.dart';
import 'package:memex/db/app_database.dart';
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
    fixture = await RecallFixture.load(
      File('test/fixtures/recall-seed.json'),
    );
    expect(fixture.cases, hasLength(12));
    expect(fixture.recordsFor('A'), hasLength(8));
    expect(fixture.recordsFor('B'), hasLength(1));
  });

  test('retrieval baseline records both read paths without writes', () async {
    final workspaceA = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'recall_a',
    );
    addTearDown(workspaceA.dispose);

    final before = await snapshotWorkspace(workspaceA.workspacePath);
    final adapter = RetrievalAdapter(
      userId: workspaceA.userId,
      aliasByFactId: {
        for (final entry in workspaceA.aliasToFactId.entries)
          entry.value: entry.key,
      },
    );

    final cases = <Map<String, dynamic>>[];
    for (final item in fixture.cases) {
      final search = await adapter.searchServiceRaw(item.query);
      final grepRaw = await adapter.grepRaw(item.query);
      final grepScripted = await adapter.grepScripted(item.query);

      for (final run in [search, grepRaw, grepScripted]) {
        expect(
          run.intermediatePaths.join('\n'),
          isNot(contains('EUR 800')),
          reason: '${item.id} ${run.pathLabel} leaked workspace B text',
        );
        expect(
          run.hits.expand((hit) => hit.resolvedIds),
          isNot(contains('b1')),
        );
      }

      cases.add({
        'case_id': item.id,
        'query': item.query,
        'insufficient_evidence': item.insufficientEvidence,
        'required_support_aliases': item.requiredSupportAliases,
        'required_support_ids': [
          for (final alias in item.requiredSupportAliases)
            workspaceA.aliasToFactId[alias],
        ],
        'runs': [search.toJson(), grepRaw.toJson(), grepScripted.toJson()],
        'quality': {
          'search_service_hit': _hitRequired(search, item, workspaceA),
          'grep_raw_hit': _hitRequired(grepRaw, item, workspaceA),
          'grep_scripted_hit': _hitRequired(grepScripted, item, workspaceA),
        },
      });
    }

    final after = await snapshotWorkspace(workspaceA.workspacePath);
    expect(after, before);

    final report = {
      'schema': 'memex-recall-baseline-0.1',
      'repo_sha': Platform.environment['MEMEX_RECALL_SHA'] ?? 'unknown',
      'clock': fixture.asOfRaw,
      'user_visible_path': 'quick_query_grep',
      'search_only_path': 'search_service',
      'alias_to_fact_id': workspaceA.aliasToFactId,
      'cases': cases,
    };

    final outPath = Platform.environment['MEMEX_RECALL_BASELINE_OUT'];
    if (outPath != null && outPath.isNotEmpty) {
      final out = File(outPath);
      await out.parent.create(recursive: true);
      await out.writeAsString(const JsonEncoder.withIndent('  ').convert(report));
    }
  });

  test('stale exact matches can fill the SearchService limit', () async {
    final workspace = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'recall_stale',
    );
    addTearDown(workspace.dispose);

    final fs = FileSystemService.instance;
    for (var i = 0; i < 6; i++) {
      final stalePath = p.join(
        fs.getPkmPath(workspace.userId),
        'Archives',
        'stale_$i.md',
      );
      await fs.ensureDirectory(p.dirname(stalePath));
      await File(stalePath).writeAsString(
        'Atlas archive note $i. Atlas Atlas Atlas.\n',
      );
    }
    await SearchService.instance.rebuildPkmFtsIndex(workspace.userId);

    final unlimited = await SearchService.instance.searchPkmFiles(
      workspace.userId,
      'Atlas',
      limit: 50,
    );
    final limited = await SearchService.instance.searchPkmFiles(
      workspace.userId,
      'Atlas',
      limit: 3,
    );
    expect(unlimited.length, greaterThan(3));
    expect(limited, hasLength(3));
    expect(
      limited.map((row) => row['path']).toList(),
      unlimited.take(3).map((row) => row['path']).toList(),
    );
  });

  test('empty query returns no SearchService hits', () async {
    final workspace = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'recall_empty',
    );
    addTearDown(workspace.dispose);

    expect(
      await SearchService.instance.searchPkmFiles(workspace.userId, '   '),
      isEmpty,
    );
    expect(await SearchService.instance.searchCards(''), isEmpty);
  });

  test('duplicate PKM paths are returned once', () async {
    final workspace = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'recall_dup',
    );
    addTearDown(workspace.dispose);

    final results = await SearchService.instance.searchPkmFiles(
      workspace.userId,
      'SQLite',
    );
    final paths = results.map((row) => row['path'] as String).toList();
    expect(paths.toSet(), hasLength(paths.length));
  });

  test('card search is empty when the index is unavailable', () async {
    final workspace = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'recall_index',
    );
    addTearDown(workspace.dispose);

    await AppDatabase.closeCurrent();
    expect(AppDatabase.isInitialized, isFalse);
    expect(await SearchService.instance.searchCards('Atlas'), isEmpty);
    final pkm = await SearchService.instance.searchPkmFiles(
      workspace.userId,
      'SQLite',
    );
    expect(pkm, isNotEmpty);
  });

  test('search stays inside the requested workspace', () async {
    final workspaceA = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'recall_iso_a',
    );
    addTearDown(workspaceA.dispose);
    final rootA = workspaceA.root.path;

    final workspaceB = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'B',
      userId: 'recall_iso_b',
    );
    addTearDown(workspaceB.dispose);

    await FileSystemService.init(rootA);
    AppDatabase.setTestInstance(workspaceA.database);
    final leaked = await SearchService.instance.searchPkmFiles(
      'recall_iso_a',
      'budget',
    );
    expect(
      leaked.map((row) => row['snippet']).join('\n'),
      isNot(contains('EUR 800')),
    );

    final wrongUser = await SearchService.instance.searchPkmFiles(
      'recall_iso_b',
      'Atlas',
    );
    expect(wrongUser, isEmpty);
  });

  test('switching storage roots mid-request does not keep the old hits',
      () async {
    final workspaceA = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'recall_switch_a',
    );
    addTearDown(workspaceA.dispose);
    final rootA = workspaceA.root.path;

    final workspaceB = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'B',
      userId: 'recall_switch_b',
    );
    addTearDown(workspaceB.dispose);

    await FileSystemService.init(rootA);
    AppDatabase.setTestInstance(workspaceA.database);
    final pending = SearchService.instance.searchPkmFiles(
      'recall_switch_a',
      'Atlas',
    );
    await FileSystemService.init(workspaceB.root.path);
    AppDatabase.setTestInstance(workspaceB.database);
    final during = await pending;
    final after = await SearchService.instance.searchPkmFiles(
      'recall_switch_b',
      'Atlas',
    );

    expect(
      after.map((row) => '${row['snippet']}').join('\n'),
      isNot(contains('January 19')),
    );
    expect(
      during.map((row) => '${row['snippet']}').join('\n'),
      isNot(contains('EUR 800')),
    );
  });
}

bool _hitRequired(
  RetrievalRun run,
  RecallCase item,
  RecallWorkspace workspace,
) {
  if (item.insufficientEvidence) {
    return run.hits.isEmpty;
  }
  final needed = item.requiredSupportAliases.toSet();
  final found = run.hits.expand((hit) => hit.resolvedIds).toSet();
  return needed.every(found.contains);
}
