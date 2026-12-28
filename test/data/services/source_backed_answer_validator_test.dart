import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/data/services/source_backed_answer_validator.dart';
import 'package:memex/domain/models/card_model.dart';
import 'package:memex/domain/models/source_backed_answer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  const userId = 'source_user';
  const factId = '2027/01/04.md#ts_1';

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('memex_source_backed_');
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
        fact: 'Atlas pilot moved to January 19. This replaces January 12.',
      ),
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('legacy payload without schema still parses', () {
    final answer = SourceBackedAnswer.fromJson({
      'answer': 'January 19',
      'claims': [
        {
          'text': 'January 19',
          'source_ids': [factId],
        },
      ],
    });
    expect(answer.schema, 'legacy');
    expect(answer.claims.single.supportIds, [factId]);
  });

  test('malformed claims are ignored', () {
    final answer = SourceBackedAnswer.fromJson({
      'text': 'January 19',
      'claims': ['nope', 3],
    });
    expect(answer.claims, isEmpty);
  });

  test('IDs outside this request are dropped', () async {
    final validator = SourceBackedAnswerValidator(
      userId: userId,
      allowedFactIds: {factId},
    );
    final resolved = await validator.resolve(
      SourceBackedAnswer.fromJson({
        'text': 'January 19',
        'claims': [
          {
            'text': 'January 19',
            'support_ids': [factId, '2027/01/07.md#ts_1', '../etc/passwd'],
          },
        ],
      }),
    );
    expect(resolved.map((source) => source.factId), [factId]);
  });

  test('tap fails after the source text changes', () async {
    final validator = SourceBackedAnswerValidator(
      userId: userId,
      allowedFactIds: {factId},
    );
    final resolved = await validator.resolve(
      SourceBackedAnswer.fromJson({
        'text': 'January 19',
        'claims': [
          {
            'text': 'January 19',
            'support_ids': [factId],
          },
        ],
      }),
    );
    await FileSystemService.instance.safeWriteCardFile(
      userId,
      factId,
      const CardData(
        factId: factId,
        timestamp: 1800000000,
        status: 'completed',
        tags: [],
        uiConfigs: [],
        fact: 'Atlas pilot moved to January 30.',
      ),
    );
    final tap = await validator.validateTap(
      factId: factId,
      expectedRevision: resolved.single.revision,
      expectedUserId: userId,
    );
    expect(tap.status, SourceTapStatus.revised);
  });

  test('tap fails after the workspace user changes', () async {
    final validator = SourceBackedAnswerValidator(
      userId: userId,
      allowedFactIds: {factId},
    );
    final resolved = await validator.resolve(
      SourceBackedAnswer.fromJson({
        'text': 'January 19',
        'claims': [
          {
            'text': 'January 19',
            'support_ids': [factId],
          },
        ],
      }),
    );
    final tap = await validator.validateTap(
      factId: factId,
      expectedRevision: resolved.single.revision,
      expectedUserId: 'other_user',
    );
    expect(tap.status, SourceTapStatus.workspaceChanged);
  });

  test('tap fails after the source card is deleted', () async {
    final validator = SourceBackedAnswerValidator(
      userId: userId,
      allowedFactIds: {factId},
    );
    final resolved = await validator.resolve(
      SourceBackedAnswer.fromJson({
        'text': 'January 19',
        'claims': [
          {
            'text': 'January 19',
            'support_ids': [factId],
          },
        ],
      }),
    );
    await FileSystemService.instance.deleteCard(userId, factId);
    final tap = await validator.validateTap(
      factId: factId,
      expectedRevision: resolved.single.revision,
      expectedUserId: userId,
    );
    expect(tap.status, SourceTapStatus.missing);
  });
}
