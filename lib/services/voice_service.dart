import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

class VoiceService {
  final SpeechToText _speech = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;

  bool get isListening => _speech.isListening;

  Future<bool> initialize() async {
    if (_initialized) return true;
    _initialized = await _speech.initialize();
    await _tts.setSpeechRate(0.48);
    await _tts.setVolume(1.0);
    return _initialized;
  }

  Future<bool> startListening(void Function(String text, bool isFinal) onResult) async {
    final ready = await initialize();
    if (!ready) return false;
    await _speech.listen(
      onResult: (result) => onResult(result.recognizedWords, result.finalResult),
      listenFor: const Duration(seconds: 50),
      pauseFor: const Duration(seconds: 4),
      partialResults: true,
      cancelOnError: true,
      listenMode: ListenMode.dictation,
    );
    return true;
  }

  Future<void> stopListening() => _speech.stop();
  Future<void> cancelListening() => _speech.cancel();
  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    await initialize();
    await _tts.stop();
    await _tts.speak(text);
  }

  Future<void> stopSpeaking() => _tts.stop();
  Future<void> dispose() async {
    await _speech.cancel();
    await _tts.stop();
  }
}
