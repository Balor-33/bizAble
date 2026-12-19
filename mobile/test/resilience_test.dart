// When things fail on a phone: no signal, a server that is down, a Keystore that can't be
// read, speech models that won't set up or crash, a microphone that won't start, the form
// model missing. The app must keep going: say what happened, keep what was filled in, and
// never stop on an error.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:biz_able_mobile/app/app_state.dart';
import 'package:biz_able_mobile/app/biz_able_app.dart';
import 'package:biz_able_mobile/app/speech_input.dart';
import 'package:biz_able_mobile/app/voice_session.dart';
import 'package:biz_able_mobile/data/api/api_client.dart';
import 'package:biz_able_mobile/data/api/backend.dart';
import 'package:biz_able_mobile/data/api/token_store.dart';
import 'package:biz_able_mobile/data/demo_business_repository.dart';
import 'package:biz_able_mobile/domain/business_metrics.dart';
import 'package:biz_able_mobile/domain/product.dart';
import 'package:biz_able_mobile/features/assistant/speech_bridge.dart';
import 'package:biz_able_mobile/features/invoices/form_tagger.dart';
import 'package:biz_able_mobile/features/invoices/invoices_screen.dart' show SellScreen;
import 'package:biz_able_mobile/features/voice/voice_form.dart';
import 'package:biz_able_mobile/l10n/l10n.dart';

import 'api_test.dart' show FakeApi;

/// The phone's microphone and speech models, failing where told to.
class FailingSpeech implements SpeechBackend {
  FailingSpeech({
    this.words = const [],
    this.installFails = false,
    this.micThrows = false,
    this.levelsFail = false,
    this.recognizeThrows = false,
  });

  final List<String> words;
  final bool installFails, micThrows, levelsFail, recognizeThrows;
  var _next = 0;
  var recognized = 0;

  @override
  bool get supported => true;

  @override
  Future<bool> installed() async => false;

  @override
  Future<void> install(void Function(double progress) progress) async {
    if (installFails) throw const FileSystemExceptionLike('No space left on device');
    progress(1);
  }

  @override
  Future<bool> startRecording() async {
    if (micThrows) throw PlatformException(code: 'record', message: 'AudioRecord failed to start');
    return true;
  }

  @override
  Future<String?> stopRecording() async => 'fake.wav';

  @override
  Future<void> cancelRecording() async {}

  @override
  Stream<double> levels() => levelsFail ? Stream.error(PlatformException(code: 'amplitude')) : const Stream.empty();

  @override
  Future<Uint8List?> read(String path) async => Uint8List(4);

  @override
  Future<void> discard(String path) async {}

  @override
  Future<String> recognize(String path, String language, {bool detect = false}) async {
    recognized++;
    if (recognizeThrows) throw PlatformException(code: 'sherpa', message: 'model failed to load');
    return _next < words.length ? words[_next++] : '';
  }

  @override
  Future<String?> keepAudio(Uint8List audio) async => null;
}

class FileSystemExceptionLike implements Exception {
  const FileSystemExceptionLike(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The Keystore after a backup was restored on another phone: nothing it holds can be read.
class _UnreadableStorage extends FlutterSecureStorage {
  const _UnreadableStorage();

  static PlatformException get _bad =>
      PlatformException(code: 'Exception', message: 'javax.crypto.BadPaddingException: BAD_DECRYPT');

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw _bad;

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      throw _bad;
}

/// ElevenLabs through the server, with no signal.
class OfflineVoice implements OnlineSpeech {
  var tried = 0;

  @override
  Future<bool> available() async => true;

  @override
  Future<String> transcribe(Uint8List wav, String language, {List<String> words = const []}) async {
    tried++;
    throw ApiException(0, 'offline', 'No internet connection.');
  }

  @override
  Future<Uint8List> speak(String text) async {
    tried++;
    throw ApiException(0, 'offline', 'No internet connection.');
  }
}

/// Answers by voice for the engine, from a list.
class ScriptedTalk implements VoiceTalk {
  ScriptedTalk(List<String> answers) : _answers = [...answers];
  final List<String> _answers;
  final said = <String>[];

  @override
  VoiceProblem? problem;

  @override
  Future<Heard?> ask(String question) async {
    said.add(question);
    if (_answers.isEmpty) return null;
    final a = _answers.removeAt(0);
    return Heard(a, toBizAbleCommand(a));
  }

  @override
  Future<void> say(String text) async => said.add(text);

  @override
  String explainProblem(VoiceProblem p) => 'problem';
}

/// One field, and a save that fails as told.
class _NoteForm extends VoiceForm {
  _NoteForm(this._save);
  final Future<bool> Function() _save;
  String? note;

  @override
  List<VoiceField> fields() => [
        VoiceField(
          id: 'note',
          kind: FieldKind.text,
          label: 'Note',
          question: 'Any note?',
          value: () => note,
          apply: (a) {
            note = a.text;
            return null;
          },
        ),
      ];

  @override
  Future<bool> save() => _save();
}

void main() {
  final now = DateTime(2026, 12, 14, 15);
  const products = [
    Product(id: 'p-purse', name: 'Woven coin purse', price: 550, costPrice: 300, stock: 40, visual: ProductVisual.bag),
  ];
  final reader = FieldReader(products: products, metrics: BusinessMetrics(const [], now: now));

  Future<AppState> pumpSell(WidgetTester tester, SpeechInput speech) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    // The phone's voice: says anything at once.
    const voice = MethodChannel('bizable/speech');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(voice, (call) async {
      if (call.method == 'speak' || call.method == 'play') {
        scheduleMicrotask(() => messenger.handlePlatformMessage(
            voice.name, voice.codec.encodeMethodCall(const MethodCall('done')), (_) {}));
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(voice, null));
    final appState = AppState(
      repository: DemoBusinessRepository(now: now),
      onboarded: true,
      clock: () => now,
      speechInput: speech,
    );
    await tester.pumpWidget(BizAbleApp(appState: appState));
    await tester.pumpAndSettle();
    await speech.prepare();
    tester.state<NavigatorState>(find.byType(Navigator).first).push(
      MaterialPageRoute<void>(builder: (_) => SellScreen(appState: appState)),
    );
    await tester.pumpAndSettle();
    return appState;
  }

  /// Starts filling by voice and taps Done for each question, up to [most] times.
  Future<void> fillByVoice(WidgetTester tester, {int most = 8}) async {
    await tester.tap(find.text(tr('Fill by voice')));
    for (var i = 0; i < most; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      final done = find.text(tr('Done'));
      if (done.evaluate().isEmpty) break;
      await tester.tap(done.last);
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  group('Opening the app', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    testWidgets('a Keystore that cannot be read opens signed out, not a spinner that never ends', (tester) async {
      // As on a phone restored from a backup: everything stored fails to decrypt.
      final fake = FakeApi();
      final appState = AppState(
        backend: Backend.connect(baseUrl: 'http://api.test', client: fake.client, tokens: TokenStore(const _UnreadableStorage())),
      );
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(BizAbleApp(appState: appState));
      await appState.start();
      await tester.pumpAndSettle();
      expect(appState.status, AppStatus.ready);
      expect(appState.user, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no signal and nothing saved: try again, and it opens once the signal is back', (tester) async {
      final fake = FakeApi()
        ..offline = true
        ..business = {
          'id': 'b1',
          'name': 'Himal Momo',
          'ownerName': 'Pemba Sherpa',
          'location': 'Kathmandu',
          'currency': 'NPR',
          'timezone': 'Asia/Kathmandu',
          'isSample': false,
        };
      FlutterSecureStorage.setMockInitialValues({'access_token': fake.validToken, 'refresh_token': 'refresh-old'});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final appState = AppState(backend: Backend.connect(baseUrl: 'http://api.test', client: fake.client));
      await tester.pumpWidget(BizAbleApp(appState: appState));
      await appState.start();
      await tester.pumpAndSettle();
      expect(appState.status, AppStatus.failed);
      expect(appState.startError, isNotEmpty);
      expect(tester.takeException(), isNull);

      fake.offline = false;
      await appState.start();
      await tester.pumpAndSettle();
      expect(appState.status, AppStatus.ready);
      expect(appState.business.name, 'Himal Momo');
    });

    testWidgets('a server that answers with nonsense is an error message, not a crash', (tester) async {
      FlutterSecureStorage.setMockInitialValues({'access_token': 'a', 'refresh_token': 'r'});
      final garbled = MockClient((_) async => http.Response('<html>502 Bad Gateway</html>', 502));
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final appState = AppState(backend: Backend.connect(baseUrl: 'http://api.test', client: garbled));
      await tester.pumpWidget(BizAbleApp(appState: appState));
      await appState.start();
      await tester.pumpAndSettle();
      expect(appState.status, isNot(AppStatus.starting));
      expect(tester.takeException(), isNull);
    });
  });

  group('Filling a form when something fails', () {
    testWidgets('the speech models fail to set up: it says so, and the form can be filled by hand', (tester) async {
      final speech = SpeechInput(backend: FailingSpeech(installFails: true));
      await pumpSell(tester, speech);
      expect(speech.setup, SpeechSetup.failed);
      if (find.text(tr('Fill by voice')).evaluate().isNotEmpty) await fillByVoice(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(SellScreen), findsOneWidget);
      expect(find.byType(TextFormField), findsWidgets);
    });

    testWidgets('the microphone will not start: told, and the form stays', (tester) async {
      final speech = SpeechInput(backend: FailingSpeech(micThrows: true));
      await pumpSell(tester, speech);
      await fillByVoice(tester);
      expect(tester.takeException(), isNull);
      expect(find.text(tr('Fill by voice')), findsOneWidget, reason: 'the conversation ended');
      expect(find.textContaining(tr('Fill in the rest on screen.')), findsWidgets);
    });

    testWidgets('the phone’s speech model crashes while reading: told, and the form stays', (tester) async {
      final backend = FailingSpeech(recognizeThrows: true);
      final speech = SpeechInput(backend: backend);
      await pumpSell(tester, speech);
      await fillByVoice(tester);
      expect(tester.takeException(), isNull);
      expect(backend.recognized, greaterThan(0));
      expect(find.text(tr('Fill by voice')), findsOneWidget);
    });

    testWidgets('loudness cannot be measured: it waits for Done and still hears', (tester) async {
      final speech = SpeechInput(backend: FailingSpeech(levelsFail: true, words: ['दुई वटा बटुवा', 'stop']));
      await pumpSell(tester, speech);
      await fillByVoice(tester);
      expect(tester.takeException(), isNull);
      final fields = tester.widgetList<EditableText>(find.byType(EditableText)).map((e) => e.controller.text);
      expect(fields, contains('2'));
    });

    testWidgets('online voice without signal: the phone’s models hear it instead', (tester) async {
      final backend = FailingSpeech(words: ['दुई वटा बटुवा', 'stop']);
      final speech = SpeechInput(backend: backend);
      final online = OfflineVoice();
      final appState = await pumpSell(tester, speech);
      speech
        ..online = online
        ..allowOnline = () => true;
      await speech.checkOnline();
      expect(appState.speechInput.onlineOn, isTrue);
      await fillByVoice(tester);
      expect(tester.takeException(), isNull);
      expect(online.tried, greaterThan(0));
      expect(backend.recognized, greaterThan(0));
      final fields = tester.widgetList<EditableText>(find.byType(EditableText)).map((e) => e.controller.text);
      expect(fields, contains('2'));
    });
  });

  group('Saving by voice when it cannot be saved', () {
    test('no signal: the reason is said and what was said stays', () async {
      final form = _NoteForm(() async => throw ApiException(0, 'offline', 'No internet connection.'));
      final talk = ScriptedTalk(['wrong size', 'हो']);
      await WaterfallVoice(talk: talk, reader: reader, form: form, running: () => true).run();
      expect(form.note, 'Wrong size');
      expect(talk.said.last, contains('No internet connection.'));
      expect(talk.said.last, contains(tr('tap the button below to try again')));
    });

    test('any other error while saving is said, never thrown', () async {
      final form = _NoteForm(() async => throw StateError('boom'));
      final talk = ScriptedTalk(['wrong size', 'yes']);
      await WaterfallVoice(talk: talk, reader: reader, form: form, running: () => true).run();
      expect(talk.said.last, contains(tr('Something went wrong.')));
    });

    test('something to fix first (the save said no)', () async {
      final form = _NoteForm(() async => false);
      final talk = ScriptedTalk(['wrong size', 'yes']);
      await WaterfallVoice(talk: talk, reader: reader, form: form, running: () => true).run();
      expect(talk.said.last, tr('It isn’t saved yet. Check what is marked on screen, then tap the button below to save.'));
    });
  });

  group('The form model', () {
    test('a damaged model file is an error the app catches (it then uses the rules)', () {
      expect(() => FormTagger.fromBytes(ByteData(16)), throwsA(anything));
    });

    test('without the model, answers are still read by the rules', () {
      final kept = FormTagger.current;
      FormTagger.current = null;
      addTearDown(() => FormTagger.current = kept);
      FieldAnswer? read(FieldKind kind, String said) => reader.read(
          VoiceField(id: 'f', kind: kind, label: 'f', question: 'f', apply: (_) => null), Heard(said, toBizAbleCommand(said)));
      expect(read(FieldKind.product, 'बटुवा')?.product?.id, 'p-purse');
      expect(read(FieldKind.quantity, 'दुई वटा')?.number, 2);
      expect(read(FieldKind.money, 'पाँच सय पचास')?.number, 550);
      expect(read(FieldKind.phone, '९८४१२३४५६७')?.text, '9841234567');
      expect(read(FieldKind.more, 'छैन')?.yes, isFalse);
    });
  });
}
