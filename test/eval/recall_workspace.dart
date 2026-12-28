import 'dart:io';

import 'package:drift/native.dart';
import 'package:memex/data/services/file_operation_service.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/data/services/search_service.dart';
import 'package:memex/db/app_database.dart';
import 'package:memex/domain/models/card_model.dart';
import 'package:path/path.dart' as p;

import 'recall_fixture.dart';

class RecallWorkspace {
  RecallWorkspace({
    required this.root,
    required this.userId,
    required this.aliasToFactId,
    required this.database,
  });

  final Directory root;
  final String userId;
  final Map<String, String> aliasToFactId;
  final AppDatabase database;

  String get workspacePath =>
      FileSystemService.instance.getWorkspacePath(userId);

  Future<void> dispose() async {
    SearchService.instance.reset();
    await AppDatabase.closeCurrent();
    await database.close();
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  }
}

Future<RecallWorkspace> seedRecallWorkspace({
  required RecallFixture fixture,
  required String workspace,
  required String userId,
}) async {
  final root = await Directory.systemTemp.createTemp('memex_recall_${workspace}_');
  await FileSystemService.init(root.path);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  AppDatabase.setTestInstance(db);
  await db.searchDao.createFtsTables();

  final fs = FileSystemService.instance;
  await fs.ensureDirectory(fs.getWorkspacePath(userId));
  await fs.ensureDirectory(fs.getCardsPath(userId));
  await fs.ensureDirectory(fs.getPkmPath(userId));

  final aliasToFactId = <String, String>{};
  for (final record in fixture.recordsFor(workspace)) {
    aliasToFactId[record.alias] = record.factId;
    final timestamp = _timestampSeconds(record.localDate, fixture.asOf);
    final card = CardData(
      factId: record.factId,
      timestamp: timestamp,
      createdAt: timestamp,
      status: 'completed',
      tags: const [],
      uiConfigs: [
        UiConfig(templateId: 'classic_card', data: {'content': record.text}),
      ],
      title: record.alias,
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
      '${record.alias}.md',
    );
    await fs.ensureDirectory(p.dirname(pkmPath));
    await FileOperationService.instance.writeFile(
      filePath: pkmPath,
      workingDirectory: fs.getWorkspacePath(userId),
      content: '${record.text}\n<!-- fact_id: ${record.factId} -->\n',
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

int _timestampSeconds(String localDate, DateTime asOf) {
  final parts = localDate.split('-').map(int.parse).toList();
  final offset = asOf.isUtc
      ? DateTime.parse(fixtureOffsetFallback).timeZoneOffset
      : asOf.timeZoneOffset;
  final localNoon = DateTime.utc(parts[0], parts[1], parts[2], 12)
      .subtract(offset);
  return localNoon.millisecondsSinceEpoch ~/ 1000;
}

const fixtureOffsetFallback = '2027-01-08T12:00:00+02:00';

Future<Map<String, String>> snapshotWorkspace(String workspacePath) async {
  final snapshot = <String, String>{};
  final dir = Directory(workspacePath);
  if (!await dir.exists()) return snapshot;
  await for (final entity in dir.list(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    snapshot[entity.path] = await entity.readAsString();
  }
  return snapshot;
}
