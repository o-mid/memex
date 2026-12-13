import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/speech_transcription_service.dart';
import 'package:memex/domain/models/vocal_tone.dart';
import 'package:memex/ui/main_screen/quick_recording_transcript.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = SpeechTranscriptionService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'use_local_speech_to_text': true,
      'analyze_vocal_tone': false,
    });
    service.debugLocalRecognition = null;
    await UserStorage.initL10n();
    await UserStorage.setUseLocalSpeechToText(true);
    await UserStorage.setAnalyzeVocalTone(false);
  });

  tearDown(() {
    service.debugLocalRecognition = null;
  });

  test('the same sentence stays plain until vocal tone is on', () async {
    const spoken = 'I went to the garage today.';
    service.debugLocalRecognition = (_) =>
        const LocalRecognition(text: spoken, emotion: 'ANGRY');

    final off = await _record(existingText: '');
    expect(await UserStorage.getAnalyzeVocalTone(), isFalse);
    expect(off.text, spoken);

    await UserStorage.setAnalyzeVocalTone(true);
    expect(await UserStorage.getAnalyzeVocalTone(), isTrue);
    final angry = await _record(existingText: '');
    final angryLine = UserStorage.l10n.vocalToneLine(
      UserStorage.l10n.vocalToneMoodAngry,
      UserStorage.l10n.vocalToneEnergyHigh,
    );
    expect(angry.text, '$spoken\n\n$angryLine');

    service.debugLocalRecognition = (_) =>
        const LocalRecognition(text: spoken, emotion: 'NEUTRAL');
    final calm = await _record(existingText: '');
    final calmLine = UserStorage.l10n.vocalToneLine(
      UserStorage.l10n.vocalToneMoodCalm,
      UserStorage.l10n.vocalToneEnergySteady,
    );
    expect(calm.text, '$spoken\n\n$calmLine');
    expect(calm.text, isNot(angry.text));
  });

  test(
    'a missing tone tag keeps the transcript when the model cannot answer',
    () async {
      await UserStorage.setAnalyzeVocalTone(true);
      const spoken = 'I went to the garage today.';
      service.debugLocalRecognition = (_) =>
          const LocalRecognition(text: spoken);

      final result = await _record(existingText: 'live preview');

      expect(result.text, spoken);
      expect(result.error, isNull);
    },
  );
}

Future<QuickRecordingFinalizeResult> _record({required String existingText}) {
  return finalizeQuickRecordingTranscript(
    pcmBytes: _pcmForSamples(const [0.2, -0.2, 0.1]),
    existingText: existingText,
    transcribeSamples: SpeechTranscriptionService.instance.transcribeSamples,
  );
}

List<int> _pcmForSamples(List<double> samples) {
  final pcm = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    final scaled = (samples[i] * 32767).round().clamp(-32768, 32767);
    pcm.setInt16(i * 2, scaled, Endian.little);
  }
  return pcm.buffer.asUint8List();
}
