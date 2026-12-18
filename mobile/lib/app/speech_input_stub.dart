import 'speech_input.dart';

/// Web: no on-phone speech models.
SpeechBackend createSpeechBackend() => const UnsupportedSpeechBackend();

class UnsupportedSpeechBackend implements SpeechBackend {
  const UnsupportedSpeechBackend();

  @override
  bool get supported => false;

  @override
  Future<bool> installed() async => false;

  @override
  Future<void> install(void Function(double progress) progress) async =>
      throw UnsupportedError('Speech to text is not available here.');

  @override
  Future<bool> startRecording() async => false;

  @override
  Future<String?> stopRecording() async => null;

  @override
  Future<void> cancelRecording() async {}

  @override
  Future<String> recognize(String path, String language) async => '';
}
