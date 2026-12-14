import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../domain/product.dart';
import '../../ui/biz_icon.dart';
import '../../ui/widgets.dart';
import '../inventory/inventory_screen.dart' show productTint;
import 'caption_generator.dart';

class MarketingScreen extends StatefulWidget {
  const MarketingScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<MarketingScreen> createState() => _MarketingScreenState();
}

class _MarketingScreenState extends State<MarketingScreen> {
  ContentType _type = ContentType.caption;
  ContentLanguage _language = ContentLanguage.english;
  late String? _productId = widget.appState.products.firstOrNull?.id;
  GeneratedContent? _result;
  bool _editing = false;
  final _editor = TextEditingController();

  AppState get app => widget.appState;
  Product? get _product => app.productById(_productId);

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  void _generate() {
    final product = _product;
    if (product == null) return;
    final result = CaptionGenerator.generate(
      type: _type,
      language: _language,
      product: product,
      business: app.business,
    );
    setState(() {
      _result = result;
      _editing = false;
      _editor.text = result.text;
    });
    if (app.voice) app.speak('Your ${_type.noun} is ready. ${result.text}');
  }

  void _reset() => setState(() => _result = null);

  Future<void> _pickProduct() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 16),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Eyebrow('Choose a product'),
            ),
            for (final product in app.products)
              ListTile(
                minTileHeight: 60,
                leading: IconTile(
                  icon: BizIcons.box,
                  background: productTint(product.visual),
                  foreground: sheet.palette.teal,
                  size: 42,
                  radius: 10,
                ),
                title: Text(product.name),
                subtitle: Text(Fmt.rs(product.price)),
                selected: product.id == _productId,
                onTap: () => Navigator.of(sheet).pop(product.id),
              ),
          ],
        ),
      ),
    );
    if (chosen != null) {
      setState(() => _productId = chosen);
      _reset();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) => BizScaffold(
        appState: app,
        summary:
            'AI Marketing. Choose content for a product and generate a sample ${_type.noun}.',
        body: Column(
          children: [
            PageHeader(
              title: 'AI Marketing',
              subtitle: 'Create content that sounds like you',
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(child: _body(context)),
          ],
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(top: 19, bottom: 8),
    child: Text(
      text,
      style: TextStyle(
        fontWeight: FontWeight.w700,
        fontSize: BizType.readable,
        color: context.palette.text,
      ),
    ),
  );

  Widget _body(BuildContext context) {
    final p = context.palette;
    final product = _product;
    final oneColumn = app.simple || app.largeText;
    final typeCards = [
      for (final (type, icon) in [
        (ContentType.caption, BizIcons.marketing),
        (ContentType.description, BizIcons.box),
        (ContentType.promo, BizIcons.volume),
      ])
        Semantics(
          button: true,
          selected: _type == type,
          child: BizCard(
            onTap: () {
              setState(() => _type = type);
              _reset();
            },
            radius: BizRadius.sm,
            color: _type == type ? p.tealLight : Colors.white,
            borderColor: _type == type ? p.teal : p.border,
            borderWidth: _type == type ? 2 : 1,
            padding: const EdgeInsets.all(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 62),
              child: oneColumn
                  ? Row(
                      children: [
                        BizIcon(icon, color: _type == type ? p.teal : p.text),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(type.label, style: _typeStyle(type, p)),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        BizIcon(icon, color: _type == type ? p.teal : p.text),
                        const SizedBox(height: 6),
                        Text(
                          type.label,
                          textAlign: TextAlign.center,
                          style: _typeStyle(type, p),
                        ),
                      ],
                    ),
            ),
          ),
        ),
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(20, 20, 20, scrollBottomPadding(context)),
      children: [
        BizCard(
          color: p.teal,
          borderColor: Colors.transparent,
          radius: 18,
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconTile(
                icon: BizIcons.marketing,
                background: Colors.white.withValues(alpha: 0.12),
                foreground: Colors.white,
                size: 50,
                iconSize: 30,
                radius: 15,
              ),
              const SizedBox(width: 13),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Create in seconds',
                      style: TextStyle(color: Colors.white, fontSize: 17),
                    ),
                    SizedBox(height: 5),
                    Text(
                      'Turn product details into clear, engaging content in नेपाली or English.',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: BizType.readable,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _label('What do you want to create?'),
        if (oneColumn)
          for (final card in typeCards)
            Padding(padding: const EdgeInsets.only(bottom: 7), child: card)
        else
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < typeCards.length; i++) ...[
                  if (i > 0) const SizedBox(width: 7),
                  Expanded(child: typeCards[i]),
                ],
              ],
            ),
          ),
        _label('Choose a product'),
        BizCard(
          onTap: _pickProduct,
          radius: BizRadius.sm,
          padding: const EdgeInsets.all(9),
          child: Semantics(
            button: true,
            label: 'Product: ${product?.name ?? 'none'}. Change product.',
            excludeSemantics: true,
            child: Row(
              children: [
                IconTile(
                  icon: BizIcons.box,
                  background: product == null
                      ? p.tealLight
                      : productTint(product.visual),
                  foreground: p.teal,
                  size: 42,
                  radius: 10,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product?.name ?? 'No products yet',
                        style: TextStyle(
                          fontWeight: BizType.bold,
                          fontSize: BizType.body,
                          color: p.text,
                        ),
                      ),
                      if (product != null)
                        Text(
                          Fmt.rs(product.price),
                          style: TextStyle(
                            color: p.muted,
                            fontSize: BizType.readable,
                          ),
                        ),
                    ],
                  ),
                ),
                BizIcon(BizIcons.chevron, color: p.text),
              ],
            ),
          ),
        ),
        _label('Language'),
        Segmented<ContentLanguage>(
          label: 'Language',
          options: const [
            (ContentLanguage.english, 'English'),
            (ContentLanguage.nepali, 'नेपाली'),
            (ContentLanguage.both, 'Both'),
          ],
          selected: _language,
          onChanged: (language) {
            setState(() => _language = language);
            _reset();
          },
        ),
        const SizedBox(height: 24),
        if (_result == null)
          BizButton(
            label: 'Generate ${_type.noun}',
            icon: BizIcons.spark,
            expand: true,
            onPressed: product == null ? null : _generate,
          )
        else
          _ResultCard(
            type: _type,
            result: _result!,
            editing: _editing,
            editor: _editor,
            onEdit: () => setState(() => _editing = !_editing),
            onCopy: () async {
              await Clipboard.setData(
                ClipboardData(text: '${_editor.text}\n\n${_result!.hashtags}'),
              );
              if (!context.mounted) return;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text('${_type.label} copied.')));
            },
          ),
      ],
    );
  }

  TextStyle _typeStyle(ContentType type, BizPalette p) => TextStyle(
    color: _type == type ? p.teal : p.text,
    fontWeight: BizType.semibold,
    fontSize: BizType.readable,
  );
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.type,
    required this.result,
    required this.editing,
    required this.editor,
    required this.onEdit,
    required this.onCopy,
  });

  final ContentType type;
  final GeneratedContent result;
  final bool editing;
  final TextEditingController editor;
  final VoidCallback onEdit;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return BizCard(
      radius: 18,
      shadow: true,
      padding: const EdgeInsets.all(17),
      child: Semantics(
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconTile(
                  icon: BizIcons.spark,
                  background: p.tealLight,
                  foreground: p.teal,
                  size: 40,
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'YOUR ${type.noun.toUpperCase()}',
                      style: TextStyle(
                        color: p.teal,
                        fontSize: BizType.readable,
                        fontWeight: BizType.heavy,
                        letterSpacing: 0.8,
                      ),
                    ),
                    Text(
                      'Ready to share',
                      style: TextStyle(
                        fontWeight: BizType.bold,
                        fontSize: BizType.body,
                        color: p.text,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (editing)
              TextField(
                controller: editor,
                maxLines: null,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Edit your text'),
              )
            else
              ListenableBuilder(
                listenable: editor,
                builder: (context, _) => Text(
                  editor.text,
                  style: TextStyle(
                    fontSize: BizType.readable,
                    height: 1.65,
                    color: p.text,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              result.hashtags,
              style: TextStyle(
                color: p.teal,
                fontWeight: BizType.semibold,
                fontSize: BizType.readable,
              ),
            ),
            const SizedBox(height: 15),
            Row(
              children: [
                Expanded(
                  flex: 10,
                  child: BizButton(
                    label: editing ? 'Done' : 'Edit',
                    icon: editing ? BizIcons.check : BizIcons.edit,
                    style: BizButtonStyle.secondary,
                    expand: true,
                    onPressed: onEdit,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 14,
                  child: BizButton(
                    label: 'Copy ${type.noun}',
                    icon: BizIcons.copy,
                    expand: true,
                    onPressed: onCopy,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
