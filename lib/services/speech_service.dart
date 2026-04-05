import 'dart:async' show unawaited;

import 'package:flutter_tts/flutter_tts.dart';

/// Text-to-speech for reading tasks aloud (optionally after Gemini polishes wording).
class SpeechService {
  SpeechService() {
    _tts = FlutterTts();
    unawaited(_configure());
  }

  late final FlutterTts _tts;

  Future<void> _configure() async {
    await _tts.setLanguage('en-US');
    await _tts.setSpeechRate(0.45);
    await _tts.setVolume(1);
    await _tts.setPitch(1);
  }

  Future<void> speak(String text) async {
    if (text.trim().isEmpty) {
      return;
    }
    await _tts.stop();
    await _tts.speak(text);
  }

  Future<void> stop() async {
    await _tts.stop();
  }
}
