import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:memex/data/services/speech_transcription_service.dart';
import 'package:memex/domain/models/local_speech.dart';
import 'package:memex/domain/models/vocal_tone.dart';
import 'package:memex/ui/main_screen/quick_recording_transcript.dart';
import 'package:memex/utils/user_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = SpeechTranscriptionService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'use_local_speech_to_text': true});
    service.debugLocalRecognition = null;
    await UserStorage.initL10n();
    await UserStorage.setUseLocalSpeechToText(true);
    await UserStorage.setAnalyzeVocalTone(false);
  });

  tearDown(() {
    service.debugLocalRecognition = null;
  });

  test('German on SenseVoice never reaches the recognizer', () async {
    await UserStorage.setLocalSpeechEngine(LocalSpeechEngines.senseVoice);
    await UserStorage.setLocalSpeechLanguage('de');
    expect(await UserStorage.getLocalSpeechLanguage(), 'de');
    expect(await service.supportsStreamingTranscription(), isFalse);

    var recognizerCalls = 0;
    service.debugLocalRecognition = (samples) {
      recognizerCalls += 1;
      return const LocalRecognition(text: 'I went to the garage today.');
    };

    final result = await _record(existingText: '');

    expect(recognizerCalls, 0);
    expect(result.text, isEmpty);
    expect(result.error, isA<UnsupportedLocalSpeechLanguage>());
    expect(
      quickRecordingFollowUp(result),
      QuickRecordingFollowUp.unsupportedLanguage,
    );
    expect(UserStorage.l10n.localSpeechLanguageUnsupported, isNotEmpty);
  });

  test('German on the multilingual model becomes the draft', () async {
    await UserStorage.setLocalSpeechEngine(LocalSpeechEngines.whisperTiny);
    await UserStorage.setLocalSpeechLanguage('de');

    service.debugLocalRecognition = (samples) {
      expect(samples, isNotEmpty);
      return const LocalRecognition(text: 'Ich war heute in der Garage.');
    };

    final result = await _record(existingText: 'live preview');
    final metadata = await service.transcribeSamplesWithMetadata(
      Float32List.fromList(const [0]),
    );

    expect(result.text, 'Ich war heute in der Garage.');
    expect(quickRecordingFollowUp(result), QuickRecordingFollowUp.openDraft);
    expect(metadata.model, 'whisper-tiny-local');
  });

  test('the same sentence stays plain until vocal tone is on', () async {
    await UserStorage.setLocalSpeechEngine(LocalSpeechEngines.senseVoice);
    await UserStorage.setLocalSpeechLanguage('en');
    const spoken = 'I went to the garage today.';
    service.debugLocalRecognition = (_) =>
        const LocalRecognition(text: spoken, emotion: 'ANGRY');

    final off = await _record(existingText: '');
    expect(off.text, spoken);
    expect(off.text.contains('Vocal tone'), isFalse);

    await UserStorage.setAnalyzeVocalTone(true);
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
