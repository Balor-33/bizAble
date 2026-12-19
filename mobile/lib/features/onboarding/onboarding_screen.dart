import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/phone_settings.dart';
import '../../ui/nepali_voice_note.dart';
import '../../ui/online_voice_switch.dart';
import '../../ui/speech_setup_note.dart';
import '../../data/api/api_config.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/widgets.dart';
import '../voice/voice_fill_ui.dart';
import '../../l10n/l10n.dart';

/// Three-step welcome: language, accessibility presets, then sign up or
/// continue as a guest with the sample business.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> with VoiceFill<OnboardingScreen> {
  late int _step = widget.appState.needsBusiness ? 2 : 0;
  final _devEmail = TextEditingController(text: 'owner@example.com');
  final _businessForm = GlobalKey<FormState>();
  final _businessName = TextEditingController();
  // A guest's account is named "Guest": leave the box empty so that word never reaches a bill.
  late final _ownerName = TextEditingController(
      text: widget.appState.user?.isGuest ?? true ? '' : widget.appState.user!.name);
  final _location = TextEditingController();

  /// What was turned on to match the phone's own accessibility settings.
  List<String> _fromPhone = const [];

  @override
  void initState() {
    super.initState();
    if (_step == 0) _matchPhone();
    // The speech models are copied out of the app now, while setup goes on.
    app.speechInput.prepare();
  }

  /// Starts the way the phone is already set up (TalkBack, high contrast text, no
  /// animations), and tells a screen reader what was turned on.
  Future<void> _matchPhone() async {
    final phone = await PhoneSettings.read();
    if (!mounted) return;
    final turnedOn = app.applyPhoneSettings(phone);
    if (turnedOn.isEmpty) return;
    setState(() => _fromPhone = turnedOn);
    final message = tr(
      "To match your phone's settings, BizAble turned on {names}. You can change this in the next step.",
      {'names': _names(turnedOn)},
    );
    // Let the screen reader finish the first screen's title before speaking.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (!mounted) return;
    announceToScreenReader(message, language: app.language.code);
  }

  /// "High Contrast", "High Contrast and Reduced motion", "A, B and C".
  static String _names(List<String> names) => names.length < 2
      ? names.join()
      : '${names.sublist(0, names.length - 1).join(', ')}${tr(' and ')}${names.last}';

  @override
  void dispose() {
    _devEmail.dispose();
    _businessName.dispose();
    _ownerName.dispose();
    _location.dispose();
    super.dispose();
  }

  AppState get app => widget.appState;

  void _go(int step) {
    app.speech.stop();
    setState(() => _step = step);
  }

  String get _stepSpeech => [
    tr('Welcome to BizAble. Choose a language and continue.'),
    [
      if (_fromPhone.isNotEmpty)
        tr("Turned on to match your phone's settings: {names}.", {'names': _names(_fromPhone)}),
      tr('Choose your accessibility presets. You can combine High Contrast, Voice Assisted, and Simplified.'),
    ].join(' '),
    app.needsBusiness
        ? tr('Tell us about your business: its name, your name, and where it is.')
        : app.connected
        ? tr('Your setup uses {presets}. Sign in with Google to keep your records '
              'and send invoices, or continue as a guest to set up your shop on this phone.',
              {'presets': app.presetSummary})
        : tr('Your setup uses {presets}. Google sign-up is not connected. '
              'Choose Continue as guest to explore the sample dashboard without an account.',
              {'presets': app.presetSummary}),
  ][_step];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250);
    return BizScaffold(
      appState: app,
      background: Colors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 26, 24, 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.maxHeight - 50,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: p.border),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: const Center(child: LogoMark(size: 40)),
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              tr('BizAble'),
                              style: TextStyle(
                                color: p.teal,
                                fontSize: 21,
                                fontWeight: BizType.heavy,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              tr('Step {v1} of 3', {'v1': _step + 1}),
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                color: p.muted,
                                fontSize: BizType.readable,
                                fontWeight: BizType.semibold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 20, bottom: 28),
                        child: Semantics(
                          label: tr('Progress'),
                          value: tr('Step {n} of 3', {'n': _step + 1}),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: SizedBox(
                              height: 4,
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(end: (_step + 1) / 3),
                                duration: duration,
                                builder: (context, value, _) =>
                                    LinearProgressIndicator(
                                      value: value,
                                      color: p.teal,
                                      backgroundColor: const Color(0xFFE8EDEF),
                                    ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (app.voice)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: BizTextButton(
                              label: tr('Read this step aloud'),
                              icon: BizIcons.speaker,
                              onPressed: () => app.speak(_stepSpeech),
                            ),
                          ),
                        ),
                      ...switch (_step) {
                        0 => _languageStep(context),
                        1 => _presetStep(context),
                        _ when app.needsBusiness => _businessStep(context),
                        _ when app.connected => _signInStep(context),
                        _ => _readyStep(context),
                      },
                      SpeechSetupNote(input: app.speechInput),
                      // Chosen once, with the language; Profile has it later.
                      if (_step == 0) OnlineVoiceSwitch(appState: app, padding: const EdgeInsets.only(top: 8)),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          if (_step > 0 && !app.busy)
                            BizButton(
                              label: tr('Back'),
                              style: BizButtonStyle.ghost,
                              onPressed: () => _go(_step - 1),
                            ),
                          if (_step > 0 && _step < 2) const SizedBox(width: 8),
                          if (_step < 2)
                            Expanded(
                              child: BizButton(
                                label: tr('Continue'),
                                trailingIcon: BizIcons.arrow,
                                expand: true,
                                onPressed: () => _go(_step + 1),
                              ),
                            ),
                        ],
                      ),
                      // Room so the floating accessibility button never
                      // covers the Continue button.
                      const SizedBox(height: 64),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _intro(String eyebrow, String title, String lead) {
    final p = context.palette;
    return [
      Eyebrow(eyebrow),
      const SizedBox(height: 7),
      Semantics(
        header: true,
        child: Text(
          title,
          style: TextStyle(
            fontSize: 31,
            height: 1.16,
            letterSpacing: -0.8,
            color: p.text,
          ),
        ),
      ),
      const SizedBox(height: 12),
      Text(
        lead,
        style: TextStyle(color: p.muted, fontSize: BizType.body, height: 1.55),
      ),
      const SizedBox(height: 24),
    ];
  }

  List<Widget> _languageStep(BuildContext context) => [
    if (!app.simple) const _WelcomeArt(),
    ..._intro(
      tr('Your business, your way'),
      tr('Built to help you work independently'),
      tr('Manage sales, inventory, and business decisions with an AI assistant that adapts to you.'),
    ),
    Semantics(
      container: true,
      label: tr('Choose language'),
      child: Column(
        children: [
          for (final language in AppLanguage.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _ChoiceCard(
                title: language.label,
                subtitle: language.hint,
                selected: app.language == language,
                onTap: () => app.setLanguage(language),
              ),
            ),
        ],
      ),
    ),
    // Nepali chosen: make sure the phone can say it, while setup is still going on.
    if (app.language == AppLanguage.nepali) const NepaliVoiceNote(padding: EdgeInsets.only(top: 4)),
  ];

  List<Widget> _presetStep(BuildContext context) => [
    ..._intro(
      tr('Make BizAble yours'),
      tr('How would you like to use the app?'),
      tr('Combine optional presets or keep the Standard experience. Changes apply as you choose.'),
    ),
    if (_fromPhone.isNotEmpty) _phoneNote(context),
    PresetOptions(appState: app),
  ];

  /// Says what was turned on from the phone's settings. A live region, so a screen
  /// reader also reads it when it appears.
  Widget _phoneNote(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: p.tealLight,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BizIcon(BizIcons.check, color: p.teal),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr("Turned on to match your phone's settings: {names}.", {'names': _names(_fromPhone)}),
                  style: TextStyle(color: p.text, fontSize: BizType.readable),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _signIn(Future<void> Function() signIn) async {
    app.speech.stop();
    await attempt(context, signIn);
  }

  Widget _setupSummary(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: p.tealLight,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BizIcon(BizIcons.accessibility, color: p.teal),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Your setup'),
                  style: TextStyle(fontWeight: BizType.bold, color: p.teal, fontSize: BizType.body),
                ),
                Text(
                  tr('{label} · {presetSummary}', {'label': app.language.label, 'presetSummary': app.presetSummary}),
                  style: TextStyle(color: p.muted, fontSize: BizType.body),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// With a backend: Google, guest, and (local builds) dev sign-in.
  List<Widget> _signInStep(BuildContext context) {
    final p = context.palette;
    final busy = app.busy;
    final google = app.backend!.auth.googleAvailable;
    return [
      ..._intro(
        tr('Ready for you'),
        tr('Get started with BizAble'),
        tr('Sign in with Google to keep your records safe and send invoices. '
            'Or start as a guest on this phone.'),
      ),
      if (google) ...[
        BizButton(
          label: tr('Sign in with Google'),
          icon: BizIcons.profile,
          trailingIcon: BizIcons.arrow,
          expand: true,
          onPressed: busy ? null : () => _signIn(app.signInWithGoogle),
        ),
        const SizedBox(height: 12),
      ],
      BizButton(
        label: tr('Continue as guest'),
        style: google ? BizButtonStyle.secondary : BizButtonStyle.primary,
        icon: BizIcons.profile,
        expand: true,
        onPressed: busy ? null : () => _signIn(app.continueAsGuest),
      ),
      const SizedBox(height: 12),
      Text(
        tr('As a guest you set up your own shop on this phone. Sign in with Google later to keep it, send invoices and receive bills from dealers.'),
        style: TextStyle(color: p.muted, fontSize: BizType.body),
      ),
      if (ApiConfig.devLogin) ...[
        const SizedBox(height: 18),
        GroupLabel(tr('Developer sign-in (local server only)')),
        const SizedBox(height: 8),
        TextField(
          controller: _devEmail,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: tr('Email')),
        ),
        const SizedBox(height: 8),
        BizButton(
          label: tr('Sign in with this email'),
          style: BizButtonStyle.small,
          onPressed: busy
              ? null
              : () => _signIn(() => app.devSignIn(_devEmail.text.trim(), '')),
        ),
      ],
      if (busy) ...[
        const SizedBox(height: 18),
        Center(child: CircularProgressIndicator(color: p.teal)),
      ],
      const SizedBox(height: 18),
      _setupSummary(context),
    ];
  }

  @override
  AppState get voiceApp => app;

  Future<bool> _createBusiness() async {
    if (!_businessForm.currentState!.validate()) return false;
    _signIn(
      () => app.createBusiness(
        name: _businessName.text.trim(),
        ownerName: _ownerName.text.trim(),
        location: _location.text.trim(),
      ),
    );
    return true;
  }

  /// After a first Google sign-in: name the business.
  List<Widget> _businessStep(BuildContext context) {
    final p = context.palette;
    String? required(String? v) =>
        v == null || v.trim().isEmpty ? tr('Please fill this in') : null;
    return [
      ..._intro(
        tr('Almost done'),
        tr('About your business'),
        tr('This shows on your invoices and dashboard. You can change it later in Profile.'),
      ),
      VoiceFillPanel(session: voice, app: app),
      if (canSpeak) ...[
        VoiceFillButton(
          running: voiceRunning,
          onStart: () => fillByVoice(SimpleVoiceForm(
            () => businessVoiceFields(business: _businessName, owner: _ownerName, location: _location, update: setState),
            _createBusiness,
          )),
          onStop: stopVoice,
        ),
        const SizedBox(height: 14),
      ],
      Form(
        key: _businessForm,
        child: Column(
          children: [
            TextFormField(
              controller: _businessName,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr('Business name'), hintText: tr('Sarita Handicrafts')),
              validator: required,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _ownerName,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr('Your name')),
              validator: required,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _location,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr('Location'), hintText: tr('Pokhara, Nepal')),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      BizButton(
        label: tr('Open my dashboard'),
        trailingIcon: BizIcons.arrow,
        expand: true,
        onPressed: app.busy
            ? null
            : _createBusiness,
      ),
      if (app.busy) ...[
        const SizedBox(height: 18),
        Center(child: CircularProgressIndicator(color: p.teal)),
      ],
    ];
  }

  List<Widget> _readyStep(BuildContext context) {
    final p = context.palette;
    return [
      ..._intro(
        tr('Ready for you'),
        tr('Get started with BizAble'),
        tr('Explore the app now with guest access. Google sign-up isn’t connected in this prototype.'),
      ),
      BizCard(
        padding: EdgeInsets.zero,
        radius: 12,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            leading: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: p.border),
              ),
              child: const Text(
                'G',
                style: TextStyle(
                  color: Color(0xFF174EA6),
                  fontWeight: BizType.bold,
                  fontSize: 18,
                ),
              ),
            ),
            title: Text(
              tr('Sign up with Google'),
              style: TextStyle(
                fontWeight: BizType.semibold,
                fontSize: BizType.body,
                color: p.text,
              ),
            ),
            iconColor: p.text,
            collapsedIconColor: p.text,
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            children: [
              Text(
                tr('Google sign-up isn’t connected in this prototype. No information is sent to Google. You can still continue as a guest.'),
                style: TextStyle(color: p.muted, fontSize: BizType.body),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      BizButton(
        label: tr('Continue as guest'),
        icon: BizIcons.profile,
        trailingIcon: BizIcons.arrow,
        expand: true,
        onPressed: () {
          app.speech.stop();
          app.completeOnboarding();
        },
      ),
      const SizedBox(height: 12),
      Text(
        tr('Guest access opens the dashboard with sample data for this session. No account is created.'),
        style: TextStyle(color: p.muted, fontSize: BizType.body),
      ),
      const SizedBox(height: 18),
      Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: p.tealLight,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BizIcon(BizIcons.accessibility, color: p.teal),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Your setup'),
                    style: TextStyle(
                      fontWeight: BizType.bold,
                      color: p.teal,
                      fontSize: BizType.body,
                    ),
                  ),
                  Text(
                    tr('{label} · {presetSummary}', {'label': app.language.label, 'presetSummary': app.presetSummary}),
                    style: TextStyle(color: p.muted, fontSize: BizType.body),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: BizCard(
        onTap: onTap,
        radius: 14,
        color: selected ? const Color(0xFFF5FBFB) : Colors.white,
        borderColor: selected ? p.teal : p.border,
        borderWidth: selected ? 2.5 : 1.5,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 38),
          child: Row(
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? p.teal : const Color(0xFF9AABB5),
                    width: 2,
                  ),
                ),
                alignment: Alignment.center,
                child: selected
                    ? Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: p.teal,
                          shape: BoxShape.circle,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: BizType.bold,
                        fontSize: BizType.body,
                        color: p.text,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: BizType.readable,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Logo in a white tile, ringed by dashed orbits with mic, chart and box
/// chips (decorative).
class _WelcomeArt extends StatelessWidget {
  const _WelcomeArt();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget chip(BizIcons icon) => Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        boxShadow: p.shadowSoft,
      ),
      child: Center(child: BizIcon(icon, color: p.teal)),
    );
    return ExcludeSemantics(
      child: Container(
        height: 212,
        margin: const EdgeInsets.only(bottom: 28),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(BizRadius.lg),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [p.tealLight, p.blue],
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: const Size.square(280),
              painter: _DashedRings(p.teal.withValues(alpha: 0.25)),
            ),
            Container(
              width: 112,
              height: 112,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(28),
                boxShadow: p.shadow,
              ),
              clipBehavior: Clip.antiAlias,
              child: const Center(child: LogoMark(size: 98)),
            ),
            Positioned(left: 34, top: 36, child: chip(BizIcons.mic)),
            Positioned(right: 32, top: 48, child: chip(BizIcons.chart)),
            Positioned(right: 72, bottom: 22, child: chip(BizIcons.box)),
          ],
        ),
      ),
    );
  }
}

class _DashedRings extends CustomPainter {
  const _DashedRings(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final center = size.center(Offset.zero);
    for (final radius in [90.0, 140.0]) {
      const dash = 4.0;
      final steps = (2 * math.pi * radius / (dash * 2)).floor();
      for (var i = 0; i < steps; i++) {
        final start = i * 2 * dash / radius;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          start,
          dash / radius,
          false,
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRings old) => old.color != color;
}
