import 'package:flutter/material.dart';
import 'package:memex/data/services/file_system_service.dart';
import 'package:memex/data/services/search_service.dart';
import 'package:memex/domain/models/card_model.dart';
import 'package:memex/ui/settings/widgets/ai_service_setup_page.dart';
import 'package:memex/utils/user_storage.dart';

/// Default-off first-run path: save and find a local note before model setup.
class NoKeyActivationPage extends StatefulWidget {
  const NoKeyActivationPage({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<NoKeyActivationPage> createState() => _NoKeyActivationPageState();
}

class _NoKeyActivationPageState extends State<NoKeyActivationPage> {
  final _controller = TextEditingController();
  String? _savedFactId;
  String? _foundText;
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _saveAndFind() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      await _saveAndFindBody(text);
    } catch (_) {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveAndFindBody(String text) async {
    final userId = await UserStorage.getUserId();
    if (userId == null) {
      setState(() => _saving = false);
      return;
    }
    final factId = _savedFactId ?? '2027/01/08.md#ts_99';
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final fs = FileSystemService.instance;
    await fs.ensureDirectory(fs.getCardsPath(userId));
    await fs.safeWriteCardFile(
      userId,
      factId,
      CardData(
        factId: factId,
        timestamp: now,
        createdAt: now,
        status: 'completed',
        tags: const [],
        uiConfigs: [
          UiConfig(templateId: 'classic_card', data: {'content': text}),
        ],
        title: text,
        fact: text,
      ),
    );
    await SearchService.instance.rebuildCardFtsIndex(userId);
    final hits = await SearchService.instance.searchCards(text, limit: 5);
    final saved = await FileSystemService.instance.readCardFile(userId, factId);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _savedFactId = factId;
      _foundText = hits.isNotEmpty
          ? text
          : (saved?.factId == factId ? saved?.fact : null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = UserStorage.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.noKeyLocalSearchTitle)),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.noKeyLocalSearchBody),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('no_key_note_field'),
              controller: _controller,
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('no_key_save_find'),
              onPressed: _saving ? null : _saveAndFind,
              child: Text(l10n.noKeyTryLocalFirst),
            ),
            if (_foundText != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_foundText!, key: const ValueKey('no_key_found')),
              ),
            const Spacer(),
            Text(l10n.noKeyAiOptional),
            TextButton(
              key: const ValueKey('no_key_open_model_setup'),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => AiServiceSetupPage(
                      onboardingMode: true,
                      onComplete: () => Navigator.of(context).pop(),
                    ),
                  ),
                );
              },
              child: Text(l10n.skipForNow),
            ),
            FilledButton(
              key: const ValueKey('no_key_continue'),
              onPressed: widget.onFinished,
              child: Text(l10n.noKeyTryLocalFirst),
            ),
          ],
        ),
      ),
    );
  }
}
