import 'dart:convert';
import 'dart:typed_data';

import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:image/image.dart' as img;
import 'package:qr/qr.dart';

import '../models/printer_config.dart';
import '../models/produit_model.dart';
import 'ticket_builder.dart';

/// Contenu d'une étiquette article (QR = id_produits).
class ContenuEtiquette {
  ContenuEtiquette({required this.qr, required this.titre, this.details, this.serie, this.prix});
  final String qr;
  final String titre;
  final String? details;
  final String? serie;
  final String? prix;

  factory ContenuEtiquette.depuisProduit(ProduitModel p) {
    final details = [p.nomMarque, p.nomModel].whereType<String>().where((e) => e.trim().isNotEmpty).join(' - ');
    return ContenuEtiquette(
      qr: p.idProduits,
      titre: p.designation,
      details: details.isEmpty ? null : details,
      serie: (p.numSerie ?? '').trim().isEmpty ? null : 'S/N ${p.numSerie}',
      prix: '${p.prixUnitaire.toStringAsFixed(0)} Ar',
    );
  }
}

/// Étiquettes autocollantes (papier non continu) : chaque étiquette est
/// dessinée en image à la taille exacte de l'autocollant (203 dpi = 8 points
/// par mm), avec une mise en page automatique :
///  - étiquette plus large que haute : QR à gauche, texte à droite ;
///  - sinon : QR en haut, texte en dessous ;
///  - le texte prend la plus grande taille qui tient (désignation sur 2
///    lignes au plus, lignes trop longues raccourcies avec "...").
/// Puis envoyée en TSPL (SIZE/GAP/BITMAP/PRINT : l'imprimante se cale sur
/// l'espace entre deux étiquettes) ou en ESC/POS (image puis GS FF, avance
/// au début de l'étiquette suivante).
class LabelBuilder {
  static const int pointsParMm = 8;

  static final _noir = img.ColorRgb8(0, 0, 0);

  static int _largeurTexte(img.BitmapFont f, String t) {
    var w = 0;
    for (final ch in t.split('')) {
      w += f.characterXAdvance(ch);
    }
    return w;
  }

  static String _raccourcir(img.BitmapFont f, String t, int largeur) {
    if (_largeurTexte(f, t) <= largeur) return t;
    var s = t;
    while (s.isNotEmpty && _largeurTexte(f, '$s...') > largeur) {
      s = s.substring(0, s.length - 1);
    }
    return s.isEmpty ? '' : '${s.trimRight()}...';
  }

  /// Découpe en lignes (au plus [maxLignes]) tenant dans [largeur].
  static List<String> _couper(img.BitmapFont f, String t, int largeur, int maxLignes) {
    final mots = t.split(RegExp(r'\s+')).where((m) => m.isNotEmpty).toList();
    final lignes = <String>[];
    var courante = '';
    for (var i = 0; i < mots.length; i++) {
      final essai = courante.isEmpty ? mots[i] : '$courante ${mots[i]}';
      if (_largeurTexte(f, essai) <= largeur) {
        courante = essai;
        continue;
      }
      if (courante.isNotEmpty) lignes.add(courante);
      courante = mots[i];
      if (lignes.length == maxLignes - 1) {
        // Dernière ligne autorisée : le reste y est raccourci.
        courante = mots.sublist(i).join(' ');
        break;
      }
    }
    if (courante.isNotEmpty) lignes.add(courante);
    return lignes.take(maxLignes).map((l) => _raccourcir(f, l, largeur)).toList();
  }

  /// Image de l'étiquette (noir sur blanc), largeur multiple de 8 points.
  static img.Image composer(ContenuEtiquette c, PrinterConfig cfg) {
    final w = (cfg.largeurMm * pointsParMm) ~/ 8 * 8;
    final h = cfg.hauteurMm * pointsParMm;
    final image = img.Image(width: w, height: h);
    img.fill(image, color: img.ColorRgb8(255, 255, 255));
    final marge = h <= 20 * pointsParMm ? 8 : 12;

    // Zones QR et texte selon l'orientation de l'étiquette.
    final paysage = w >= h * 1.15;
    int qrCote, qrX, qrY, tx, ty, tl, th;
    if (paysage) {
      qrCote = (h - 2 * marge).clamp(0, (w * 0.5).floor());
      qrX = marge;
      qrY = (h - qrCote) ~/ 2;
      tx = qrX + qrCote + 10;
      ty = marge;
      tl = w - tx - marge;
      th = h - 2 * marge;
    } else {
      qrCote = (w - 2 * marge).clamp(0, (h * 0.58).floor());
      qrX = (w - qrCote) ~/ 2;
      qrY = marge;
      tx = marge;
      ty = qrY + qrCote + 6;
      tl = w - 2 * marge;
      th = h - ty - marge;
    }
    _dessinerQr(image, c.qr, qrX, qrY, qrCote);
    if (tl >= 48 && th >= 12) _dessinerTexte(image, c, tx, ty, tl, th, centrer: !paysage);
    return image;
  }

  static void _dessinerQr(img.Image image, String data, int x0, int y0, int cote) {
    final qr = QrImage(QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
    final n = qr.moduleCount;
    final echelle = (cote ~/ (n + 2)).clamp(1, 40);
    final reel = (n + 2) * echelle;
    final dx = x0 + (cote - reel) ~/ 2 + echelle;
    final dy = y0 + (cote - reel) ~/ 2 + echelle;
    for (var r = 0; r < n; r++) {
      for (var col = 0; col < n; col++) {
        if (!qr.isDark(r, col)) continue;
        final x = dx + col * echelle;
        final y = dy + r * echelle;
        img.fillRect(image, x1: x, y1: y, x2: x + echelle - 1, y2: y + echelle - 1, color: _noir);
      }
    }
  }

  static void _dessinerTexte(img.Image image, ContenuEtiquette c, int x0, int y0, int largeur, int hauteur, {required bool centrer}) {
    final polices = [img.arial48, img.arial24, img.arial14];
    final titre = ticketAscii(c.titre).trim();
    final secondaires = [c.details, c.serie].whereType<String>().map((e) => ticketAscii(e).trim()).where((e) => e.isNotEmpty).toList();
    final prix = c.prix == null ? null : ticketAscii(c.prix!).trim();

    // Taille retenue : la plus grande où la désignation tient (2 lignes au
    // plus) SANS être coupée et où tout tient en hauteur ; le prix garde
    // toujours la plus grande taille qui le laisse entier. À défaut, on
    // retire des lignes secondaires (série, puis détails), puis on accepte
    // une désignation raccourcie en petite taille.
    List<(String, img.BitmapFont, bool)>? lignes;
    for (final accepterCoupe in [false, true]) {
      for (var retirer = 0; retirer <= secondaires.length && lignes == null; retirer++) {
        final sec = secondaires.sublist(0, secondaires.length - retirer);
        // Coupe inévitable : la plus petite taille d'abord (plus de texte).
        final ordre = accepterCoupe ? [for (var k = polices.length - 1; k >= 0; k--) k] : [for (var k = 0; k < polices.length; k++) k];
        for (final i in ordre) {
          final fP = polices[i];
          final fS = polices[(i + 1).clamp(0, polices.length - 1)];
          final lt = _couper(fP, titre, largeur, 2);
          final coupe = lt.join(' ').replaceAll('...', '').trim().length < titre.length;
          if (coupe && !accepterCoupe) continue;
          img.BitmapFont? fPrix;
          if (prix != null) {
            for (var j = i; j < polices.length && fPrix == null; j++) {
              if (_largeurTexte(polices[j], prix) <= largeur) fPrix = polices[j];
            }
            fPrix ??= polices.last;
          }
          final essai = <(String, img.BitmapFont, bool)>[
            for (final l in lt) (l, fP, true),
            for (final t in sec) (_raccourcir(fS, t, largeur), fS, false),
            if (prix != null) (_raccourcir(fPrix!, prix, largeur), fPrix, true),
          ];
          final total = essai.fold(0, (s, l) => s + l.$2.lineHeight);
          if (total <= hauteur) {
            lignes = essai;
            break;
          }
        }
      }
      if (lignes != null) break;
    }
    lignes ??= [(_raccourcir(img.arial14, titre, largeur), img.arial14, true)];

    final total = lignes.fold(0, (s, l) => s + l.$2.lineHeight);
    var y = y0 + ((hauteur - total) ~/ 2).clamp(0, hauteur);
    for (final (texte, police, gras) in lignes) {
      final lw = _largeurTexte(police, texte);
      final x = centrer ? x0 + ((largeur - lw) ~/ 2).clamp(0, largeur) : x0;
      img.drawString(image, texte, font: police, x: x, y: y, color: _noir);
      if (gras) img.drawString(image, texte, font: police, x: x + 1, y: y, color: _noir);
      y += police.lineHeight;
    }
  }

  /// Commandes TSPL : taille, espace, sens, puis l'étiquette en BITMAP
  /// (bit 0 = point imprimé) et PRINT 1,[copies].
  static List<int> tspl(img.Image etiquette, PrinterConfig cfg, {int copies = 1}) {
    final image = etiquette;
    final wb = image.width ~/ 8;
    final data = Uint8List(wb * image.height);
    for (var y = 0; y < image.height; y++) {
      for (var xb = 0; xb < wb; xb++) {
        var octet = 0xFF;
        for (var bit = 0; bit < 8; bit++) {
          final p = image.getPixel(xb * 8 + bit, y);
          if (p.r < 128) octet &= ~(0x80 >> bit);
        }
        data[y * wb + xb] = octet;
      }
    }
    final entete = 'SIZE ${cfg.largeurMm} mm,${cfg.hauteurMm} mm\r\n'
        'GAP ${cfg.espaceMm} mm,0 mm\r\n'
        'DIRECTION ${cfg.retourner ? 0 : 1},0\r\n'
        'REFERENCE 0,0\r\n'
        'CLS\r\n'
        'BITMAP 0,0,$wb,${image.height},0,';
    return [
      ...ascii.encode(entete),
      ...data,
      ...ascii.encode('\r\nPRINT 1,${copies.clamp(1, 99)}\r\n'),
    ];
  }

  /// ESC/POS en mode étiquette : l'image puis GS FF (avance au début de
  /// l'étiquette suivante), répétés pour chaque copie.
  static Future<List<int>> escpos(img.Image etiquette, PrinterConfig cfg, {int copies = 1}) async {
    final profile = await CapabilityProfile.load();
    final g = Generator(cfg.paper80 ? PaperSize.mm80 : PaperSize.mm58, profile);
    final image = cfg.retourner ? img.copyRotate(etiquette, angle: 180) : etiquette;
    final bytes = <int>[...g.reset()];
    for (var i = 0; i < copies.clamp(1, 99); i++) {
      bytes.addAll(g.imageRaster(image));
      bytes.addAll(const [0x1D, 0x0C]); // GS FF : étiquette suivante
    }
    return bytes;
  }

  /// Étiquette d'un article prête à envoyer à l'imprimante.
  static Future<List<int>> etiquetteArticle(ProduitModel produit, PrinterConfig cfg, {int copies = 1}) {
    return etiquette(ContenuEtiquette.depuisProduit(produit), cfg, copies: copies);
  }

  static Future<List<int>> etiquette(ContenuEtiquette c, PrinterConfig cfg, {int copies = 1}) async {
    final image = composer(c, cfg);
    return cfg.langage == LangageEtiquette.tspl ? tspl(image, cfg, copies: copies) : escpos(image, cfg, copies: copies);
  }

  /// Calibrage (TSPL) : l'imprimante mesure elle-même la hauteur des
  /// étiquettes et l'espace entre elles.
  static List<int> calibrage(PrinterConfig cfg) => ascii.encode(
        'SIZE ${cfg.largeurMm} mm,${cfg.hauteurMm} mm\r\nGAP ${cfg.espaceMm} mm,0 mm\r\nGAPDETECT\r\n',
      );

  /// Aperçu PNG (écran des paramètres, fiche article).
  static Uint8List apercuPng(ContenuEtiquette c, PrinterConfig cfg) => img.encodePng(composer(c, cfg));
}
