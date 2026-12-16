import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../data/api/api_client.dart';
import '../../data/api/shop_api.dart';
import '../../ui/biz_icon.dart';
import '../../ui/widgets.dart';

/// Import and export the inventory and the sales and purchases as CSV files
/// (opened by Excel, Google Sheets and most accounting tools).
Future<void> openData(BuildContext context, AppState appState) {
  appState.speech.stop();
  return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DataScreen(appState: appState)));
}

const _guides = {
  DataKind.products:
      'Columns: name, unit (pcs, kg, l…), selling_price, cost_price, stock, low_stock_at. '
      'A product with the same name is updated; its stock is set to the file’s count.',
  DataKind.records:
      'Columns: date (2026-12-17 or 17/12/2026), type (sale, purchase or expense), description, '
      'amount, and optionally product, quantity, unit_price, payment_method. '
      'Imported history does not change your stock.',
};

class DataScreen extends StatefulWidget {
  const DataScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends State<DataScreen> {
  DataKind? _busy;

  AppState get app => widget.appState;
  ShopApi get shop => app.backend!.shop;

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _export(DataKind kind) async {
    setState(() => _busy = kind);
    try {
      final file = await shop.export(kind);
      if (file.rows == 0) {
        _say('Nothing to export yet.');
        return;
      }
      final bytes = Uint8List.fromList(utf8.encode(file.csv));
      try {
        await SharePlus.instance.share(ShareParams(
          files: [XFile.fromData(bytes, name: file.filename, mimeType: 'text/csv')],
          fileNameOverrides: [file.filename],
          subject: file.filename,
        ));
      } catch (_) {
        // Some browsers cannot share files: copy the text instead.
        await Clipboard.setData(ClipboardData(text: file.csv));
        _say('Copied ${file.rows} rows. Paste them into a spreadsheet.');
      }
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _import(DataKind kind) async {
    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['csv', 'txt']);
    if (picked.isEmpty || !mounted) return;
    setState(() => _busy = kind);
    try {
      final text = utf8.decode(await picked.first.readAsBytes(), allowMalformed: true);
      final preview = await shop.import(kind, text, commit: false);
      if (!mounted) return;
      final go = await _confirm(kind, preview);
      if (go != true || !mounted) return;
      final saved = await shop.import(kind, text, commit: true);
      await app.refresh();
      _say('Imported ${saved.ready} ${saved.ready == 1 ? 'row' : 'rows'}'
          '${saved.skipped > 0 ? ', skipped ${saved.skipped}' : ''}.');
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<bool?> _confirm(DataKind kind, ImportResult preview) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (sheet) {
        final p = sheet.palette;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.75,
          builder: (_, scroll) => ListView(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            children: [
              Semantics(
                header: true,
                child: Text('Check before importing', style: TextStyle(fontSize: 22, color: p.text)),
              ),
              const SizedBox(height: 6),
              Text(
                '${preview.ready} ${preview.ready == 1 ? 'row is' : 'rows are'} ready'
                '${preview.skipped > 0 ? ', ${preview.skipped} will be skipped' : ''}. Nothing is saved yet.',
                style: TextStyle(color: p.muted, fontSize: BizType.readable),
              ),
              const SizedBox(height: 12),
              for (final row in preview.rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: BizCard(
                    padding: const EdgeInsets.all(10),
                    color: row.action == 'skip' ? p.errorLight : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Row ${row.line} · ${switch (row.action) {
                            'create' => kind == DataKind.products ? 'new product' : 'new record',
                            'update' => 'update',
                            _ => 'skipped',
                          }}',
                          style: TextStyle(color: p.muted, fontSize: BizType.readable),
                        ),
                        Text(row.summary, style: TextStyle(color: p.text, fontWeight: BizType.semibold)),
                        if (row.problem != null) Text(row.problem!, style: TextStyle(color: p.error)),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              BizButton(
                label: preview.ready == 0 ? 'Nothing to import' : 'Import ${preview.ready} ${preview.ready == 1 ? 'row' : 'rows'}',
                icon: BizIcons.check,
                expand: true,
                onPressed: preview.ready == 0 ? null : () => Navigator.of(sheet).pop(true),
              ),
              const SizedBox(height: 8),
              BizButton(
                label: 'Cancel',
                style: BizButtonStyle.secondary,
                expand: true,
                onPressed: () => Navigator.of(sheet).pop(false),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return BizScaffold(
      appState: app,
      summary: 'Import and export. Move your inventory and records in or out as CSV files.',
      body: Column(
        children: [
          PageHeader(
            title: 'Import and export',
            subtitle: 'CSV files for Excel or Google Sheets',
            onBack: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(BizSpacing.page, BizSpacing.page, BizSpacing.page, scrollBottomPadding(context)),
              children: [
                for (final kind in DataKind.values) ...[
                  GroupLabel(kind.label),
                  BizCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(_guides[kind]!, style: TextStyle(color: p.muted, fontSize: BizType.readable)),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: BizButton(
                                label: 'Export',
                                style: BizButtonStyle.secondary,
                                semanticLabel: 'Export ${kind.label.toLowerCase()} as a CSV file',
                                onPressed: _busy == null ? () => _export(kind) : null,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: BizButton(
                                label: _busy == kind ? 'Working…' : 'Import',
                                semanticLabel: 'Import ${kind.label.toLowerCase()} from a CSV file',
                                onPressed: _busy == null ? () => _import(kind) : null,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
