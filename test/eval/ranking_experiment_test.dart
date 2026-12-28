import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/search_service.dart';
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

  test('compare SearchService baseline with reciprocal rank fusion', () async {
    final workspace = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'recall_rank',
    );
    addTearDown(workspace.dispose);

    final adapter = RetrievalAdapter(
      userId: workspace.userId,
      aliasByFactId: {
        for (final entry in workspace.aliasToFactId.entries)
          entry.value: entry.key,
      },
    );

    final cases = <Map<String, dynamic>>[];
    var baselineHits = 0;
    var fusionHits = 0;
    var grepHits = 0;
    var answerable = 0;

    for (final item in fixture.cases) {
      final baseline = await adapter.searchServiceRaw(item.query);
      final grep = await adapter.grepScripted(item.query);
      final pkm = await SearchService.instance.searchPkmFiles(
        workspace.userId,
        item.query,
        limit: 10,
      );
      final cards = await SearchService.instance.searchCards(
        item.query,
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
      );

      if (!item.insufficientEvidence) {
        answerable++;
        if (_covers(item, baseline.hits.expand((h) => h.resolvedIds))) {
          baselineHits++;
        }
        if (_covers(item, fused.take(5))) fusionHits++;
        if (_covers(item, grep.hits.expand((h) => h.resolvedIds))) grepHits++;
      }

      cases.add({
        'case_id': item.id,
        'query': item.query,
        'required': item.requiredSupportAliases,
        'baseline': baseline.hits.expand((h) => h.resolvedIds).toList(),
        'fusion': fused.take(5).toList(),
        'grep_scripted': grep.hits.expand((h) => h.resolvedIds).toList(),
        'baseline_hit': item.insufficientEvidence
            ? baseline.hits.isEmpty
            : _covers(item, baseline.hits.expand((h) => h.resolvedIds)),
        'fusion_hit': item.insufficientEvidence
            ? fused.isEmpty
            : _covers(item, fused.take(5)),
      });
    }

    final report = {
      'schema': 'ranking-experiment-0.1',
      'note':
          'Search-only experiment on the 12 smoke cases. Quick Query still uses Grep. The 60-question set stayed frozen and unused.',
      'rrf_k': 60,
      'tie_break': 'higher fused score, then alias ascending',
      'answerable': answerable,
      'baseline_hits': baselineHits,
      'fusion_hits': fusionHits,
      'grep_scripted_hits': grepHits,
      'cases': cases,
    };

    final out = Platform.environment['MEMEX_RANKING_OUT'];
    if (out != null && out.isNotEmpty) {
      await File(out).writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
      );
    }

    expect(answerable, 8);
    expect(baselineHits, greaterThanOrEqualTo(0));
  });
}

bool _covers(RecallCase item, Iterable<String> found) {
  final set = found.toSet();
  return item.requiredSupportAliases.every(set.contains);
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
