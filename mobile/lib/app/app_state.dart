import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/api/api_client.dart';
import '../data/api/auth_service.dart';
import '../data/api/backend.dart';
import '../data/business_repository.dart';
import '../domain/business_metrics.dart';
import '../domain/business_profile.dart';
import '../domain/business_transaction.dart';
import '../domain/invoice.dart';
import '../domain/product.dart';
import '../domain/transaction_draft.dart';
import 'speech.dart';

enum AppLanguage {
  english('English', 'Continue in English', 'en'),
  nepali('नेपाली', 'नेपालीमा जारी राख्नुहोस्', 'ne');

  const AppLanguage(this.label, this.hint, this.code);

  final String label;
  final String hint;
  final String code;
}

/// The design's accessibility presets. Contrast, voice and simplified can
/// be combined; Standard resets them and the text size.
enum Preset {
  standard('Standard', 'Reset presets and text size'),
  contrast('High Contrast', 'Stronger colors, borders, and focus cues'),
  voice('Voice Assisted', 'Read screen summaries and assistant replies aloud'),
  simple('Simplified', 'Focus on essential tasks; expand details as needed');

  const Preset(this.title, this.description);

  final String title;
  final String description;
}

enum MainTab { home, transactions, inventory, assistant, profile }

/// [AppStatus.starting] while a saved sign-in is checked at launch;
/// [AppStatus.failed] when the server could not be reached then.
enum AppStatus { starting, ready, failed }

class AppState extends ChangeNotifier {
  /// Without [backend] the app runs on [repository] alone (the demo data).
  AppState({
    BusinessRepository? repository,
    this.backend,
    SpeechController? speech,
    this._onboarded = false,
    DateTime Function()? clock,
  }) : assert(repository != null || backend != null),
       repository = repository ?? backend!.repository,
       speech = speech ?? SpeechController(),
       _clock = clock ?? DateTime.now,
       _status = backend == null ? AppStatus.ready : AppStatus.starting {
    backend?.api.onSignedOut = _signedOutByServer;
  }

  final BusinessRepository repository;
  final Backend? backend;
  final SpeechController speech;
  final DateTime Function() _clock;

  bool _onboarded;
  AppStatus _status;
  String? _startError;
  SignedInUser? _user;
  bool _needsBusiness = false;
  bool _busy = false;
  int _unread = 0;
  Timer? _prefsTimer;
  AppLanguage _language = AppLanguage.english;
  MainTab _tab = MainTab.home;

  bool _highContrast = false;
  bool _voice = false;
  bool _simple = false;
  bool _reduceMotion = false;
  int _textSize = 100;
  double _speechRate = 1.0;

  static const minTextSize = 100;
  static const maxTextSize = 150;

  // ---- Navigation & onboarding ----

  bool get onboarded => _onboarded;
  AppLanguage get language => _language;
  MainTab get tab => _tab;

  void completeOnboarding() {
    _onboarded = true;
    _tab = MainTab.home;
    notifyListeners();
    _savePreferences();
  }

  void setLanguage(AppLanguage language) {
    if (language == _language) return;
    _language = language;
    notifyListeners();
    _savePreferences();
  }

  void selectTab(MainTab tab) {
    if (tab == _tab) return;
    speech.stop();
    _tab = tab;
    notifyListeners();
  }

  // ---- Accessibility preferences ----

  bool get highContrast => _highContrast;
  bool get voice => _voice;
  bool get simple => _simple;
  bool get reduceMotion => _reduceMotion;
  int get textSize => _textSize;
  double get textScale => _textSize / 100;
  double get speechRate => _speechRate;

  /// The design switches grids to one column above 110% text.
  bool get largeText => _textSize > 110;

  bool isPresetSelected(Preset preset) => switch (preset) {
    Preset.standard =>
      !_highContrast && !_voice && !_simple && _textSize == minTextSize,
    Preset.contrast => _highContrast,
    Preset.voice => _voice,
    Preset.simple => _simple,
  };

  void selectPreset(Preset preset) {
    switch (preset) {
      case Preset.standard:
        speech.stop();
        _highContrast = false;
        _voice = false;
        _simple = false;
        _textSize = minTextSize;
      case Preset.contrast:
        _highContrast = !_highContrast;
      case Preset.voice:
        if (_voice) speech.stop();
        _voice = !_voice;
      case Preset.simple:
        _simple = !_simple;
    }
    notifyListeners();
    _savePreferences();
  }

  void setHighContrast(bool value) => _set(() => _highContrast = value);
  void setVoice(bool value) {
    if (!value) speech.stop();
    _set(() => _voice = value);
  }

  void setSimple(bool value) => _set(() => _simple = value);
  void setReduceMotion(bool value) => _set(() => _reduceMotion = value);

  void changeTextSize(int delta) => _set(
    () => _textSize = (_textSize + delta).clamp(minTextSize, maxTextSize),
  );

  void setSpeechRate(double rate) => _set(() => _speechRate = rate);

  /// "High Contrast + Simplified", "Standard" or "Custom text size".
  String get presetSummary {
    final names = [
      for (final p in [Preset.contrast, Preset.voice, Preset.simple])
        if (isPresetSelected(p)) p.title,
    ];
    if (names.isNotEmpty) return names.join(' + ');
    return _textSize == minTextSize ? 'Standard' : 'Custom text size';
  }

  void _set(VoidCallback change) {
    change();
    notifyListeners();
    _savePreferences();
  }

  Map<String, dynamic> get _preferences => {
    'language': _language.code,
    'highContrast': _highContrast,
    'voiceAssisted': _voice,
    'simplified': _simple,
    'reducedMotion': _reduceMotion,
    'textSize': _textSize,
    'speechRate': _speechRate,
    'onboardingCompleted': _onboarded,
  };

  void _applyPreferences(Map<String, dynamic> p) {
    _language = p['language'] == 'ne' ? AppLanguage.nepali : AppLanguage.english;
    _highContrast = p['highContrast'] as bool? ?? false;
    _voice = p['voiceAssisted'] as bool? ?? false;
    _simple = p['simplified'] as bool? ?? false;
    _reduceMotion = p['reducedMotion'] as bool? ?? false;
    _textSize = ((p['textSize'] as num?)?.toInt() ?? minTextSize).clamp(minTextSize, maxTextSize);
    _speechRate = (p['speechRate'] as num?)?.toDouble() ?? 1.0;
  }

  /// Saved to the account a moment after the last change.
  void _savePreferences() {
    final b = backend;
    if (b == null || _user == null || _needsBusiness) return;
    _prefsTimer?.cancel();
    _prefsTimer = Timer(const Duration(milliseconds: 800), () {
      b.savePreferences(_preferences).catchError((Object e) => debugPrint('Preferences not saved: $e'));
    });
  }

  void speak(String text) =>
      speech.speak(text, rate: _speechRate, language: 'en');

  // ---- Account ----

  AppStatus get status => _status;
  String? get startError => _startError;

  /// Null without a backend, or before sign-in.
  SignedInUser? get user => _user;
  bool get isGuest => _user?.isGuest ?? true;

  /// True with a backend; false for the built-in demo data.
  bool get connected => backend != null;

  /// Signed in, but the business has not been set up yet.
  bool get needsBusiness => _needsBusiness;

  /// A sign-in or setup request is running.
  bool get busy => _busy;

  /// Invoices and bills need a Google account.
  bool get canInvoice => connected && !isGuest;

  int get unreadNotifications => _unread;

  /// At launch: picks up the saved sign-in, if there is one.
  Future<void> start() async {
    final b = backend;
    if (b == null) return;
    _status = AppStatus.starting;
    _startError = null;
    notifyListeners();
    try {
      final user = await b.auth.restore();
      if (user != null) {
        _user = user;
        _applyPreferences(await b.preferences());
        await _afterSignIn(fromOnboarding: false);
      }
      _status = AppStatus.ready;
    } on ApiException catch (e) {
      _status = AppStatus.failed;
      _startError = e.message;
    }
    notifyListeners();
  }

  Future<void> signInWithGoogle() => _signIn(() => backend!.auth.signInWithGoogle());

  /// With a backend, a guest account that sets up its own shop next; without,
  /// the in-memory demo.
  Future<void> continueAsGuest() async {
    if (backend == null) return completeOnboarding();
    await _signIn(() => backend!.auth.continueAsGuest(), guest: true);
  }

  Future<void> devSignIn(String email, String name) =>
      _signIn(() => backend!.auth.devSignIn(email, name));

  /// A guest keeps their data and signs in with Google from now on.
  Future<void> upgradeGuest() => _run(() async {
    _user = await backend!.auth.upgradeGuest();
    unawaited(_startPush());
  });

  Future<void> _signIn(Future<SignedInUser> Function() signIn, {bool guest = false}) => _run(() async {
    _user = await signIn();
    await _afterSignIn(fromOnboarding: true);
  });

  Future<void> _afterSignIn({required bool fromOnboarding}) async {
    final b = backend!;
    if (await b.repository.loadBusiness() == null) {
      _needsBusiness = true;
      return;
    }
    await b.repository.refresh();
    // Both at once, so onboarding never shows the sign-in step again.
    _needsBusiness = false;
    _onboarded = true;
    _tab = MainTab.home;
    if (fromOnboarding) _savePreferences();
    unawaited(_startPush());
    unawaited(refreshNotifications());
  }

  /// The setup step after a first Google sign-in.
  Future<void> createBusiness({required String name, required String ownerName, required String location}) =>
      _run(() async {
        await backend!.repository.createBusiness(name: name, ownerName: ownerName, location: location);
        await _afterSignIn(fromOnboarding: true);
      });

  Future<void> updateBusiness({String? name, String? ownerName, String? location}) => _run(
    () => backend!.repository.updateBusiness(name: name, ownerName: ownerName, location: location),
  );

  Future<void> signOut() async {
    final b = backend;
    if (b == null) return;
    speech.stop();
    _prefsTimer?.cancel();
    await b.push.stop();
    await b.auth.signOut();
    _clearSession();
  }

  void _signedOutByServer() => _clearSession();

  void _clearSession() {
    backend?.repository.clear();
    _user = null;
    _needsBusiness = false;
    _onboarded = false;
    _unread = 0;
    _tab = MainTab.home;
    notifyListeners();
  }

  /// Runs [work] with [busy] set; errors go to the caller.
  Future<void> _run(Future<void> Function() work) async {
    _busy = true;
    notifyListeners();
    try {
      await work();
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _startPush() async {
    final b = backend;
    if (b == null || isGuest) return;
    await b.push.start(onMessage: (_) {
      refresh();
      refreshNotifications();
    });
  }

  /// Reload the business data (pull to refresh, after a payment).
  Future<void> refresh() async {
    await repository.refresh();
    notifyListeners();
  }

  Future<void> refreshNotifications() async {
    final b = backend;
    if (b == null || _user == null) return;
    try {
      _unread = (await b.invoices.notifications()).unread;
      notifyListeners();
    } on ApiException catch (e) {
      debugPrint('Notifications not loaded: $e');
    }
  }

  void markNotificationsSeen() {
    _unread = 0;
    notifyListeners();
  }

  // ---- Business data ----

  DateTime get now => _clock();
  BusinessProfile get business => repository.business;
  List<BusinessTransaction> get transactions => repository.transactions;
  List<Product> get products => repository.products;
  Outstanding get outstanding => repository.outstanding;
  List<Product> get lowStockProducts =>
      products.where((p) => p.isLowStock).toList();

  BusinessMetrics get metrics => BusinessMetrics(transactions, now: now);

  Product? productById(String? id) =>
      id == null ? null : products.where((p) => p.id == id).firstOrNull;

  /// Saves a confirmed draft and, for product sales, takes the items out
  /// of stock. Throws [ApiException] when the server refuses it.
  Future<BusinessTransaction> recordDraft(TransactionDraft draft) async {
    final transaction = await repository.recordDraft(draft, now);
    notifyListeners();
    return transaction;
  }

  /// Deletes a typed-in record and moves its stock back.
  Future<void> deleteTransaction(BusinessTransaction transaction) async {
    await repository.deleteTransaction(transaction);
    notifyListeners();
  }

  /// Reload the products after something changed them elsewhere.
  Future<void> refreshProducts() async {
    await backend?.repository.refreshProducts();
    notifyListeners();
  }

  /// Adds a product, or saves changes to one already in the list.
  Future<Product> saveProduct(Product product) async {
    final saved = await repository.saveProduct(product, isNew: productById(product.id) == null);
    notifyListeners();
    return saved;
  }

  @override
  void dispose() {
    _prefsTimer?.cancel();
    speech.dispose();
    super.dispose();
  }
}
