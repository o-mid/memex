import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/db/app_database.dart';
import 'package:memex/domain/models/card_model.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no-key save path writes a readable card', () async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await UserStorage.initL10n();
    await UserStorage.saveUser('nokey');
    final tempDir = await Directory.systemTemp.createTemp('memex_nokey_path_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    await FileSystemService.init(tempDir.path);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    AppDatabase.setTestInstance(db);
    addTearDown(db.close);
    await db.searchDao.createFtsTables();

    const factId = '2027/01/08.md#ts_99';
    final wrote = await FileSystemService.instance.safeWriteCardFile(
      'nokey',
      factId,
      const CardData(
        factId: factId,
        timestamp: 1,
        status: 'completed',
        tags: [],
        uiConfigs: [],
        fact: 'Atlas pilot moved to January 19.',
      ),
    );
    expect(wrote, isTrue);
    final card = await FileSystemService.instance.readCardFile('nokey', factId);
    expect(card?.fact, 'Atlas pilot moved to January 19.');

    await FileSystemService.init(tempDir.path);
    final reopened =
        await FileSystemService.instance.readCardFile('nokey', factId);
    expect(reopened?.fact, 'Atlas pilot moved to January 19.');
  });
}
