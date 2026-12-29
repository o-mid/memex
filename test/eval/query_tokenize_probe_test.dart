import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/search/query_matcher.dart';

void main() {
  test('probe FTS query tokens for Persian and mixed Atlas questions', () async {
    const persian =
        'چه کسی اندروید Atlas را تست می‌کند؟';
    const english = 'When is the Atlas pilot now scheduled?';
    final persianQuery = await QueryMatcher.tokenizeForFtsQuery(persian);
    final englishQuery = await QueryMatcher.tokenizeForFtsQuery(english);
    // Printed so the ranking experiment can record the actual tokens.
    // ignore: avoid_print
    print('persian_fts=$persianQuery');
    // ignore: avoid_print
    print('english_fts=$englishQuery');
    expect(persianQuery, isNotNull);
    expect(englishQuery, isNotNull);
  });
}
