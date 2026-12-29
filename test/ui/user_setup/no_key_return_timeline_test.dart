import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/config/app_flavor.dart';
import 'package:memex/config/dependencies.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/l10n/app_localizations.dart';
import 'package:memex/main.dart' show RootShell;
import 'package:memex/ui/timeline/widgets/timeline_screen.dart';
import 'package:memex/ui/user_setup/widgets/no_key_activation_page.dart';
import 'package:memex/ui/user_setup/widgets/user_setup_screen.dart';
import 'package:memex/data/services/local_asset_server.dart';
import 'package:memex/data/services/local_task_executor.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:share_handler_platform_interface/share_handler_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/bundled_test_fonts.dart';
import '../../helpers/workspace_test_paths.dart';

Future<void> waitFor(WidgetTester tester, Finder target) async {
  final elapsed = Stopwatch()..start();
  while (target.evaluate().isEmpty &&
      elapsed.elapsed < const Duration(seconds: 30)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(target, findsWidgets);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadBundledTestFonts);

  late Directory root;
  late PathProviderPlatform previousPaths;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('memex-nokey-timeline');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = WorkspaceTestPaths(root.path);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (_) async => 0,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.llfbandit.record/messages'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.shoutsocial.share_handler/messages'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.shoutsocial.share_handler/sharedMediaStream'),
      (_) async => null,
    );
    for (final name in [
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers.global/events',
      'xyz.luan/audioplayers',
    ]) {
      messenger.setMockMethodCallHandler(
          MethodChannel(name), (_) async => null);
    }
    ShareHandlerPlatform.instance = _FakeShareHandler();
    AppFlavor.init('global');
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await UserStorage.initL10n();
    await UserStorage.setNoKeyActivationEnabled(true);
  });

  tearDown(() async {
    await LocalTaskExecutor.instance.stop();
    await LocalAssetServer.stopServer();
    PathProviderPlatform.instance = previousPaths;
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  testWidgets('no-key continue returns to the timeline with the saved note',
      (tester) async {
    const note = 'Atlas pilot moved to January 19.';
    await tester.pumpWidget(
      MultiProvider(
        providers: dependencyProviders,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RootShell(),
        ),
      ),
    );
    await waitFor(tester, find.byType(UserSetupScreen));
    await tester.enterText(find.byType(TextFormField), 'nokey-timeline');
    await tester.tap(find.text(UserStorage.l10n.startUsing));
    await waitFor(tester, find.byType(NoKeyActivationPage));

    await tester.enterText(
      find.byKey(const ValueKey('no_key_note_field')),
      note,
    );
    final saveButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey('no_key_save_find')),
    );
    await tester.runAsync(() async {
      saveButton.onPressed!.call();
    });
    await waitFor(tester, find.byKey(const ValueKey('no_key_found')));
    await tester.tap(find.byKey(const ValueKey('no_key_continue')));
    await waitFor(tester, find.byType(TimelineScreen));
    expect(find.text(note), findsWidgets);

    final card = await tester.runAsync(
      () => FileSystemService.instance.readCardFile(
        'nokey-timeline',
        '2027/01/08.md#ts_99',
      ),
    );
    expect(card?.fact, note);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.runAsync(() async {
      await LocalTaskExecutor.instance.stop();
      await LocalAssetServer.stopServer();
    });
    await tester.pump(Duration.zero);
  });
}

class _FakeShareHandler extends ShareHandlerPlatform {
  @override
  Future<SharedMedia?> getInitialSharedMedia() async => null;

  @override
  Stream<SharedMedia> get sharedMediaStream => const Stream.empty();

  @override
  Future<void> resetInitialSharedMedia() async {}
}
