import 'dart:typed_data';

import '../../app/speech_input.dart';
import 'api_client.dart';

/// ElevenLabs, reached through the BizAble server (the key stays there). Any failure is an
/// exception, and [SpeechInput] then uses the phone's own models and voice.
class ServerSpeech implements OnlineSpeech {
  ServerSpeech(this.api);

  final ApiClient api;

  @override
  Future<bool> available() async {
    try {
      final data = await api.get('/speech/status');
      return data is Map && data['online'] == true;
    } on ApiException {
      return false;
    }
  }

  @override
  Future<String> transcribe(Uint8List wav, String language, {List<String> words = const []}) async {
    final data = await api.upload(
      '/speech/transcribe',
      bytes: wav,
      field: 'audio',
      filename: 'speech.wav',
      fields: {
        'language': language,
        // Either language, whatever the app is set to.
        'detect': 'auto',
        if (words.isNotEmpty) 'keyterms': words.take(60).join('\n'),
      },
      timeout: const Duration(seconds: 12),
    );
    return '${(data as Map)['text'] ?? ''}';
  }

  @override
  Future<Uint8List> speak(String text) =>
      api.postForBytes('/speech/speak', {'text': text}, timeout: const Duration(seconds: 10));
}
