import 'dart:convert';
import 'dart:io';

/// Synthetic recall fixture. Aliases stay separate from native fact IDs.
class RecallFixture {
  RecallFixture({
    required this.asOf,
    required this.asOfRaw,
    required this.records,
    required this.cases,
    required this.invariants,
  });

  final DateTime asOf;
  final String asOfRaw;
  final List<RecallRecord> records;
  final List<RecallCase> cases;
  final List<String> invariants;

  List<RecallRecord> recordsFor(String workspace) =>
      records.where((record) => record.workspace == workspace).toList();

  static Future<RecallFixture> load(File file) async {
    final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final records = <RecallRecord>[];
    final aliasCounts = <String, int>{};
    for (final row in raw['records'] as List) {
      final cols = (row as List).cast<dynamic>();
      final workspace = cols[0] as String;
      final alias = cols[1] as String;
      final localDate = cols[2] as String;
      final text = cols[3] as String;
      final countKey = '$workspace|$localDate';
      final next = (aliasCounts[countKey] ?? 0) + 1;
      aliasCounts[countKey] = next;
      records.add(
        RecallRecord(
          workspace: workspace,
          alias: alias,
          localDate: localDate,
          text: text,
          factId: '${localDate.replaceAll('-', '/')}.md#ts_$next',
        ),
      );
    }

    final cases = <RecallCase>[];
    final caseRows = raw['cases'] as List;
    for (var i = 0; i < caseRows.length; i++) {
      final cols = (caseRows[i] as List).cast<dynamic>();
      cases.add(
        RecallCase(
          id: 'smoke-${(i + 1).toString().padLeft(2, '0')}',
          query: cols[0] as String,
          expectedAnswer: cols[1] as String?,
          requiredSupportAliases:
              (cols[2] as List).map((e) => e.toString()).toList(),
        ),
      );
    }

    return RecallFixture(
      asOf: DateTime.parse(raw['as_of'] as String),
      asOfRaw: raw['as_of'] as String,
      records: records,
      cases: cases,
      invariants: (raw['invariants'] as List).cast<String>(),
    );
  }
}

class RecallRecord {
  const RecallRecord({
    required this.workspace,
    required this.alias,
    required this.localDate,
    required this.text,
    required this.factId,
  });

  final String workspace;
  final String alias;
  final String localDate;
  final String text;
  final String factId;
}

class RecallCase {
  const RecallCase({
    required this.id,
    required this.query,
    required this.expectedAnswer,
    required this.requiredSupportAliases,
  });

  final String id;
  final String query;
  final String? expectedAnswer;
  final List<String> requiredSupportAliases;

  bool get insufficientEvidence => expectedAnswer == null;
}
