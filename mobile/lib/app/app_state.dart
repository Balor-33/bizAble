import 'package:flutter/foundation.dart';

import '../data/business_repository.dart';
import '../domain/business_metrics.dart';
import '../domain/business_profile.dart';
import '../domain/business_transaction.dart';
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

class AppState extends ChangeNotifier {
  AppState({
    required this.repository,
    SpeechController? speech,
    this._onboarded = false,
    DateTime Function()? clock,
  }) : speech = speech ?? SpeechController(),
       _clock = clock ?? DateTime.now;

  final BusinessRepository repository;
  final SpeechController speech;
  final DateTime Function() _clock;

  bool _onboarded;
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
  }

  void setLanguage(AppLanguage language) {
    if (language == _language) return;
    _language = language;
    notifyListeners();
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
  }

  void speak(String text) =>
      speech.speak(text, rate: _speechRate, language: 'en');

  // ---- Business data ----

  DateTime get now => _clock();
  BusinessProfile get business => repository.business;
  List<BusinessTransaction> get transactions => repository.transactions;
  List<Product> get products => repository.products;
  List<Product> get lowStockProducts =>
      products.where((p) => p.isLowStock).toList();

  BusinessMetrics get metrics => BusinessMetrics(transactions, now: now);

  Product? productById(String? id) =>
      id == null ? null : products.where((p) => p.id == id).firstOrNull;

  /// Saves a confirmed draft and, for product sales, takes the items out
  /// of stock.
  BusinessTransaction recordDraft(TransactionDraft draft) {
    final transaction = BusinessTransaction(
      id: 'local-${now.microsecondsSinceEpoch}',
      type: draft.type,
      description: draft.description,
      amount: draft.amount,
      category: draft.category,
      occurredAt: now,
      quantity: draft.quantity,
      unit: draft.unit,
      unitPrice: draft.unitPrice,
      paymentMethod: draft.paymentMethod,
      productId: draft.productId,
    );
    repository.addTransaction(transaction);
    final product = productById(draft.productId);
    if (product != null && draft.type == TransactionType.sale) {
      repository.updateProduct(
        product.copyWith(
          stock: (product.stock - (draft.quantity ?? 0)).clamp(0, 1 << 30),
        ),
      );
    }
    notifyListeners();
    return transaction;
  }

  void updateProduct(Product product) {
    repository.updateProduct(product);
    notifyListeners();
  }

  @override
  void dispose() {
    speech.dispose();
    super.dispose();
  }
}
