import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/config/app_flavor.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/db/app_database.dart';
import 'package:memex/ui/settings/widgets/ai_service_setup_page.dart';
import 'package:memex/ui/user_setup/widgets/no_key_activation_page.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;

  setUp(() async {
    AppFlavor.init('global');
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await UserStorage.initL10n();
    await UserStorage.saveUser('nokey');
    tempDir = await Directory.systemTemp.createTemp('memex_nokey_');
    await FileSystemService.init(tempDir.path);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    AppDatabase.setTestInstance(db);
    await db.searchDao.createFtsTables();
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('saves a local note and finds it without a model', (tester) async {
    var finished = false;
    await tester.pumpWidget(
      MaterialApp(
        home: NoKeyActivationPage(onFinished: () => finished = true),
      ),
    );
    expect(find.text(UserStorage.l10n.noKeyLocalSearchBody), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('no_key_note_field')),
      'Atlas pilot moved to January 19.',
    );
    expect(find.text('Atlas pilot moved to January 19.'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('no_key_save_find')));
    final saveButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey('no_key_save_find')),
    );
    await tester.runAsync(() async {
      saveButton.onPressed!.call();
    });
    await _waitForFound(tester);
    expect(find.byKey(const ValueKey('no_key_found')), findsOneWidget);

    final saveAgain = tester.widget<FilledButton>(
      find.byKey(const ValueKey('no_key_save_find')),
    );
    await tester.runAsync(() async {
      saveAgain.onPressed!.call();
    });
    await _waitForFound(tester);
    final card = await tester.runAsync(
      () => FileSystemService.instance.readCardFile(
        'nokey',
        '2027/01/08.md#ts_99',
      ),
    );
    expect(card?.fact, 'Atlas pilot moved to January 19.');

    await tester.tap(find.byKey(const ValueKey('no_key_continue')));
    expect(finished, isTrue);
  });

  testWidgets('backing out of model setup returns to the local-note page',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NoKeyActivationPage(onFinished: () {}),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('no_key_open_model_setup')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AiServiceSetupPage), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(NoKeyActivationPage), findsOneWidget);
    expect(find.byKey(const ValueKey('no_key_save_find')), findsOneWidget);
  });

  testWidgets('Chinese copy keeps the save control reachable', (tester) async {
    SharedPreferences.setMockInitialValues({'language': 'zh'});
    await UserStorage.initL10n();
    await tester.pumpWidget(
      MaterialApp(
        home: NoKeyActivationPage(onFinished: () {}),
      ),
    );
    expect(find.text(UserStorage.l10n.noKeyLocalSearchBody), findsOneWidget);
    expect(find.byKey(const ValueKey('no_key_save_find')), findsOneWidget);
    expect(find.text(UserStorage.l10n.noKeyAiOptional), findsOneWidget);
  });

  testWidgets('RTL layout keeps the save control reachable', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: NoKeyActivationPage(onFinished: () {}),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('no_key_save_find')), findsOneWidget);
    expect(find.text(UserStorage.l10n.noKeyLocalSearchBody), findsOneWidget);
  });
}

Future<void> _waitForFound(WidgetTester tester) async {
  for (var i = 0; i < 50; i++) {
    await tester.pump();
    if (find.byKey(const ValueKey('no_key_found')).evaluate().isNotEmpty) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
  }
  final userId = await tester.runAsync(UserStorage.getUserId);
  final card = await tester.runAsync(
    () => FileSystemService.instance.readCardFile(
      'nokey',
      '2027/01/08.md#ts_99',
    ),
  );
  fail('note was not shown; userId=$userId saved card fact=${card?.fact}');
}
