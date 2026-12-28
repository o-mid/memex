import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/source_backed_qa_runner.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'recall_fixture.dart';
import 'recall_workspace.dart';
import 'scripted_source_backed_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('change query keeps both Atlas date sources', () async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await UserStorage.initL10n();
    final fixture =
        await RecallFixture.load(File('test/fixtures/recall-seed.json'));
    final workspace = await seedRecallWorkspace(
      fixture: fixture,
      workspace: 'A',
      userId: 'source_change',
    );
    addTearDown(workspace.dispose);
    final result = await SourceBackedQaRunner().answer(
      userId: workspace.userId,
      query: 'How did the Atlas launch date change?',
      model: ScriptedSourceBackedModel(),
    );
    expect(result.answer.insufficientEvidence, isFalse);
    expect(
      result.sources.map((source) => source.factId).toSet(),
      {
        workspace.aliasToFactId['a1'],
        workspace.aliasToFactId['a3'],
      },
    );
  });
}
