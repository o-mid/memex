import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/data/services/search_service.dart';
import 'package:memex/db/app_database.dart';
import 'package:memex/domain/models/card_model.dart';
import 'package:memex/domain/models/llm_config.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await UserStorage.initL10n();
  });

  test('configured user does not get the no-key first-run path', () async {
    await UserStorage.setNoKeyActivationEnabled(true);
    expect(await UserStorage.shouldOfferNoKeyActivation(), isTrue);

    await UserStorage.saveLLMConfigs(const [
      LLMConfig(
        key: 'local-ollama',
        type: LLMConfig.typeOllama,
        modelId: 'llama3',
        apiKey: '',
        baseUrl: 'http://127.0.0.1:11434',
      ),
    ]);
    expect(await UserStorage.shouldOfferNoKeyActivation(), isFalse);
  });

  test('no-key save sends no model request', () async {
    await UserStorage.saveUser('nokey');
    await UserStorage.setNoKeyActivationEnabled(true);
    final tempDir = await Directory.systemTemp.createTemp('memex_nokey_nomodel_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    await FileSystemService.init(tempDir.path);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    AppDatabase.setTestInstance(db);
    addTearDown(db.close);
    await db.searchDao.createFtsTables();
    SearchService.instance.init('nokey');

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
    await SearchService.instance.rebuildCardFtsIndex('nokey');
    final hits = await SearchService.instance.searchCards(
      'Atlas pilot moved to January 19.',
      limit: 5,
    );
    expect(hits, isNotEmpty);

    final configs = await UserStorage.getLLMConfigs();
    expect(configs.every((config) => !config.isValid), isTrue);

    final pageSource = await File(
      'lib/ui/user_setup/widgets/no_key_activation_page.dart',
    ).readAsString();
    expect(pageSource, isNot(contains('getAgentLLMResources')));
    expect(pageSource, isNot(contains('LLMClient')));
    expect(pageSource, isNot(contains('sendMessage')));
  });
}
