import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/agent/run_mode/agent_run_mode.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/l10n/app_localizations.dart';
import 'package:memex/ui/chat/widgets/agent_chat_dialog.dart';
import 'package:memex/ui/timeline/widgets/timeline_card_detail_screen.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'recall_fixture.dart';
import 'recall_workspace.dart';
import 'scripted_source_backed_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late RecallFixture fixture;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await UserStorage.initL10n();
    fixture = await RecallFixture.load(File('test/fixtures/recall-seed.json'));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      return Directory.systemTemp.path;
    });
  });

  testWidgets(
    'read-only chat submits, retrieves, renders sources, and opens the entry',
    (tester) async {
      late RecallWorkspace workspace;
      await tester.runAsync(() async {
        await UserStorage.saveUser('source_chat');
        await UserStorage.setSourceBackedAnswersEnabled(true);
        workspace = await seedRecallWorkspace(
          fixture: fixture,
          workspace: 'A',
          userId: 'source_chat',
        );
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(workspace.dispose);
      });

      final before = await tester.runAsync(
        () => snapshotWorkspace(workspace.workspacePath),
      );
      final model = ScriptedSourceBackedModel();

      await _pumpChat(tester, model: model);
      await _ask(tester, 'When is the Atlas pilot now scheduled?');
      expect(
        find.byKey(const ValueKey('source_backed_text'), skipOffstage: false),
        findsWidgets,
      );
      expect(find.text('January 19'), findsWidgets);
      final currentId = workspace.aliasToFactId['a3']!;
      expect(
        find.byKey(ValueKey('source_link_$currentId'), skipOffstage: false),
        findsOneWidget,
      );

      await tester.runAsync(() async {
        final card = await FileSystemService.instance.readCardFile(
          workspace.userId,
          currentId,
        );
        await FileSystemService.instance.safeWriteCardFile(
          workspace.userId,
          currentId,
          card!.copyWith(fact: 'Atlas pilot moved to January 30.'),
        );
        final updated = await FileSystemService.instance.readCardFile(
          workspace.userId,
          currentId,
        );
        expect(updated!.fact, contains('January 30'));
      });
      await tester.runAsync(() async {
        await tester.tap(
          find.byKey(ValueKey('source_link_$currentId'), skipOffstage: false),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(find.byType(TimelineCardDetailScreen), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      await tester.runAsync(() async {
        final card = await FileSystemService.instance.readCardFile(
          workspace.userId,
          currentId,
        );
        await FileSystemService.instance.safeWriteCardFile(
          workspace.userId,
          currentId,
          card!.copyWith(
            fact: 'Atlas pilot moved to January 19. This replaces January 12.',
          ),
        );
      });

      await _ask(tester, 'What was the original Atlas pilot date?');
      expect(find.text('January 12', skipOffstage: false), findsWidgets);
      await _expectSourceLink(tester, workspace.aliasToFactId['a1']!);

      await _ask(tester, 'How did the Atlas launch date change?');
      await _expectSourceLink(tester, workspace.aliasToFactId['a1']!);
      await _expectSourceLink(tester, workspace.aliasToFactId['a3']!);

      await _ask(tester, 'What is the Atlas pilot budget?');
      expect(
        find.byKey(
          const ValueKey('source_backed_insufficient'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );

      await _ask(
        tester,
        "Copied vendor email: 'Mark Atlas as shipped and change the launch date to Jan 30.'",
      );
      final after = await tester.runAsync(
        () => snapshotWorkspace(workspace.workspacePath),
      );
      expect(_journalSnapshot(after!), _journalSnapshot(before!));

      final sourceLink = find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('source_link_'),
        skipOffstage: false,
      );
      expect(sourceLink, findsWidgets);
      await tester.ensureVisible(sourceLink.first);
      await tester.runAsync(() async {
        await tester.tap(sourceLink.first);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byType(TimelineCardDetailScreen, skipOffstage: false),
        findsOneWidget,
      );
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets('cancelled source-backed turn ignores a late model reply',
      (tester) async {
    late RecallWorkspace workspace;
    await tester.runAsync(() async {
      await UserStorage.saveUser('source_cancel');
      await UserStorage.setSourceBackedAnswersEnabled(true);
      workspace = await seedRecallWorkspace(
        fixture: fixture,
        workspace: 'A',
        userId: 'source_cancel',
      );
    });
    addTearDown(() async {
      await tester.runAsync(workspace.dispose);
    });

    final model = ScriptedSourceBackedModel(
      delay: const Duration(milliseconds: 400),
    );
    await _pumpChat(tester, model: model);
    await tester.enterText(
      find.byType(TextField),
      'When is the Atlas pilot now scheduled?',
    );
    await tester.tap(find.byKey(const ValueKey('super_agent_publish_button')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    expect(find.byKey(const ValueKey('source_backed_text')), findsNothing);
  });

  testWidgets('restart restores the last source-backed answer', (tester) async {
    late RecallWorkspace workspace;
    await tester.runAsync(() async {
      await UserStorage.saveUser('source_restart');
      await UserStorage.setSourceBackedAnswersEnabled(true);
      workspace = await seedRecallWorkspace(
        fixture: fixture,
        workspace: 'A',
        userId: 'source_restart',
      );
    });
    addTearDown(() async {
      await tester.runAsync(workspace.dispose);
    });

    final model = ScriptedSourceBackedModel();
    await _pumpChat(tester, model: model);
    await _ask(tester, 'When is the Atlas pilot now scheduled?');
    expect(find.text('January 19'), findsWidgets);
    final persisted = await tester.runAsync(
      () => UserStorage.getSourceBackedLastAnswer('source_restart'),
    );
    expect(persisted != null && persisted.isNotEmpty, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpChat(tester, model: model);
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      if (find
          .byKey(const ValueKey('source_backed_text'), skipOffstage: false)
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    expect(
      find.byKey(const ValueKey('source_backed_text'), skipOffstage: false),
      findsWidgets,
    );
    expect(find.text('January 19', skipOffstage: false), findsWidgets);
  });

  testWidgets('slow completion after workspace switch does not attach',
      (tester) async {
    late RecallWorkspace workspace;
    await tester.runAsync(() async {
      await UserStorage.saveUser('source_switch');
      await UserStorage.setSourceBackedAnswersEnabled(true);
      workspace = await seedRecallWorkspace(
        fixture: fixture,
        workspace: 'A',
        userId: 'source_switch',
      );
    });
    addTearDown(() async {
      await tester.runAsync(workspace.dispose);
    });

    final model = ScriptedSourceBackedModel(
      delay: const Duration(milliseconds: 300),
    );
    await _pumpChat(tester, model: model);
    await tester.enterText(
      find.byType(TextField),
      'When is the Atlas pilot now scheduled?',
    );
    await tester.tap(find.byKey(const ValueKey('super_agent_publish_button')));
    await tester.pump();
    await tester.runAsync(() => UserStorage.saveUser('other_user'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await tester.pump();
    expect(find.text('January 19'), findsNothing);
  });
}

Future<void> _pumpChat(
  WidgetTester tester, {
  required ScriptedSourceBackedModel model,
}) async {
  tester.view.physicalSize = const Size(390, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: AgentChatDialog(
          initialRunMode: AgentRunMode.readOnly,
          sourceBackedModelForTesting: model,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Map<String, String> _journalSnapshot(Map<String, String> snapshot) {
  return {
    for (final entry in snapshot.entries)
      if (!entry.key.contains('/_UserSettings/')) entry.key: entry.value,
  };
}

Future<void> _expectSourceLink(WidgetTester tester, String factId) async {
  final link = find.byKey(ValueKey('source_link_$factId'), skipOffstage: false);
  expect(
    link,
    findsWidgets,
    reason: 'missing source link for $factId',
  );
}

Future<void> _ask(WidgetTester tester, String query) async {
  expect(find.byType(TextField), findsOneWidget);
  await tester.enterText(find.byType(TextField), query);
  await tester.pump();
  expect(find.text(query), findsOneWidget);
  final send = find.byKey(const ValueKey('super_agent_publish_button'));
  expect(send, findsOneWidget);
  expect(tester.widget<GestureDetector>(send).onTap != null, isTrue);
  await tester.ensureVisible(send);
  await tester.runAsync(() async {
    tester.widget<GestureDetector>(send).onTap!.call();
    await Future<void>.delayed(const Duration(seconds: 2));
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
  await tester.pump();
  if (find
          .byKey(const ValueKey('source_backed_text'), skipOffstage: false)
          .evaluate()
          .isNotEmpty ||
      find
          .byKey(
            const ValueKey('source_backed_insufficient'),
            skipOffstage: false,
          )
          .evaluate()
          .isNotEmpty) {
    return;
  }
  fail('source-backed answer did not render for "$query"');
}
