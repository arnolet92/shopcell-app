import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

import '../../core/theme.dart';
import '../../models/printer_config.dart';
import '../../models/produit_model.dart';
import '../../services/pdf_ticket_builder.dart';
import '../../services/printer_service.dart';
import '../../services/label_builder.dart';
import '../../services/ticket_builder.dart';
import '../../widgets/inline_field.dart';
import '../../widgets/printer_picker_sheet.dart';

/// Paramètres des imprimantes :
///  1. l'imprimante ticket ACTIVE (utilisée pour les tickets de vente,
///     d'échange et les étiquettes QR), avec tests et largeur du papier ;
///  2. "Mes imprimantes" : toutes les imprimantes enregistrées, un tap pour
///     changer d'imprimante à tout moment ;
///  3. ajout guidé d'une imprimante Bluetooth (appairées listées
///     automatiquement) ou WiFi ;
///  4. imprimante A4 (système Android).
class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  PrinterConfig? _active;
  List<PrinterConfig> _liste = [];

  // Ajout
  PrinterType _typeAjout = PrinterType.bluetooth;
  bool _papier80Ajout = false;
  final _ipController = TextEditingController();
  final _portController = TextEditingController(text: '9100');
  final _macController = TextEditingController();
  List<BluetoothInfo> _appairees = [];
  bool _recherche = false;
  bool _rechercheFaite = false;

  // Messages
  String? _message;
  bool _messageErreur = false;
  bool _test = false;

  // A4
  bool _a4Enabled = false;
  bool _testingA4 = false;
  String? _a4Message;
  bool _a4MessageIsError = false;

  @override
  void initState() {
    super.initState();
    _charger(rechercheAuto: true);
    _loadA4();
  }

  @override
  void dispose() {
    _ipController.dispose();
    _portController.dispose();
    _macController.dispose();
    super.dispose();
  }

  Future<void> _charger({bool rechercheAuto = false}) async {
    final active = await PrinterService.instance.config;
    final liste = await PrinterService.instance.imprimantes();
    if (!mounted) return;
    setState(() {
      _active = (active?.isConfigured ?? false) ? active : null;
      _liste = liste;
      if (_active != null) _typeAjout = _active!.type;
    });
    // Liste des imprimantes appairées chargée d'office si le Bluetooth est
    // prêt (sans demander d'autorisation à l'ouverture de l'écran).
    if (rechercheAuto && _typeAjout == PrinterType.bluetooth) {
      final pasPret = await PrinterService.instance.verifierBluetooth(demander: false);
      if (pasPret == null && mounted) _rechercher();
    }
  }

  void _info(String texte, {bool erreur = false}) {
    if (!mounted) return;
    setState(() {
      _message = texte;
      _messageErreur = erreur;
    });
  }

  // ---- Bluetooth : imprimantes appairées ----

  Future<void> _rechercher() async {
    setState(() {
      _recherche = true;
      _message = null;
    });
    final pasPret = await PrinterService.instance.verifierBluetooth();
    if (pasPret != null) {
      if (!mounted) return;
      setState(() => _recherche = false);
      _info(pasPret, erreur: true);
      return;
    }
    try {
      final devices = await PrinterService.instance.pairedBluetoothPrinters();
      if (!mounted) return;
      setState(() {
        _appairees = devices;
        _recherche = false;
        _rechercheFaite = true;
      });
      if (devices.isEmpty) {
        _info(
          "Aucun appareil appairé. Appairez d'abord l'imprimante dans Réglages > Bluetooth du téléphone "
          "(code souvent 0000 ou 1234), puis touchez « Rechercher ».",
          erreur: true,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _recherche = false);
      _info('Impossible de lister les appareils Bluetooth : $e', erreur: true);
    }
  }

  Future<void> _ajouter(PrinterConfig cfg) async {
    await PrinterService.instance.saveConfig(cfg);
    await _charger();
    if (!mounted) return;
    _info('« ${cfg.label} » est maintenant l\'imprimante active.');
    final tester = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.bgCard,
        title: const Text('Imprimante ajoutée', style: TextStyle(color: AppColors.textPrimary, fontSize: 16)),
        content: Text(
          '« ${cfg.label} » est l\'imprimante active. Imprimer un ticket de test pour vérifier ?',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Plus tard')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Imprimer un test', style: TextStyle(color: AppColors.green, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (tester == true) await _tester(cfg);
  }

  Future<void> _ajouterAppairee(BluetoothInfo d) async {
    final mac = PrinterConfig.normaliserMac(d.macAdress);
    if (mac == null) {
      _info('Adresse Bluetooth invalide : ${d.macAdress}', erreur: true);
      return;
    }
    await _ajouter(PrinterConfig(
      type: PrinterType.bluetooth,
      bluetoothMac: mac,
      bluetoothName: d.name.trim().isEmpty ? 'Imprimante $mac' : d.name.trim(),
      paper80: _papier80Ajout,
    ));
  }

  Future<void> _ajouterMacManuelle() async {
    final mac = PrinterConfig.normaliserMac(_macController.text);
    if (mac == null) {
      _info('Adresse invalide. Format attendu : 00:11:22:33:44:55 (Android) ou identifiant de type 8C3B2A10-1234-5678-9ABC-DEF012345678 (iPhone).', erreur: true);
      return;
    }
    await _ajouter(PrinterConfig(type: PrinterType.bluetooth, bluetoothMac: mac, bluetoothName: 'Imprimante $mac', paper80: _papier80Ajout));
    _macController.clear();
  }

  Future<void> _ajouterWifi() async {
    final ip = _ipController.text.trim();
    final ipOk = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(ip) && ip.split('.').every((p) => int.parse(p) <= 255);
    if (!ipOk) {
      _info('Adresse IP invalide (exemple : 192.168.1.100).', erreur: true);
      return;
    }
    final port = int.tryParse(_portController.text.trim()) ?? 9100;
    await _ajouter(PrinterConfig(type: PrinterType.wifi, wifiIp: ip, wifiPort: port, paper80: _papier80Ajout));
  }

  // ---- Imprimante active ----

  Future<void> _tester(PrinterConfig cfg, {bool qr = false}) async {
    setState(() {
      _test = true;
      _message = null;
    });
    List<int> bytes;
    try {
      if (qr) {
        bytes = await TicketBuilder.buildArticleQrLabel(ProduitModel.fromJson({
          'id_produits': 'TEST',
          'designation_produits': 'Étiquette de test',
          'num_serie': 'SN-TEST-0001',
          'prix_unitaire': 125000,
        }));
      } else {
        bytes = await TicketBuilder.buildTestTicket(cfg);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _test = false);
      _info('Préparation du ticket impossible : $e', erreur: true);
      return;
    }
    final result = await PrinterService.instance.printBytes(bytes, imprimante: cfg);
    if (!mounted) return;
    setState(() => _test = false);
    _info(
      result.success ? (qr ? 'Étiquette QR envoyée à ${cfg.label}.' : 'Ticket de test envoyé à ${cfg.label}.') : (result.message ?? "Échec de l'impression."),
      erreur: !result.success,
    );
  }

  Future<void> _majActive(PrinterConfig cfg) async {
    await PrinterService.instance.saveConfig(cfg);
    await _charger();
  }

  /// Calibrage TSPL : l'imprimante mesure les étiquettes et l'espace.
  Future<void> _calibrer(PrinterConfig cfg) async {
    setState(() {
      _test = true;
      _message = null;
    });
    final result = await PrinterService.instance.printBytes(LabelBuilder.calibrage(cfg), imprimante: cfg);
    if (!mounted) return;
    setState(() => _test = false);
    _info(
      result.success
          ? "Calibrage envoyé : l'imprimante fait défiler quelques étiquettes pour mesurer leur taille."
          : (result.message ?? 'Échec du calibrage.'),
      erreur: !result.success,
    );
  }

  Future<void> _changerPapier(bool papier80) async {
    final a = _active;
    if (a == null) return;
    await PrinterService.instance.saveConfig(a.copyWith(paper80: papier80));
    await _charger();
  }

  Future<void> _activer(PrinterConfig c) async {
    await PrinterService.instance.saveConfig(c);
    await _charger();
    _info('« ${c.label} » est maintenant l\'imprimante active.');
  }

  Future<void> _supprimer(PrinterConfig c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.bgCard,
        title: const Text('Retirer cette imprimante ?', style: TextStyle(color: AppColors.textPrimary, fontSize: 16)),
        content: Text(c.label, style: const TextStyle(color: AppColors.textSecondary)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Retirer', style: TextStyle(color: AppColors.red))),
        ],
      ),
    );
    if (ok != true) return;
    await PrinterService.instance.supprimer(c);
    await _charger();
  }

  // ---- A4 ----

  Future<void> _loadA4() async {
    final enabled = await PrinterService.instance.isA4Enabled;
    if (!mounted) return;
    setState(() => _a4Enabled = enabled);
  }

  Future<void> _toggleA4(bool value) async {
    setState(() => _a4Enabled = value);
    await PrinterService.instance.setA4Enabled(value);
  }

  Future<void> _testPrintA4({bool partager = false}) async {
    setState(() {
      _testingA4 = true;
      _a4Message = null;
    });
    final doc = await PdfTicketBuilder.buildSaleReceiptA4(
      shopName: 'ShopCell',
      numeroFacture: 'TEST-0001',
      clientNom: 'Client de test',
      lines: const [],
      total: 0,
    );
    final result = partager
        ? await PrinterService.instance.sharePdf(doc, filename: 'test_a4.pdf')
        : await PrinterService.instance.printPdf(doc, docName: 'Test A4');
    if (!mounted) return;
    setState(() {
      _testingA4 = false;
      if (!partager) {
        _a4Message = result.success ? 'Document envoyé à l\'imprimante.' : result.message;
        _a4MessageIsError = !result.success;
      } else if (!result.success && result.message != null) {
        _a4Message = result.message;
        _a4MessageIsError = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final active = _active;
    final enregistrees = _liste.map((c) => c.id).toSet();
    return Scaffold(
      backgroundColor: AppColors.bgDeep,
      appBar: AppBar(
        backgroundColor: AppColors.bgCard,
        elevation: 0,
        title: Text('Imprimantes', style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16, color: AppColors.textPrimary)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
          children: [
            // ── 1. Imprimante active
            const _Titre(icon: Icons.print_rounded, texte: 'Imprimante ticket active'),
            const SizedBox(height: 4),
            Text('Utilisée pour les tickets de vente, d\'échange et les étiquettes QR des articles.',
                style: GoogleFonts.inter(fontSize: 11.5, color: AppColors.textMuted)),
            const SizedBox(height: 10),
            if (active == null)
              _Carte(
                child: Row(
                  children: [
                    const Icon(Icons.print_disabled_rounded, color: AppColors.textMuted),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('Aucune imprimante active. Ajoutez-en une ci-dessous.',
                          style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary)),
                    ),
                  ],
                ),
              )
            else
              _Carte(
                accent: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(active.type == PrinterType.bluetooth ? Icons.bluetooth_connected_rounded : Icons.wifi_rounded,
                            color: AppColors.accentLight),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(active.label,
                                  style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
                              Text(active.details, style: GoogleFonts.inter(fontSize: 11.5, color: AppColors.textMuted)),
                            ],
                          ),
                        ),
                        if (_liste.length > 1)
                          TextButton(
                            onPressed: () async {
                              await showPrinterPicker(context);
                              await _charger();
                            },
                            child: const Text('Changer', style: TextStyle(color: AppColors.accentLight)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text('Type de papier', style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary)),
                    const SizedBox(height: 6),
                    _Segments(
                      options: const ['Ticket continu', 'Étiquettes (autocollants)'],
                      index: active.etiquette ? 1 : 0,
                      onChanged: (i) => _majActive(active.copyWith(etiquette: i == 1)),
                    ),
                    const SizedBox(height: 12),
                    if (!active.etiquette)
                      Row(
                        children: [
                          Text('Largeur', style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary)),
                          const SizedBox(width: 10),
                          _ChoixPapier(papier80: active.paper80, onChanged: _changerPapier),
                        ],
                      )
                    else
                      _ReglagesEtiquette(
                        key: ValueKey('etq-${active.id}'),
                        cfg: active,
                        onChanged: _majActive,
                        onCalibrer: active.langage == LangageEtiquette.tspl ? () => _calibrer(active) : null,
                        occupe: _test,
                      ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        if (!active.etiquette) ...[
                          Expanded(
                            child: _Bouton(
                              icon: Icons.receipt_long_rounded,
                              label: 'Ticket de test',
                              loading: _test,
                              onPressed: () => _tester(active),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: _Bouton(
                            icon: Icons.qr_code_2_rounded,
                            label: active.etiquette ? 'Étiquette de test' : 'QR de test',
                            loading: _test,
                            onPressed: () => _tester(active, qr: true),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            if (_message != null) ...[
              const SizedBox(height: 12),
              _Message(texte: _message!, erreur: _messageErreur),
            ],

            // ── 2. Mes imprimantes
            if (_liste.isNotEmpty) ...[
              const SizedBox(height: 26),
              const _Titre(icon: Icons.devices_rounded, texte: 'Mes imprimantes'),
              const SizedBox(height: 4),
              Text('Touchez une imprimante pour l\'utiliser.', style: GoogleFonts.inter(fontSize: 11.5, color: AppColors.textMuted)),
              const SizedBox(height: 10),
              for (final c in _liste)
                PrinterTile(
                  imprimante: c,
                  active: active?.id == c.id,
                  onTap: () => _activer(c),
                  trailing: IconButton(
                    tooltip: 'Retirer',
                    icon: const Icon(Icons.delete_outline_rounded, size: 19, color: AppColors.textMuted),
                    onPressed: () => _supprimer(c),
                  ),
                ),
            ],

            // ── 3. Ajouter une imprimante
            const SizedBox(height: 26),
            const _Titre(icon: Icons.add_circle_outline_rounded, texte: 'Ajouter une imprimante'),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _TypeChip(
                    icon: Icons.bluetooth_rounded,
                    label: 'Bluetooth',
                    selected: _typeAjout == PrinterType.bluetooth,
                    onTap: () {
                      setState(() => _typeAjout = PrinterType.bluetooth);
                      if (!_rechercheFaite) _rechercher();
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _TypeChip(
                    icon: Icons.wifi_rounded,
                    label: 'WiFi',
                    selected: _typeAjout == PrinterType.wifi,
                    onTap: () => setState(() => _typeAjout = PrinterType.wifi),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text('Papier', style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary)),
                const SizedBox(width: 10),
                _ChoixPapier(papier80: _papier80Ajout, onChanged: (v) => setState(() => _papier80Ajout = v)),
              ],
            ),
            const SizedBox(height: 14),
            if (_typeAjout == PrinterType.bluetooth) ...[
              _Carte(
                child: Text(
                  '1. Allumez l\'imprimante.\n'
                  '2. Appairez-la dans Réglages > Bluetooth du téléphone (code souvent 0000 ou 1234).\n'
                  '3. Touchez « Rechercher », puis touchez l\'imprimante pour l\'utiliser.',
                  style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary, height: 1.5),
                ),
              ),
              const SizedBox(height: 10),
              _Bouton(
                icon: Icons.bluetooth_searching_rounded,
                label: 'Rechercher les imprimantes appairées',
                loading: _recherche,
                onPressed: _rechercher,
              ),
              const SizedBox(height: 10),
              for (final d in _appairees)
                _AppareilTile(
                  nom: d.name,
                  mac: d.macAdress,
                  dejaEnregistree: enregistrees.contains('bt:${PrinterConfig.normaliserMac(d.macAdress) ?? d.macAdress.toUpperCase()}'),
                  onTap: () => _ajouterAppairee(d),
                ),
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text('L\'imprimante n\'apparaît pas ? Saisir son adresse',
                      style: GoogleFonts.inter(fontSize: 12.5, color: AppColors.textSecondary)),
                  iconColor: AppColors.textSecondary,
                  collapsedIconColor: AppColors.textMuted,
                  children: [
                    InlineField(label: 'Adresse Bluetooth (MAC ou identifiant iPhone)', controller: _macController, prefixIcon: Icons.bluetooth_rounded),
                    const SizedBox(height: 4),
                    Text("Visible dans Réglages > Bluetooth (roue dentée à côté de l'imprimante appairée).",
                        style: GoogleFonts.inter(fontSize: 10.5, color: AppColors.textMuted)),
                    const SizedBox(height: 10),
                    _Bouton(icon: Icons.add_rounded, label: 'Ajouter cette imprimante', onPressed: _ajouterMacManuelle),
                    const SizedBox(height: 6),
                  ],
                ),
              ),
            ] else ...[
              InlineField(label: 'Adresse IP de l\'imprimante', controller: _ipController, prefixIcon: Icons.router_rounded, keyboardType: TextInputType.number),
              const SizedBox(height: 14),
              InlineField(label: 'Port', controller: _portController, prefixIcon: Icons.numbers_rounded, keyboardType: TextInputType.number),
              const SizedBox(height: 6),
              Text("Le téléphone et l'imprimante doivent être sur le même réseau WiFi. L'adresse IP s'imprime souvent en maintenant le bouton FEED à l'allumage.",
                  style: GoogleFonts.inter(fontSize: 10.5, color: AppColors.textMuted, height: 1.4)),
              const SizedBox(height: 12),
              _Bouton(icon: Icons.add_rounded, label: 'Ajouter cette imprimante', onPressed: _ajouterWifi),
            ],

            // ── 4. Imprimante A4
            const SizedBox(height: 30),
            const Divider(color: AppColors.border),
            const SizedBox(height: 18),
            const _Titre(icon: Icons.description_rounded, texte: 'Imprimante A4 (feuille)'),
            const SizedBox(height: 6),
            Text(
              "Pour une imprimante classique (jet d'encre/laser, ex: Canon G3800), pas une imprimante ticket. "
              "L'impression passe par le système Android : vérifiez qu'un service d'impression (Mopria, ou l'app du fabricant) est installé et que l'imprimante est sur le même réseau WiFi.",
              style: GoogleFonts.inter(fontSize: 12, color: AppColors.textMuted, height: 1.4),
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Proposer l\'impression A4 après une vente', style: GoogleFonts.inter(fontSize: 13, color: AppColors.textPrimary)),
              value: _a4Enabled,
              activeThumbColor: AppColors.accent,
              onChanged: _toggleA4,
            ),
            if (_a4Message != null) ...[
              const SizedBox(height: 8),
              _Message(texte: _a4Message!, erreur: _a4MessageIsError),
            ],
            const SizedBox(height: 10),
            _Bouton(icon: Icons.print_rounded, label: 'Imprimer un document A4 de test', loading: _testingA4, onPressed: () => _testPrintA4()),
            const SizedBox(height: 10),
            Text("L'imprimante n'apparaît pas dans la liste ? Essayez plutôt :", style: GoogleFonts.inter(fontSize: 11.5, color: AppColors.textMuted)),
            const SizedBox(height: 8),
            _Bouton(
              icon: Icons.share_rounded,
              label: 'Partager le PDF (autre application)',
              discret: true,
              onPressed: _testingA4 ? null : () => _testPrintA4(partager: true),
            ),
          ],
        ),
      ),
    );
  }
}

class _Titre extends StatelessWidget {
  const _Titre({required this.icon, required this.texte});
  final IconData icon;
  final String texte;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppColors.accentLight),
        const SizedBox(width: 8),
        Flexible(
          child: Text(texte, style: GoogleFonts.inter(fontWeight: FontWeight.w800, fontSize: 14.5, color: AppColors.textPrimary)),
        ),
      ],
    );
  }
}

class _Carte extends StatelessWidget {
  const _Carte({required this.child, this.accent = false});
  final Widget child;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent ? AppColors.accentGlow.withValues(alpha: 0.12) : AppColors.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent ? AppColors.borderAccent : AppColors.border),
      ),
      child: child,
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.texte, required this.erreur});
  final String texte;
  final bool erreur;

  @override
  Widget build(BuildContext context) {
    final c = erreur ? AppColors.red : AppColors.green;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(erreur ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded, size: 18, color: c),
          const SizedBox(width: 8),
          Expanded(child: Text(texte, style: GoogleFonts.inter(fontSize: 12.5, color: AppColors.textPrimary, height: 1.35))),
        ],
      ),
    );
  }
}

class _Bouton extends StatelessWidget {
  const _Bouton({required this.icon, required this.label, required this.onPressed, this.loading = false, this.discret = false});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final bool discret;

  @override
  Widget build(BuildContext context) {
    final c = discret ? AppColors.textSecondary : AppColors.accentLight;
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: loading ? null : onPressed,
        icon: loading
            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accentLight))
            : Icon(icon, size: 18, color: c),
        label: Text(label, textAlign: TextAlign.center, style: TextStyle(color: c)),
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: discret ? AppColors.border : AppColors.borderAccent),
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
    );
  }
}

class _ChoixPapier extends StatelessWidget {
  const _ChoixPapier({required this.papier80, required this.onChanged});
  final bool papier80;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget choix(String label, bool valeur) {
      final sel = papier80 == valeur;
      return InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => onChanged(valeur),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: sel ? AppColors.accentGlow : Colors.transparent,
            border: Border.all(color: sel ? AppColors.borderAccent : AppColors.border),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(label,
              style: GoogleFonts.inter(fontSize: 12, fontWeight: sel ? FontWeight.w700 : FontWeight.w500, color: sel ? AppColors.accentLight : AppColors.textSecondary)),
        ),
      );
    }

    return Row(mainAxisSize: MainAxisSize.min, children: [choix('58 mm', false), const SizedBox(width: 8), choix('80 mm', true)]);
  }
}

class _AppareilTile extends StatelessWidget {
  const _AppareilTile({required this.nom, required this.mac, required this.dejaEnregistree, required this.onTap});
  final String nom;
  final String mac;
  final bool dejaEnregistree;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.bgElevated,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                const Icon(Icons.bluetooth_rounded, color: AppColors.blue, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(nom.trim().isEmpty ? 'Appareil sans nom' : nom,
                          style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                      Text(mac, style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted)),
                    ],
                  ),
                ),
                Text(dejaEnregistree ? 'Utiliser' : 'Ajouter',
                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.accentLight)),
                const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.accentLight),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TypeChip extends StatelessWidget {
  const _TypeChip({required this.icon, required this.label, required this.selected, required this.onTap});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.accentGlow : AppColors.bgCard,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? AppColors.borderAccent : AppColors.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: selected ? AppColors.accentLight : AppColors.textSecondary, size: 19),
              const SizedBox(width: 8),
              Flexible(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: selected ? AppColors.accentLight : AppColors.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Choix exclusif (ex. Ticket continu / Étiquettes).
class _Segments extends StatelessWidget {
  const _Segments({required this.options, required this.index, required this.onChanged});
  final List<String> options;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: AppColors.bgDeep, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.border)),
      child: Row(
        children: [
          for (var i = 0; i < options.length; i++)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
                  decoration: BoxDecoration(
                    color: i == index ? AppColors.accentGlow : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: i == index ? AppColors.borderAccent : Colors.transparent),
                  ),
                  child: Text(
                    options[i],
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: i == index ? FontWeight.w700 : FontWeight.w500,
                      color: i == index ? AppColors.accentLight : AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Réglages du papier en étiquettes : format (préréglages ou sur mesure),
/// espace entre étiquettes, langage de l'imprimante, sens, aperçu en direct
/// de la mise en page automatique et calibrage.
class _ReglagesEtiquette extends StatefulWidget {
  const _ReglagesEtiquette({super.key, required this.cfg, required this.onChanged, this.onCalibrer, this.occupe = false});
  final PrinterConfig cfg;
  final ValueChanged<PrinterConfig> onChanged;
  final VoidCallback? onCalibrer;
  final bool occupe;

  @override
  State<_ReglagesEtiquette> createState() => _ReglagesEtiquetteState();
}

class _ReglagesEtiquetteState extends State<_ReglagesEtiquette> {
  static const formats = [(40, 30), (50, 30), (50, 25), (58, 40), (60, 40), (30, 20), (40, 60)];
  late final _l = TextEditingController(text: '${widget.cfg.largeurMm}');
  late final _h = TextEditingController(text: '${widget.cfg.hauteurMm}');
  late final _e = TextEditingController(text: '${widget.cfg.espaceMm}');

  @override
  void didUpdateWidget(covariant _ReglagesEtiquette old) {
    super.didUpdateWidget(old);
    void maj(TextEditingController c, int v) {
      if (int.tryParse(c.text) != v) c.text = '$v';
    }

    maj(_l, widget.cfg.largeurMm);
    maj(_h, widget.cfg.hauteurMm);
    maj(_e, widget.cfg.espaceMm);
  }

  @override
  void dispose() {
    _l.dispose();
    _h.dispose();
    _e.dispose();
    super.dispose();
  }

  void _appliquerSaisie() {
    final l = int.tryParse(_l.text.trim());
    final h = int.tryParse(_h.text.trim());
    final e = int.tryParse(_e.text.trim());
    if (l == null || h == null || e == null) return;
    final cfg = widget.cfg;
    final n = cfg.copyWith(largeurMm: l.clamp(15, 110), hauteurMm: h.clamp(10, 150), espaceMm: e.clamp(0, 10));
    if (n.largeurMm == cfg.largeurMm && n.hauteurMm == cfg.hauteurMm && n.espaceMm == cfg.espaceMm) return;
    widget.onChanged(n);
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.cfg;
    final apercu = LabelBuilder.apercuPng(
      ContenuEtiquette(qr: '4821', titre: 'iPhone 15 Pro Max', details: '256Go - MU773', serie: 'S/N F17FM3WZ0DXR', prix: '4 480 000 Ar'),
      cfg,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text("Format de l'étiquette (largeur × hauteur, mm)", style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (l, h) in formats)
              _Puce(
                label: '$l × $h',
                actif: cfg.largeurMm == l && cfg.hauteurMm == h,
                onTap: () => widget.onChanged(cfg.copyWith(largeurMm: l, hauteurMm: h)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _ChampMm(label: 'Largeur', controller: _l, onDone: _appliquerSaisie)),
            const SizedBox(width: 8),
            Expanded(child: _ChampMm(label: 'Hauteur', controller: _h, onDone: _appliquerSaisie)),
            const SizedBox(width: 8),
            Expanded(child: _ChampMm(label: 'Espace', controller: _e, onDone: _appliquerSaisie)),
          ],
        ),
        const SizedBox(height: 12),
        Text("Langage de l'imprimante", style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        _Segments(
          options: const ["TSPL (imprimante d'étiquettes)", 'ESC/POS (imprimante ticket)'],
          index: cfg.langage == LangageEtiquette.tspl ? 0 : 1,
          onChanged: (i) => widget.onChanged(cfg.copyWith(langage: i == 0 ? LangageEtiquette.tspl : LangageEtiquette.escpos)),
        ),
        const SizedBox(height: 4),
        Text(
          cfg.langage == LangageEtiquette.tspl
              ? "La plupart des imprimantes d'étiquettes Bluetooth (Xprinter XP-365B, TSC...) : l'imprimante se cale sur l'espace entre deux autocollants."
              : "Imprimante ticket réglée en mode étiquette : avance au début de l'autocollant suivant après chaque étiquette.",
          style: GoogleFonts.inter(fontSize: 10.5, color: AppColors.textMuted, height: 1.4),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text("Retourner l'étiquette (imprimée à l'envers)", style: GoogleFonts.inter(fontSize: 12.5, color: AppColors.textPrimary)),
          value: cfg.retourner,
          activeThumbColor: AppColors.accent,
          onChanged: (v) => widget.onChanged(cfg.copyWith(retourner: v)),
        ),
        Text('Aperçu (mise en page automatique)', style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        Center(
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8), boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 4)),
            ]),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260, maxHeight: 220),
              child: Image.memory(apercu, filterQuality: FilterQuality.none, gaplessPlayback: true),
            ),
          ),
        ),
        if (widget.onCalibrer != null) ...[
          const SizedBox(height: 10),
          _Bouton(
            icon: Icons.straighten_rounded,
            label: 'Calibrer les étiquettes',
            loading: widget.occupe,
            discret: true,
            onPressed: widget.onCalibrer,
          ),
        ],
      ],
    );
  }
}

class _Puce extends StatelessWidget {
  const _Puce({required this.label, required this.actif, required this.onTap});
  final String label;
  final bool actif;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: actif ? AppColors.accentGlow : Colors.transparent,
          border: Border.all(color: actif ? AppColors.borderAccent : AppColors.border),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(label,
            style: GoogleFonts.inter(
                fontSize: 12, fontWeight: actif ? FontWeight.w700 : FontWeight.w500, color: actif ? AppColors.accentLight : AppColors.textSecondary)),
      ),
    );
  }
}

class _ChampMm extends StatelessWidget {
  const _ChampMm({required this.label, required this.controller, required this.onDone});
  final String label;
  final TextEditingController controller;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (f) {
        if (!f) onDone();
      },
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => onDone(),
        style: GoogleFonts.inter(fontSize: 13, color: AppColors.textPrimary),
        decoration: InputDecoration(
          isDense: true,
          labelText: label,
          suffixText: 'mm',
          labelStyle: GoogleFonts.inter(fontSize: 11.5, color: AppColors.textMuted),
          suffixStyle: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted),
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.borderAccent)),
        ),
      ),
    );
  }
}
