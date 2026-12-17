import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../data/api/api_config.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/widgets.dart';
import '../customers/credit_screen.dart';
import '../data/data_screen.dart';
import '../bills/bills_screen.dart';
import '../invoices/invoices_screen.dart';
import '../../l10n/l10n.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, required this.appState});

  final AppState appState;

  Future<void> _chooseLanguage(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Eyebrow(tr('App language')),
              ),
            ),
            RadioGroup<AppLanguage>(
              groupValue: appState.language,
              onChanged: (value) {
                if (value != null) appState.setLanguage(value);
                Navigator.of(sheet).pop();
              },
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
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Eyebrow(tr('Dates')),
              ),
            ),
            RadioGroup<bool>(
              groupValue: appState.bikramSambat,
              onChanged: (value) {
                if (value != null) appState.setBikramSambat(value);
                Navigator.of(sheet).pop();
              },
              child: Column(
                children: [
                  RadioListTile<bool>(
                    value: true,
                    title: Text(tr('Bikram Sambat (BS)')),
                    subtitle: Text(tr('Months like Poush and Magh')),
                  ),
                  RadioListTile<bool>(
                    value: false,
                    title: Text(tr('English calendar (AD)')),
                    subtitle: Text(tr('Months like December and January')),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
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
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          20 + MediaQuery.viewInsetsOf(sheet).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Eyebrow(tr('Your business')),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr('Business name')),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: owner,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr('Your name')),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: location,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr('Location')),
            ),
            const SizedBox(height: 16),
            BizButton(
              label: tr('Save'),
              expand: true,
              onPressed: () => Navigator.of(sheet).pop(true),
            ),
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
      () => appState.updateBusiness(
        name: values.$1,
        ownerName: values.$2,
        location: values.$3,
      ),
      done: tr('Business details saved.'),
    );
  }

  Future<void> _signOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('Sign out?')),
        content: Text(
          appState.isGuest
              ? tr(
                  'Your guest business stays on the server. Continue as guest on this phone to get it back.',
                )
              : tr(
                  'Your records stay safe. Sign in with Google to see them again.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(tr('Not now')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(tr('Sign out')),
          ),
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
      label: tr('{title}. {subtitle}', {'title': title, 'subtitle': subtitle}),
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
        PageHeader(
          title: tr('Profile'),
          subtitle: tr('Your business and preferences'),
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
                      label: tr('Edit profile'),
                      size: 44,
                      onPressed: () => appState.connected
                          ? _editBusiness(context)
                          : ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  tr(
                                    'Profile editing arrives with sign-in. You are using a sample business.',
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
              if (appState.connected) ...[
                GroupLabel(tr('Money')),
                GroupedList(
                  children: [
                    if (appState.canInvoice) ...[
                      item(
                        BizIcons.send,
                        (p.successLight, p.success),
                        tr('Invoices'),
                        tr('Bill customers and share an eSewa pay link'),
                        () => openInvoices(context, appState),
                      ),
                      item(
                        BizIcons.profile,
                        (p.tealLight, p.teal),
                        tr('Who owes you'),
                        tr('Customer credit: payments and reminders'),
                        () => openCredit(context, appState),
                      ),
                      item(
                        BizIcons.box,
                        (p.yellowLight, p.yellowText),
                        tr('Bills from dealers'),
                        tr('Accept, reject and pay with eSewa'),
                        () => openBills(context, appState),
                      ),
                    ] else if (appState.backend!.auth.googleAvailable)
                      item(
                        BizIcons.profile,
                        (p.tealLight, p.teal),
                        tr('Keep this business with Google'),
                        tr('Sign in to save it and use invoices and bills'),
                        () => attempt(
                          context,
                          appState.upgradeGuest,
                          done: tr('Signed in with Google.'),
                        ),
                      )
                    else
                      item(
                        BizIcons.profile,
                        (p.tealLight, p.teal),
                        tr('Invoices and bills'),
                        tr('Sign in with Google on the phone app to use them'),
                        () {},
                      ),
                  ],
                ),
              ],
              GroupLabel(tr('Your experience')),
              GroupedList(
                children: [
                  item(
                    BizIcons.accessibility,
                    (p.tealLight, p.teal),
                    tr('Accessibility & display'),
                    appState.presetSummary,
                    () => openAccessibility(context, appState),
                  ),
                  item(
                    BizIcons.language,
                    (p.blue, p.blueText),
                    tr('Language and dates'),
                    '${appState.language.label} · ${appState.bikramSambat ? tr('BS') : tr('AD')}',
                    () => _chooseLanguage(context),
                  ),
                  item(
                    BizIcons.volume,
                    (p.yellowLight, const Color(0xFF795700)),
                    tr('Voice & speech'),
                    tr('Read-aloud settings'),
                    () => openAccessibility(context, appState),
                  ),
                ],
              ),
              GroupLabel(tr('Tools & support')),
              GroupedList(
                children: [
                  item(
                    BizIcons.insights,
                    (p.successLight, p.success),
                    tr('Business insights'),
                    tr('Trends, best sellers and profit'),
                    () => openInsights(context, appState),
                  ),
                  if (appState.connected)
                    item(
                      BizIcons.box,
                      (p.purpleLight, p.purple),
                      tr('Import and export'),
                      tr('Inventory and records as CSV files'),
                      () => openData(context, appState),
                    ),
                  if (ApiConfig.demo)
                    item(
                      BizIcons.check,
                      (p.blue, p.blueText),
                      tr('Accessibility review'),
                      tr('WCAG checks and annotations'),
                      () => openAccessibility(context, appState),
                    ),
                ],
              ),
              if (appState.connected) ...[
                GroupLabel(tr('Account')),
                GroupedList(
                  children: [
                    item(
                      BizIcons.close,
                      (p.errorLight, p.error),
                      tr('Sign out'),
                      appState.user?.email ??
                          (appState.isGuest
                              ? tr('Guest on this phone')
                              : appState.user?.name ?? ''),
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
