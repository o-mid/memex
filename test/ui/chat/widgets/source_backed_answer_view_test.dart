import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/domain/models/source_backed_answer.dart';
import 'package:memex/ui/chat/widgets/source_backed_answer_view.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await UserStorage.initL10n();
  });

  testWidgets('shows dated source link and insufficient evidence', (tester) async {
    const source = ResolvedSource(
      factId: '2027/01/04.md#ts_1',
      fact: 'Atlas pilot moved to January 19.',
      timestamp: 1798804800,
      revision: '1',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourceBackedAnswerView(
            answer: const SourceBackedAnswer(
              text: 'January 19',
              claims: [
                SourceClaim(text: 'January 19', supportIds: ['2027/01/04.md#ts_1']),
              ],
              insufficientEvidence: false,
            ),
            sources: const [source],
            onOpenSource: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('January 19'), findsOneWidget);
    expect(find.byKey(const ValueKey('source_link_2027/01/04.md#ts_1')), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourceBackedAnswerView(
            answer: const SourceBackedAnswer(
              text: '',
              claims: [],
              insufficientEvidence: true,
            ),
            sources: const [],
            onOpenSource: (_) {},
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('source_backed_insufficient')), findsOneWidget);
  });

  testWidgets('RTL layout keeps the source button reachable', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SourceBackedAnswerView(
              answer: const SourceBackedAnswer(
                text: '۱۹ ژانویه',
                claims: [
                  SourceClaim(
                    text: '۱۹ ژانویه',
                    supportIds: ['2027/01/04.md#ts_1'],
                  ),
                ],
                insufficientEvidence: false,
              ),
              sources: const [
                ResolvedSource(
                  factId: '2027/01/04.md#ts_1',
                  fact: 'Atlas',
                  timestamp: 1798804800,
                  revision: '1',
                ),
              ],
              onOpenSource: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('source_link_2027/01/04.md#ts_1')), findsOneWidget);
  });
}
