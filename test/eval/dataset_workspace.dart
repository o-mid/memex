import 'dart:io';

import 'package:drift/native.dart';
import 'package:memex/data/services/file_operation_service.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/data/services/search_service.dart';
import 'package:memex/db/app_database.dart';
import 'package:memex/domain/models/card_model.dart';
import 'package:path/path.dart' as p;

import 'recall_workspace.dart';

class DatasetRecord {
  const DatasetRecord({
    required this.id,
    required this.date,
    required this.text,
    required this.factId,
  });

  final String id;
  final String date;
  final String text;
  final String factId;
}

class DatasetQuestion {
  const DatasetQuestion({
    required this.id,
    required this.query,
    required this.answer,
    required this.supportIds,
    required this.kind,
    required this.split,
    required this.historyId,
  });

  final String id;
  final String query;
  final String? answer;
  final List<String> supportIds;
  final String kind;
  final String split;
  final String historyId;

  bool get insufficientEvidence => answer == null;
}

class DatasetHistory {
  const DatasetHistory({
    required this.historyId,
    required this.split,
    required this.records,
    required this.questions,
  });

  final String historyId;
  final String split;
  final List<DatasetRecord> records;
  final List<DatasetQuestion> questions;
}

Future<RecallWorkspace> seedDatasetHistory({
  required DatasetHistory history,
  required String userId,
}) async {
  final root =
      await Directory.systemTemp.createTemp('memex_recall_${history.historyId}_');
  await FileSystemService.init(root.path);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  AppDatabase.setTestInstance(db);
  await db.searchDao.createFtsTables();

  final fs = FileSystemService.instance;
  await fs.ensureDirectory(fs.getWorkspacePath(userId));
  await fs.ensureDirectory(fs.getCardsPath(userId));
  await fs.ensureDirectory(fs.getPkmPath(userId));

  final aliasToFactId = <String, String>{};
  for (final record in history.records) {
    aliasToFactId[record.id] = record.factId;
    final timestamp = _timestampSeconds(record.date);
    final card = CardData(
      factId: record.factId,
      timestamp: timestamp,
      createdAt: timestamp,
      status: 'completed',
      tags: const [],
      uiConfigs: [
        UiConfig(templateId: 'classic_card', data: {'content': record.text}),
      ],
      title: record.id,
      fact: record.text,
    );
    final wrote = await fs.safeWriteCardFile(userId, record.factId, card);
    if (!wrote) {
      throw StateError('Failed to write card ${record.factId}');
    }

    final pkmPath = p.join(
      fs.getPkmPath(userId),
      'Resources',
      'recall',
      '${record.id}.md',
    );
    await fs.ensureDirectory(p.dirname(pkmPath));
    await FileOperationService.instance.writeFile(
      filePath: pkmPath,
      workingDirectory: fs.getWorkspacePath(userId),
      content:
          '${record.id}\n${record.text}\n<!-- fact_id: ${record.factId} -->\n',
    );
  }

  SearchService.instance.init(userId);
  await SearchService.instance.rebuildAll(userId);
  return RecallWorkspace(
    root: root,
    userId: userId,
    aliasToFactId: aliasToFactId,
    database: db,
  );
}

int _timestampSeconds(String localDate) {
  final parts = localDate.split('-').map(int.parse).toList();
  final offset =
      DateTime.parse('2027-02-10T12:00:00+02:00').timeZoneOffset;
  final localNoon =
      DateTime.utc(parts[0], parts[1], parts[2], 12).subtract(offset);
  return localNoon.millisecondsSinceEpoch ~/ 1000;
}
