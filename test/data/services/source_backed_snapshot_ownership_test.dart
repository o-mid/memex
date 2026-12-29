import 'dart:convert';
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
  const factId = '2027/01/04.md#ts_1';
  const answer = SourceBackedAnswer(
    text: 'January 19',
    claims: [
      SourceClaim(text: 'January 19', supportIds: [factId]),
    ],
    insufficientEvidence: false,
  );

  Future<void> seed(String userId,
      {String fact = 'Atlas pilot moved to January 19.'}) async {
    await FileSystemService.instance.safeWriteCardFile(
      userId,
      factId,
      CardData(
        factId: factId,
        timestamp: 1800000000,
        status: 'completed',
        tags: [],
        uiConfigs: [],
        fact: fact,
      ),
    );
  }

  Future<SourceBackedAnswerSession> saveFor(
    String userId,
    String workspaceId,
  ) async {
    final session = SourceBackedAnswerSession();
    final generation = session.begin();
    final validator = SourceBackedAnswerValidator(
      userId: userId,
      allowedFactIds: {factId},
    );
    final resolved = await validator.resolve(answer);
    expect(
      session.apply(
        generation: generation,
        nextAnswer: answer,
        nextSources: resolved,
      ),
      isTrue,
    );
    await session.persistOwned(
      userId: userId,
      workspaceId: workspaceId,
      allowedFactIds: {factId},
    );
    return session;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('memex_source_owner_');
    await FileSystemService.init(tempDir.path);
    await seed('account_a');
    await seed('account_b');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('account B cannot restore account A source-backed snapshot', () async {
    final workspaceId = SourceBackedAnswerSession.workspaceIdFor(
      FileSystemService.instance.dataRoot,
    );
    await saveFor('account_a', workspaceId);

    final other = SourceBackedAnswerSession();
    final restored = await other.restoreOwned(
      userId: 'account_b',
      workspaceId: workspaceId,
      validator: SourceBackedAnswerValidator(
        userId: 'account_b',
        allowedFactIds: {factId},
      ),
    );
    expect(restored, isFalse);
    expect(other.answer, isNull);
  });

  test('same account cannot restore after the workspace root changes',
      () async {
    final firstRoot = FileSystemService.instance.dataRoot;
    final workspaceId = SourceBackedAnswerSession.workspaceIdFor(firstRoot);
    await saveFor('account_a', workspaceId);

    final otherRoot =
        await Directory.systemTemp.createTemp('memex_source_owner_b_');
    addTearDown(() async {
      if (await otherRoot.exists()) {
        await otherRoot.delete(recursive: true);
      }
    });
    await FileSystemService.init(otherRoot.path);
    await seed('account_a', fact: 'Other root January 19.');

    final restored = await SourceBackedAnswerSession().restoreOwned(
      userId: 'account_a',
      workspaceId: SourceBackedAnswerSession.workspaceIdFor(
        FileSystemService.instance.dataRoot,
      ),
      validator: SourceBackedAnswerValidator(
        userId: 'account_a',
        allowedFactIds: {factId},
      ),
    );
    expect(restored, isFalse);
  });

  test('legacy unowned snapshots are rejected', () async {
    await UserStorage.saveSourceBackedLastAnswer(
      'account_a',
      jsonEncode({
        'answer': answer.toJson(),
        'allowed_fact_ids': [factId],
      }),
    );
    final restored = await SourceBackedAnswerSession().restoreOwned(
      userId: 'account_a',
      workspaceId: SourceBackedAnswerSession.workspaceIdFor(
        FileSystemService.instance.dataRoot,
      ),
      validator: SourceBackedAnswerValidator(
        userId: 'account_a',
        allowedFactIds: {factId},
      ),
    );
    expect(restored, isFalse);
  });

  test('corrupt snapshots are rejected', () async {
    await UserStorage.saveSourceBackedLastAnswer('account_a', '{not-json');
    final restored = await SourceBackedAnswerSession().restoreOwned(
      userId: 'account_a',
      workspaceId: SourceBackedAnswerSession.workspaceIdFor(
        FileSystemService.instance.dataRoot,
      ),
      validator: SourceBackedAnswerValidator(
        userId: 'account_a',
        allowedFactIds: {factId},
      ),
    );
    expect(restored, isFalse);
  });

  test('a fresh turn supersedes a pending restore', () async {
    final workspaceId = SourceBackedAnswerSession.workspaceIdFor(
      FileSystemService.instance.dataRoot,
    );
    await saveFor('account_a', workspaceId);
    final session = SourceBackedAnswerSession();
    final started = session.generation;
    session.begin();
    expect(
      await session.restoreJson(
        raw: (await UserStorage.getSourceBackedLastAnswer('account_a'))!,
        validator: SourceBackedAnswerValidator(
          userId: 'account_a',
          allowedFactIds: {factId},
        ),
        expectedUserId: 'account_a',
        expectedWorkspaceId: workspaceId,
        generation: started,
      ),
      isFalse,
    );
    expect(session.answer, isNull);
  });

  test('cancelled restore does not apply a late snapshot', () async {
    final workspaceId = SourceBackedAnswerSession.workspaceIdFor(
      FileSystemService.instance.dataRoot,
    );
    await saveFor('account_a', workspaceId);
    final session = SourceBackedAnswerSession();
    session.cancel();
    expect(
      await session.restoreOwned(
        userId: 'account_a',
        workspaceId: workspaceId,
        validator: SourceBackedAnswerValidator(
          userId: 'account_a',
          allowedFactIds: {factId},
        ),
      ),
      isFalse,
    );
  });

  test('owned snapshot omits the raw workspace path', () async {
    final workspaceId = SourceBackedAnswerSession.workspaceIdFor(
      FileSystemService.instance.dataRoot,
    );
    await saveFor('account_a', workspaceId);
    final raw = await UserStorage.getSourceBackedLastAnswer('account_a');
    expect(raw, isNotNull);
    expect(raw, isNot(contains(tempDir.path)));
    expect(raw, contains(workspaceId));
  });

  test('deleted source is dropped on restore', () async {
    final workspaceId = SourceBackedAnswerSession.workspaceIdFor(
      FileSystemService.instance.dataRoot,
    );
    await saveFor('account_a', workspaceId);
    await FileSystemService.instance.safeWriteCardFile(
      'account_a',
      factId,
      const CardData(
        factId: factId,
        timestamp: 1800000000,
        status: 'completed',
        tags: [],
        uiConfigs: [],
        fact: 'Atlas pilot moved to January 19.',
        deleted: true,
      ),
    );
    final session = SourceBackedAnswerSession();
    expect(
      await session.restoreOwned(
        userId: 'account_a',
        workspaceId: workspaceId,
        validator: SourceBackedAnswerValidator(
          userId: 'account_a',
          allowedFactIds: {factId},
        ),
      ),
      isTrue,
    );
    expect(session.sources, isEmpty);
  });
}
