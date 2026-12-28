import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/source_backed_qa_runner.dart';

void main() {
  test('keyword comes from the question, not a short stop word', () {
    expect(
      SourceBackedQaRunner.keywordFromQuery(
        'When is the Atlas pilot now scheduled?',
      ),
      'Atlas',
    );
  });

  test('plain model text stays untrusted and carries no source IDs', () {
    final parsed = SourceBackedQaRunner.parseModelOutput(
      'January 19 from /tmp/secret.md',
    );
    expect(parsed.claims, isEmpty);
    expect(parsed.text, contains('January 19'));
  });

  test('malformed JSON does not become a structured claim', () {
    final parsed = SourceBackedQaRunner.parseModelOutput('{not json');
    expect(parsed.claims, isEmpty);
  });

  test('older payload without schema still reads claims', () {
    final parsed = SourceBackedQaRunner.parseModelOutput(
      '{"text":"January 19","claims":[{"text":"January 19","support_ids":["2027/01/04.md#ts_1"]}]}',
    );
    expect(parsed.schema, 'legacy');
    expect(parsed.claims.single.supportIds, ['2027/01/04.md#ts_1']);
  });
}
