import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/data/services/source_backed_answer_session.dart';
import 'package:memex/data/services/source_backed_answer_validator.dart';
import 'package:memex/domain/models/card_model.dart';
import 'package:memex/domain/models/source_backed_answer.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  const userId = 'source_session';
  const factId = '2027/01/04.md#ts_1';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('memex_source_session_');
    await FileSystemService.init(tempDir.path);
    await FileSystemService.instance.safeWriteCardFile(
      userId,
      factId,
      const CardData(
        factId: factId,
        timestamp: 1800000000,
        status: 'completed',
        tags: [],
        uiConfigs: [],
        fact: 'Atlas pilot moved to January 19.',
      ),
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('cancelled generation ignores a late source-backed result', () {
    final session = SourceBackedAnswerSession();
    final generation = session.begin();
    session.cancel();
    final applied = session.apply(
      generation: generation,
      nextAnswer: const SourceBackedAnswer(
        text: 'January 19',
        claims: [
          SourceClaim(text: 'January 19', supportIds: [factId]),
        ],
        insufficientEvidence: false,
      ),
      nextSources: const [
        ResolvedSource(
          factId: factId,
          fact: 'Atlas pilot moved to January 19.',
          timestamp: 1800000000,
          revision: '1',
        ),
      ],
    );
    expect(applied, isFalse);
    expect(session.answer, isNull);
  });

  test('restart restores a persisted answer and revalidates sources', () async {
    final validator = SourceBackedAnswerValidator(
      userId: userId,
      allowedFactIds: {factId},
    );
    final session = SourceBackedAnswerSession();
    final generation = session.begin();
    final answer = SourceBackedAnswer.fromJson({
      'text': 'January 19',
      'claims': [
        {
          'text': 'January 19',
          'support_ids': [factId],
        },
      ],
    });
    final resolved = await validator.resolve(answer);
    expect(
      session.apply(
        generation: generation,
        nextAnswer: answer,
        nextSources: resolved,
      ),
      isTrue,
    );

    final workspaceId = SourceBackedAnswerSession.workspaceIdFor(
      FileSystemService.instance.dataRoot,
    );
    await session.persistOwned(
      userId: userId,
      workspaceId: workspaceId,
      allowedFactIds: {factId},
    );

    final restarted = SourceBackedAnswerSession();
    expect(
      await restarted.restoreOwned(
        userId: userId,
        workspaceId: workspaceId,
        validator: validator,
      ),
      isTrue,
    );
    expect(restarted.answer?.text, 'January 19');
    expect(restarted.sources.single.factId, factId);
    expect(restarted.sources.single.fact, contains('January 19'));
  });
}
