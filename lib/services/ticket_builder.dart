import 'dart:convert';
import 'dart:typed_data';

import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:image/image.dart' as img;
import 'package:qr/qr.dart';

import '../models/payment_split.dart';
import '../models/printer_config.dart';
import '../models/produit_model.dart';
import '../models/receipt_line.dart';
import 'label_builder.dart';
import 'printer_service.dart';

/// Texte de ticket en ASCII pur : les imprimantes thermiques n'ont pas
/// toutes la même table de caractères (é imprimé "Θ" sur une table PC437),
/// et la bibliothèque ESC/POS plantait sur tout caractère hors Latin-1
/// (logo Apple de " Watch", "→", "œ", emoji...) — l'impression échouait
/// alors sans message. Accents retirés, symboles remplacés, le reste ignoré.
String ticketAscii(String s) {
  const table = {
    'à': 'a', 'â': 'a', 'ä': 'a', 'á': 'a', 'ã': 'a', 'å': 'a', 'À': 'A', 'Â': 'A', 'Ä': 'A', 'Á': 'A', 'Ã': 'A', 'Å': 'A',
    'ç': 'c', 'Ç': 'C', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'É': 'E', 'È': 'E', 'Ê': 'E', 'Ë': 'E',
    'î': 'i', 'ï': 'i', 'í': 'i', 'ì': 'i', 'Î': 'I', 'Ï': 'I', 'Í': 'I', 'Ì': 'I',
    'ô': 'o', 'ö': 'o', 'ó': 'o', 'ò': 'o', 'õ': 'o', 'ø': 'o', 'Ô': 'O', 'Ö': 'O', 'Ó': 'O', 'Ò': 'O', 'Õ': 'O', 'Ø': 'O',
    'ù': 'u', 'û': 'u', 'ü': 'u', 'ú': 'u', 'Ù': 'U', 'Û': 'U', 'Ü': 'U', 'Ú': 'U',
    'ÿ': 'y', 'ý': 'y', 'Ý': 'Y', 'ñ': 'n', 'Ñ': 'N', 'œ': 'oe', 'Œ': 'OE', 'æ': 'ae', 'Æ': 'AE', 'ß': 'ss',
    '°': 'o', '’': "'", '‘': "'", '´': "'", '`': "'", '“': '"', '”': '"', '«': '"', '»': '"',
    '–': '-', '—': '-', '…': '...', '€': 'EUR', '→': '->', '←': '<-', '•': '*', '·': '.', '×': 'x',
    ' ': ' ', ' ': ' ',
  };
  final buf = StringBuffer();
  for (final r in s.runes) {
    final ch = String.fromCharCode(r);
    if (r < 128) {
      buf.write(ch);
    } else {
      final t = table[ch];
      if (t != null) buf.write(t);
    }
  }
  return buf.toString();
}

class _TicketEncoder extends Converter<String, List<int>> {
  const _TicketEncoder();
  @override
  Uint8List convert(String input) => Uint8List.fromList(ticketAscii(input).codeUnits);
}

class _TicketDecoder extends Converter<List<int>, String> {
  const _TicketDecoder();
  @override
  String convert(List<int> input) => String.fromCharCodes(input);
}

class _TicketCodec extends Codec<String, List<int>> {
  const _TicketCodec();
  @override
  Converter<String, List<int>> get encoder => const _TicketEncoder();
  @override
  Converter<List<int>, String> get decoder => const _TicketDecoder();
}

/// Génère les tickets ESC/POS (reçu de vente, étiquette QR article, ticket
/// de test) envoyés à `PrinterService`. Largeur du papier (58 ou 80 mm)
/// selon l'imprimante active (Paramètres > Imprimante).
class TicketBuilder {
  static String _money(double v) => '${v.toStringAsFixed(0)} Ar';

  static Future<Generator> _generator({PrinterConfig? imprimante}) async {
    final cfg = imprimante ?? await PrinterService.instance.config;
    final profile = await CapabilityProfile.load();
    return Generator(cfg?.paper80 == true ? PaperSize.mm80 : PaperSize.mm58, profile, codec: const _TicketCodec());
  }

  static Future<bool> _papier80({PrinterConfig? imprimante}) async =>
      (imprimante ?? await PrinterService.instance.config)?.paper80 == true;

  /// QR code dessiné en image (raster "GS v 0") plutôt qu'avec la commande
  /// QR native ESC/POS, que beaucoup d'imprimantes Bluetooth bon marché ne
  /// gèrent pas (rien ne s'imprimait à la place du QR). Largeur multiple de
  /// 8 points (sinon la conversion raster de la bibliothèque efface l'image).
  static img.Image qrImage(String data, {int cible = 240}) {
    final qr = QrImage(QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
    final n = qr.moduleCount;
    const marge = 4;
    final total = n + 2 * marge;
    final echelle = (cible / total).floor().clamp(3, 12);
    final cote = total * echelle;
    final largeur = ((cote + 7) ~/ 8) * 8;
    final image = img.Image(width: largeur, height: cote);
    img.fill(image, color: img.ColorRgb8(255, 255, 255));
    final dx = (largeur - cote) ~/ 2;
    final noir = img.ColorRgb8(0, 0, 0);
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        if (!qr.isDark(r, c)) continue;
        final x = dx + (c + marge) * echelle;
        final y = (r + marge) * echelle;
        img.fillRect(image, x1: x, y1: y, x2: x + echelle - 1, y2: y + echelle - 1, color: noir);
      }
    }
    return image;
  }

  /// Ticket de test (Paramètres > Imprimante) : texte, accents et QR, pour
  /// vérifier d'un coup la connexion, la largeur du papier et le QR.
  static Future<List<int>> buildTestTicket(PrinterConfig imprimante) async {
    final generator = await _generator(imprimante: imprimante);
    final now = DateTime.now();
    final date = '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final bytes = <int>[];
    bytes.addAll(generator.reset());
    bytes.addAll(generator.text('ShopCell', styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2, width: PosTextSize.size2)));
    bytes.addAll(generator.text("TEST D'IMPRESSION", styles: const PosStyles(align: PosAlign.center, bold: true)));
    bytes.addAll(generator.hr());
    bytes.addAll(generator.text('Imprimante : ${imprimante.label}'));
    bytes.addAll(generator.text(imprimante.details));
    bytes.addAll(generator.text(date));
    bytes.addAll(generator.hr());
    bytes.addAll(generator.row([
      PosColumn(text: 'Article test', width: 7),
      PosColumn(text: _money(125000), width: 5, styles: const PosStyles(align: PosAlign.right)),
    ]));
    bytes.addAll(generator.feed(1));
    bytes.addAll(generator.imageRaster(qrImage('TEST-SHOPCELL', cible: imprimante.paper80 ? 300 : 220)));
    bytes.addAll(generator.text('QR de test', styles: const PosStyles(align: PosAlign.center)));
    bytes.addAll(generator.feed(1));
    bytes.addAll(generator.text('Impression OK', styles: const PosStyles(align: PosAlign.center, bold: true)));
    bytes.addAll(generator.feed(3));
    bytes.addAll(generator.cut());
    return bytes;
  }

  static Future<List<int>> buildSaleReceipt({
    required String shopName,
    String? shopAddress,
    String? shopLieu,
    String? shopNif,
    String? shopStat,
    String? shopRcs,
    String? shopPhone,
    String? shopEmail,
    required String cashierName,
    required List<ReceiptLine> lines,
    required double total,
    List<PaymentSplit>? paiements,
    String? clientName,
    String? clientPrenom,
    String? clientTelephone,
    String? numeroFacture,
    String? dateFacture,
    /// Devis non fiscal (bouton "Proforma") : bandeau "*** PROFORMA ***" en
    /// tête de ticket — pas de filigrane possible en ESC/POS brut.
    bool isProforma = false,
  }) async {
    final generator = await _generator();
    final now = DateTime.now();
    final dateStr = dateFacture ??
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year} '
            '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final bytes = <int>[...generator.reset()];

    if (isProforma) {
      bytes.addAll(generator.text('*** PROFORMA ***', styles: const PosStyles(align: PosAlign.center, bold: true)));
    }
    bytes.addAll(generator.text(
      shopName,
      styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2, width: PosTextSize.size2),
    ));
    // Même ordre que application/views/ticket/_entete.php côté web :
    // adresse, lieu, nif, stat, rcs, telephone, email.
    for (final line in [shopAddress, shopLieu, shopNif, shopStat, shopRcs, shopPhone, shopEmail]) {
      if (line != null && line.trim().isNotEmpty) {
        bytes.addAll(generator.text(line, styles: const PosStyles(align: PosAlign.center)));
      }
    }
    bytes.addAll(generator.hr());
    if (numeroFacture != null && numeroFacture.trim().isNotEmpty) {
      bytes.addAll(generator.text('Facture N° : $numeroFacture', styles: const PosStyles(bold: true)));
    }
    bytes.addAll(generator.text(dateStr));
    bytes.addAll(generator.text('Caissier : $cashierName'));
    final clientComplet = [clientName, clientPrenom].where((s) => s != null && s.trim().isNotEmpty).join(' ');
    if (clientComplet.isNotEmpty) {
      bytes.addAll(generator.text('Client : $clientComplet'));
    }
    if (clientTelephone != null && clientTelephone.trim().isNotEmpty) {
      bytes.addAll(generator.text('Tél : $clientTelephone'));
    }
    bytes.addAll(generator.hr());

    for (final line in lines) {
      bytes.addAll(generator.text(line.designation, styles: const PosStyles(bold: true)));
      bytes.addAll(generator.row([
        PosColumn(text: '${line.qte.toStringAsFixed(line.qte == line.qte.roundToDouble() ? 0 : 2)} x ${_money(line.prixUnitaire)}', width: 7),
        PosColumn(text: _money(line.total), width: 5, styles: const PosStyles(align: PosAlign.right)),
      ]));
    }

    bytes.addAll(generator.hr());
    bytes.addAll(generator.row([
      PosColumn(text: 'TOTAL', width: 6, styles: const PosStyles(bold: true)),
      PosColumn(text: _money(total), width: 6, styles: const PosStyles(align: PosAlign.right, bold: true)),
    ]));
    if (paiements != null && paiements.isNotEmpty) {
      final montantDonne = paiements.fold(0.0, (sum, p) => sum + p.montant);
      for (final p in paiements) {
        bytes.addAll(generator.row([
          PosColumn(text: 'Paiement (${p.typeLabel})', width: 7),
          PosColumn(text: _money(p.montant), width: 5, styles: const PosStyles(align: PosAlign.right)),
        ]));
      }
      bytes.addAll(generator.row([
        PosColumn(text: 'Montant donné', width: 6),
        PosColumn(text: _money(montantDonne), width: 6, styles: const PosStyles(align: PosAlign.right)),
      ]));
      // "Rendu" si le client a payé plus que le total (monnaie à lui rendre),
      // "Reste à payer" s'il a payé moins (crédit) — jamais les deux, et
      // jamais un montant négatif affiché comme si c'était de la monnaie.
      final diff = montantDonne - total;
      if (diff > 0.01) {
        bytes.addAll(generator.row([
          PosColumn(text: 'Rendu', width: 6, styles: const PosStyles(bold: true)),
          PosColumn(text: _money(diff), width: 6, styles: const PosStyles(align: PosAlign.right, bold: true)),
        ]));
      } else if (diff < -0.01) {
        bytes.addAll(generator.row([
          PosColumn(text: 'Reste à payer', width: 6, styles: const PosStyles(bold: true)),
          PosColumn(text: _money(-diff), width: 6, styles: const PosStyles(align: PosAlign.right, bold: true)),
        ]));
      }
    }

    bytes.addAll(generator.feed(1));
    bytes.addAll(generator.text('Merci de votre achat !', styles: const PosStyles(align: PosAlign.center, bold: true)));
    bytes.addAll(generator.feed(2));
    bytes.addAll(generator.cut());
    return bytes;
  }

  /// Étiquette QR d'un article : le QR encode `id_produits`, le même
  /// principe que l'écran "Vente par scan QR" côté mobile. QR imprimé en
  /// image (voir [qrImage]), lisible par toutes les imprimantes ESC/POS.
  ///
  /// Papier en étiquettes autocollantes (Paramètres > Imprimantes) : mise
  /// en page sur chaque autocollant, voir [LabelBuilder]. [copies] :
  /// nombre d'étiquettes à imprimer.
  static Future<List<int>> buildArticleQrLabel(ProduitModel produit, {int copies = 1}) async {
    final cfg = await PrinterService.instance.config;
    if (cfg != null && cfg.etiquette) {
      return LabelBuilder.etiquetteArticle(produit, cfg, copies: copies);
    }
    final unique = await _etiquetteContinue(produit);
    return [for (var i = 0; i < copies.clamp(1, 99); i++) ...unique];
  }

  static Future<List<int>> _etiquetteContinue(ProduitModel produit) async {
    final generator = await _generator();
    final papier80 = await _papier80();
    final bytes = <int>[...generator.reset()];

    bytes.addAll(generator.text(produit.designation, styles: const PosStyles(align: PosAlign.center, bold: true)));
    final details = [produit.nomMarque, produit.nomModel].whereType<String>().where((e) => e.trim().isNotEmpty).join(' - ');
    if (details.isNotEmpty) {
      bytes.addAll(generator.text(details, styles: const PosStyles(align: PosAlign.center)));
    }
    if (produit.numSerie != null) {
      bytes.addAll(generator.text('S/N: ${produit.numSerie}', styles: const PosStyles(align: PosAlign.center)));
    }
    bytes.addAll(generator.imageRaster(qrImage(produit.idProduits, cible: papier80 ? 300 : 220)));
    bytes.addAll(generator.text('ID: ${produit.idProduits}', styles: const PosStyles(align: PosAlign.center)));
    bytes.addAll(generator.text(_money(produit.prixUnitaire), styles: const PosStyles(align: PosAlign.center, bold: true)));
    bytes.addAll(generator.feed(3));
    bytes.addAll(generator.cut());
    return bytes;
  }
}
