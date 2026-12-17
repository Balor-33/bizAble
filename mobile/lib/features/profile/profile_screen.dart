import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/widgets.dart';
import '../customers/credit_screen.dart';
import '../data/data_screen.dart';
import '../bills/bills_screen.dart';
import '../invoices/invoices_screen.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, required this.appState});

  final AppState appState;

  Future<void> _chooseLanguage(BuildContext context) async {
    final chosen = await showModalBottomSheet<AppLanguage>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Eyebrow('App language'),
              ),
            ),
            RadioGroup<AppLanguage>(
              groupValue: appState.language,
              onChanged: (value) => Navigator.of(sheet).pop(value),
              child: Column(
                children: [
                  for (final language in AppLanguage.values)
                    RadioListTile<AppLanguage>(
                      value: language,
                      title: Text(language.label),
                      subtitle: Text(language.hint),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (chosen != null) appState.setLanguage(chosen);
  }

  Future<void> _editBusiness(BuildContext context) async {
    final b = appState.business;
    final name = TextEditingController(text: b.name);
    final owner = TextEditingController(text: b.ownerName);
    final location = TextEditingController(text: b.location);
    final save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheet) => Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.viewInsetsOf(sheet).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Eyebrow('Your business'),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Business name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: owner,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Your name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: location,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Location'),
            ),
            const SizedBox(height: 16),
            BizButton(label: 'Save', expand: true, onPressed: () => Navigator.of(sheet).pop(true)),
          ],
        ),
      ),
    );
    final values = (name.text.trim(), owner.text.trim(), location.text.trim());
    name.dispose();
    owner.dispose();
    location.dispose();
    if (save != true || !context.mounted) return;
    if (values.$1.isEmpty) return;
    await attempt(
      context,
      () => appState.updateBusiness(name: values.$1, ownerName: values.$2, location: values.$3),
      done: 'Business details saved.',
    );
  }

  Future<void> _signOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(
          appState.isGuest
              ? 'Your guest business stays on the server. Continue as guest on this phone to get it back.'
              : 'Your records stay safe. Sign in with Google to see them again.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(false), child: const Text('Not now')),
          TextButton(onPressed: () => Navigator.of(dialog).pop(true), child: const Text('Sign out')),
        ],
      ),
    );
    if (ok == true && context.mounted) await attempt(context, appState.signOut);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final b = appState.business;
    Widget item(
      BizIcons icon,
      (Color, Color) tint,
      String title,
      String subtitle,
      VoidCallback onTap,
    ) => Semantics(
      button: true,
      label: '$title. $subtitle',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 70),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                IconTile(
                  icon: icon,
                  background: tint.$1,
                  foreground: tint.$2,
                  size: 40,
                  radius: 12,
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
                          fontSize: BizType.readable,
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
                BizIcon(BizIcons.arrow, color: p.text),
              ],
            ),
          ),
        ),
      ),
    );

    return Column(
      children: [
        const PageHeader(
          title: 'Profile',
          subtitle: 'Your business and preferences',
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              BizSpacing.page,
              BizSpacing.page,
              BizSpacing.page,
              scrollBottomPadding(context),
            ),
            children: [
              BizCard(
                radius: 18,
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Container(
                      width: 58,
                      height: 58,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: p.yellow,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        b.initials,
                        style: const TextStyle(
                          color: Color(0xFF172B3A),
                          fontWeight: BizType.heavy,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              b.ownerName,
                              style: TextStyle(fontSize: 16, color: p.text),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            b.name,
                            style: TextStyle(
                              color: p.muted,
                              fontSize: BizType.readable,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            b.location,
                            style: TextStyle(
                              color: p.muted,
                              fontSize: BizType.readable,
                            ),
                          ),
                        ],
                      ),
                    ),
                    BizIconButton(
                      icon: BizIcons.edit,
                      label: 'Edit profile',
                      size: 44,
                      onPressed: () => appState.connected
                          ? _editBusiness(context)
                          : ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Profile editing arrives with sign-in. You are using a sample business.',
                              ),
                            ),
                          ),
                    ),
                  ],
                ),
              ),
              if (appState.connected) ...[
                const GroupLabel('Money'),
                GroupedList(
                  children: [
                    if (appState.canInvoice) ...[
                      item(
                        BizIcons.send,
                        (p.successLight, p.success),
                        'Invoices',
                        'Bill customers and share an eSewa pay link',
                        () => openInvoices(context, appState),
                      ),
                      item(
                        BizIcons.profile,
                        (p.tealLight, p.teal),
                        'Who owes you',
                        'Customer credit: payments and reminders',
                        () => openCredit(context, appState),
                      ),
                      item(
                        BizIcons.box,
                        (p.yellowLight, p.yellowText),
                        'Bills from dealers',
                        'Accept, reject and pay with eSewa',
                        () => openBills(context, appState),
                      ),
                    ] else if (appState.backend!.auth.googleAvailable)
                      item(
                        BizIcons.profile,
                        (p.tealLight, p.teal),
                        'Keep this business with Google',
                        'Sign in to save it and use invoices and bills',
                        () => attempt(context, appState.upgradeGuest, done: 'Signed in with Google.'),
                      )
                    else
                      item(
                        BizIcons.profile,
                        (p.tealLight, p.teal),
                        'Invoices and bills',
                        'Sign in with Google on the phone app to use them',
                        () {},
                      ),
                  ],
                ),
              ],
              const GroupLabel('Your experience'),
              GroupedList(
                children: [
                  item(
                    BizIcons.accessibility,
                    (p.tealLight, p.teal),
                    'Accessibility & display',
                    appState.presetSummary,
                    () => openAccessibility(context, appState),
                  ),
                  item(
                    BizIcons.language,
                    (p.blue, p.blueText),
                    'Language',
                    appState.language.label,
                    () => _chooseLanguage(context),
                  ),
                  item(
                    BizIcons.volume,
                    (p.yellowLight, const Color(0xFF795700)),
                    'Voice & speech',
                    'Read-aloud settings',
                    () => openAccessibility(context, appState),
                  ),
                ],
              ),
              const GroupLabel('Tools & support'),
              GroupedList(
                children: [
                  item(
                    BizIcons.insights,
                    (p.successLight, p.success),
                    'Business insights',
                    'Trends, best sellers and profit',
                    () => openInsights(context, appState),
                  ),
                  if (appState.connected)
                    item(
                      BizIcons.box,
                      (p.purpleLight, p.purple),
                      'Import and export',
                      'Inventory and records as CSV files',
                      () => openData(context, appState),
                    ),
                  item(
                    BizIcons.check,
                    (p.blue, p.blueText),
                    'Accessibility review',
                    'WCAG checks and annotations',
                    () => openAccessibility(context, appState),
                  ),
                ],
              ),
              if (appState.connected) ...[
                const GroupLabel('Account'),
                GroupedList(
                  children: [
                    item(
                      BizIcons.close,
                      (p.errorLight, p.error),
                      'Sign out',
                      appState.user?.email ?? (appState.isGuest ? 'Guest on this phone' : appState.user?.name ?? ''),
                      () => _signOut(context),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
