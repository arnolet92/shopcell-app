import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../core/theme.dart';
import '../models/printer_config.dart';
import '../screens/settings/printer_settings_screen.dart';
import '../services/printer_service.dart';

/// Choix rapide de l'imprimante ticket, depuis n'importe quel écran
/// d'impression (QR article, ticket de vente...) : liste des imprimantes
/// enregistrées, un tap rend active la sélection ; "Ajouter / gérer" ouvre
/// Paramètres > Imprimante. Retourne l'imprimante active à la fermeture
/// (null si aucune).
Future<PrinterConfig?> showPrinterPicker(BuildContext context, {String? message}) async {
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.bgCard,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (_) => _PrinterPickerSheet(message: message),
  );
  return PrinterService.instance.config;
}

class _PrinterPickerSheet extends StatefulWidget {
  const _PrinterPickerSheet({this.message});
  final String? message;

  @override
  State<_PrinterPickerSheet> createState() => _PrinterPickerSheetState();
}

class _PrinterPickerSheetState extends State<_PrinterPickerSheet> {
  List<PrinterConfig> _liste = [];
  PrinterConfig? _active;
  bool _chargement = true;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    final liste = await PrinterService.instance.imprimantes();
    final active = await PrinterService.instance.config;
    if (!mounted) return;
    setState(() {
      _liste = liste;
      _active = active;
      _chargement = false;
    });
  }

  Future<void> _choisir(PrinterConfig c) async {
    await PrinterService.instance.saveConfig(c);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _gerer() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PrinterSettingsScreen()));
    await _charger();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(4))),
            ),
            const SizedBox(height: 16),
            Text('Choisir l\'imprimante', style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
            if (widget.message != null) ...[
              const SizedBox(height: 10),
              _Bandeau(texte: widget.message!),
            ],
            const SizedBox(height: 14),
            if (_chargement)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator(color: AppColors.accentLight)),
              )
            else if (_liste.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'Aucune imprimante enregistrée pour le moment.',
                  style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary),
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.45),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final c in _liste)
                      PrinterTile(
                        imprimante: c,
                        active: _active?.id == c.id,
                        onTap: () => _choisir(c),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _gerer,
                icon: const Icon(Icons.add_rounded, size: 18, color: AppColors.accentLight),
                label: const Text('Ajouter / gérer les imprimantes', style: TextStyle(color: AppColors.accentLight)),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppColors.borderAccent),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bandeau extends StatelessWidget {
  const _Bandeau({required this.texte});
  final String texte;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.red.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.red.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded, size: 18, color: AppColors.red),
          const SizedBox(width: 8),
          Expanded(child: Text(texte, style: GoogleFonts.inter(fontSize: 12.5, color: AppColors.textPrimary, height: 1.35))),
        ],
      ),
    );
  }
}

/// Ligne d'imprimante (icône du type, nom, détails, badge "Active").
class PrinterTile extends StatelessWidget {
  const PrinterTile({super.key, required this.imprimante, required this.active, required this.onTap, this.trailing});
  final PrinterConfig imprimante;
  final bool active;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final bt = imprimante.type == PrinterType.bluetooth;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: active ? AppColors.accentGlow : AppColors.bgElevated,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: active ? AppColors.borderAccent : AppColors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: (bt ? AppColors.blue : AppColors.green).withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(bt ? Icons.bluetooth_rounded : Icons.wifi_rounded, size: 19, color: bt ? AppColors.blue : AppColors.green),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(imprimante.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                      const SizedBox(height: 2),
                      Text(imprimante.details,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted)),
                    ],
                  ),
                ),
                if (active)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: AppColors.green.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
                    child: Text('Active', style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppColors.green)),
                  ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
