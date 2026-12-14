import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../ui/biz_icon.dart';
import '../../ui/widgets.dart';

/// Three-step welcome: language, accessibility presets, then sign up or
/// continue as a guest with the sample business.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _step = 0;

  AppState get app => widget.appState;

  void _go(int step) {
    app.speech.stop();
    setState(() => _step = step);
  }

  String get _stepSpeech => [
    'Welcome to BizAble. Choose a language and continue.',
    'Choose your accessibility presets. You can combine High Contrast, Voice Assisted, and Simplified.',
    'Your setup uses ${app.presetSummary}. Google sign-up is not connected. '
        'Choose Continue as guest to explore the sample dashboard without an account.',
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
                              'BizAble',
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
                              'Step ${_step + 1} of 3',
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
                          label: 'Progress',
                          value: 'Step ${_step + 1} of 3',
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
                              label: 'Read this step aloud',
                              icon: BizIcons.speaker,
                              onPressed: () => app.speak(_stepSpeech),
                            ),
                          ),
                        ),
                      ...switch (_step) {
                        0 => _languageStep(context),
                        1 => _presetStep(context),
                        _ => _readyStep(context),
                      },
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          if (_step > 0)
                            BizButton(
                              label: 'Back',
                              style: BizButtonStyle.ghost,
                              onPressed: () => _go(_step - 1),
                            ),
                          if (_step > 0 && _step < 2) const SizedBox(width: 8),
                          if (_step < 2)
                            Expanded(
                              child: BizButton(
                                label: 'Continue',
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
      'Your business, your way',
      'Built to help you work independently',
      'Manage sales, inventory, and business decisions with an AI assistant that adapts to you.',
    ),
    Semantics(
      container: true,
      label: 'Choose language',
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
  ];

  List<Widget> _presetStep(BuildContext context) => [
    ..._intro(
      'Make BizAble yours',
      'How would you like to use the app?',
      'Combine optional presets or keep the Standard experience. Changes apply as you choose.',
    ),
    PresetOptions(appState: app),
  ];

  List<Widget> _readyStep(BuildContext context) {
    final p = context.palette;
    return [
      ..._intro(
        'Ready for you',
        'Get started with BizAble',
        'Explore the app now with guest access. Google sign-up isn’t connected in this prototype.',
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
              'Sign up with Google',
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
                'Google sign-up isn’t connected in this prototype. No information '
                'is sent to Google. You can still continue as a guest.',
                style: TextStyle(color: p.muted, fontSize: BizType.body),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      BizButton(
        label: 'Continue as guest',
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
        'Guest access opens the dashboard with sample data for this session. '
        'No account is created.',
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
                    'Your setup',
                    style: TextStyle(
                      fontWeight: BizType.bold,
                      color: p.teal,
                      fontSize: BizType.body,
                    ),
                  ),
                  Text(
                    '${app.language.label} · ${app.presetSummary}',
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
