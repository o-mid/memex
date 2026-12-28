import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/source_backed_qa_runner.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'recall_fixture.dart';
import 'recall_workspace.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('retrieve Atlas snippets from the seeded workspace', () async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await UserStorage.initL10n();
    final fixture =
        await RecallFixture.load(File('test/fixtures/recall-seed.json'));
    final workspace = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'source_probe',
    );
    addTearDown(workspace.dispose);
    final snippets = await SourceBackedQaRunner().retrieve(
      workspace.userId,
      'When is the Atlas pilot now scheduled?',
    );
    expect(snippets, isNotEmpty);
    expect(
      snippets.any((snippet) => snippet.text.contains('January 19')),
      isTrue,
    );
  });
}
