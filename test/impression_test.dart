// Impression ticket / étiquette QR : génération ESC/POS et comportement du
// service d'impression Bluetooth (plugin remplacé par un faux Bluetooth).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:qr/qr.dart';
import 'package:shopcell/models/printer_config.dart';
import 'package:shopcell/models/produit_model.dart';
import 'package:shopcell/models/receipt_line.dart';
import 'package:shopcell/services/label_builder.dart';
import 'package:shopcell/services/printer_service.dart';
import 'package:shopcell/services/ticket_builder.dart';

/// Faux Bluetooth : une imprimante joignable par adresse MAC, journal des
/// appels, et pannes programmables.
class FauxBluetooth implements BluetoothImpression {
  bool btActif = true;
  final Set<String> joignables = {};
  String? connectee;
  final List<String> journal = [];
  int echecsEcriture = 0;
  bool connexionBloquee = false;
  int ecrituresEnCours = 0;
  int maxEcrituresSimultanees = 0;
  final Map<String, int> octetsRecus = {};

  @override
  Future<bool> active() async => btActif;

  @override
  Future<bool> statut() async {
    journal.add('statut');
    return connectee != null;
  }

  @override
  Future<bool> connecter(String mac) async {
    journal.add('connecter $mac');
    if (connexionBloquee) return Completer<bool>().future; // ne répond jamais
    // Comme le plugin : refuse si une autre connexion est encore ouverte.
    if (connectee != null) return false;
    if (!joignables.contains(mac)) return false;
    connectee = mac;
    return true;
  }

  @override
  Future<bool> ecrire(List<int> bytes) async {
    journal.add('ecrire');
    ecrituresEnCours++;
    if (ecrituresEnCours > maxEcrituresSimultanees) maxEcrituresSimultanees = ecrituresEnCours;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    ecrituresEnCours--;
    if (connectee == null) return false;
    if (echecsEcriture > 0) {
      echecsEcriture--;
      connectee = null; // connexion tombée
      return false;
    }
    octetsRecus[connectee!] = (octetsRecus[connectee!] ?? 0) + bytes.length;
    return true;
  }

  @override
  Future<bool> deconnecter() async {
    journal.add('deconnecter');
    connectee = null;
    return true;
  }

  @override
  Future<List<BluetoothInfo>> appairees() async => [];
}

PrinterConfig bt(String mac, {String nom = 'XP-58'}) => PrinterConfig(type: PrinterType.bluetooth, bluetoothMac: mac, bluetoothName: nom);

bool contient(List<int> tout, List<int> motif) {
  for (var i = 0; i + motif.length <= tout.length; i++) {
    var ok = true;
    for (var j = 0; j < motif.length; j++) {
      if (tout[i + j] != motif[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Texte des tickets', () {
    test('accents et symboles convertis, caractères inconnus ignorés', () {
      expect(ticketAscii('Étiquette œuf → prêt · 2 × 3 €'), 'Etiquette oeuf -> pret . 2 x 3 EUR');
      expect(ticketAscii(' Watch'), ' Watch');
      expect(ticketAscii('N° 12'), 'No 12');
    });

    test("reçu de vente avec accents et logo Apple : pas d'exception", () async {
      final bytes = await TicketBuilder.buildSaleReceipt(
        shopName: 'Créitic Boutique',
        cashierName: 'Hérité',
        lines: [ReceiptLine(designation: ' Watch Série 9 → neuf', qte: 1, prixUnitaire: 1250000, total: 1250000)],
        total: 1250000,
        clientName: 'Jérôme',
      );
      expect(bytes, isNotEmpty);
      expect(bytes.every((b) => b >= 0 && b <= 255), isTrue);
    });
  });

  group('Étiquette QR', () {
    test("QR dessiné en image : largeur multiple de 8 et modules corrects", () {
      const data = '4821';
      final image = TicketBuilder.qrImage(data, cible: 220);
      expect(image.width % 8, 0);
      final qr = QrImage(QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
      final n = qr.moduleCount;
      final echelle = image.height ~/ (n + 8);
      final dx = (image.width - image.height) ~/ 2;
      for (var r = 0; r < n; r++) {
        for (var c = 0; c < n; c++) {
          final px = image.getPixel(dx + (c + 4) * echelle + echelle ~/ 2, (r + 4) * echelle + echelle ~/ 2);
          expect(px.r < 128, qr.isDark(r, c), reason: 'module $r,$c');
        }
      }
      // Marge blanche autour du QR.
      expect(image.getPixel(1, 1).r, 255);
    });

    test("étiquette : image raster (GS v 0), pas de commande QR native", () async {
      final produit = ProduitModel.fromJson({
        'id_produits': '4821',
        'designation_produits': ' Watch Série 9',
        'num_serie': 'F17FM3WZ0DXR',
        'nom_marque': '1To',
        'prix_unitaire': 1250000,
      });
      final bytes = await TicketBuilder.buildArticleQrLabel(produit);
      expect(contient(bytes, [0x1D, 0x76, 0x30]), isTrue, reason: 'raster GS v 0');
      expect(contient(bytes, [0x1D, 0x28, 0x6B]), isFalse, reason: 'pas de GS ( k');
    });
  });

  group('Configuration', () {
    test('adresse MAC normalisée', () {
      expect(PrinterConfig.normaliserMac('aa-bb-cc-dd-ee-ff'), 'AA:BB:CC:DD:EE:FF');
      expect(PrinterConfig.normaliserMac('66:02:bd:06:18:7b'), '66:02:BD:06:18:7B');
      expect(PrinterConfig.normaliserMac('66:02:BD'), isNull);
    });

    test('liste enregistrée : aller-retour, ancien format sans papier', () {
      final liste = [bt('AA:BB:CC:DD:EE:FF'), PrinterConfig(type: PrinterType.wifi, wifiIp: '192.168.1.50', paper80: true)];
      final relue = PrinterConfig.decodeList(PrinterConfig.encodeList(liste));
      expect(relue.map((c) => c.id), liste.map((c) => c.id));
      expect(relue[1].paper80, isTrue);
      expect(PrinterConfig.fromJson({'type': 'bluetooth', 'bluetoothMac': 'AA:BB:CC:DD:EE:FF'}).paper80, isFalse);
    });
  });

  group('Service d\'impression Bluetooth', () {
    late FauxBluetooth faux;
    const a = 'AA:AA:AA:AA:AA:01';
    const b = 'BB:BB:BB:BB:BB:02';
    final ticket = List<int>.filled(500, 0x41);

    setUp(() {
      faux = FauxBluetooth()..joignables.addAll({a, b});
      PrinterService.instance.bluetooth = faux;
      PrinterService.instance.delaiConnexion = const Duration(milliseconds: 300);
      PrinterService.instance.delaiEcriture = const Duration(milliseconds: 300);
    });

    test("aucune imprimante : erreur claire signalée", () async {
      final r = await PrinterService.instance.printBytes(ticket);
      expect(r.success, isFalse);
      expect(r.aucuneImprimante, isTrue);
      expect(r.message, contains('Aucune imprimante'));
    });

    test('impression puis réutilisation de la connexion', () async {
      expect((await PrinterService.instance.printBytes(ticket, imprimante: bt(a))).success, isTrue);
      faux.journal.clear();
      expect((await PrinterService.instance.printBytes(ticket, imprimante: bt(a))).success, isTrue);
      expect(faux.journal, ['statut', 'ecrire']);
    });

    test("changement d'imprimante : l'impression part sur la nouvelle", () async {
      await PrinterService.instance.printBytes(ticket, imprimante: bt(a));
      faux.octetsRecus.clear();
      final r = await PrinterService.instance.printBytes(ticket, imprimante: bt(b));
      expect(r.success, isTrue);
      expect(faux.octetsRecus.keys, [b]);
      expect(faux.connectee, b);
    });

    test('imprimante éteinte : message, pas de blocage', () async {
      final r = await PrinterService.instance.printBytes(ticket, imprimante: bt('CC:CC:CC:CC:CC:03', nom: 'Imprimante éteinte'));
      expect(r.success, isFalse);
      expect(r.message, contains('Impossible de se connecter à Imprimante éteinte'));
    });

    test('connexion qui ne répond jamais : délai maximum puis erreur', () async {
      faux.connexionBloquee = true;
      final chrono = Stopwatch()..start();
      final r = await PrinterService.instance.printBytes(ticket, imprimante: bt(a));
      expect(r.success, isFalse);
      expect(chrono.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('connexion tombée pendant l\'écriture : reconnexion automatique', () async {
      await PrinterService.instance.printBytes(ticket, imprimante: bt(a));
      faux.echecsEcriture = 1;
      final r = await PrinterService.instance.printBytes(ticket, imprimante: bt(a));
      expect(r.success, isTrue);
      expect(faux.journal.where((e) => e.startsWith('connecter')).length, 2);
    });

    test('Bluetooth désactivé : message dédié', () async {
      faux.btActif = false;
      final r = await PrinterService.instance.printBytes(ticket, imprimante: bt(a));
      expect(r.success, isFalse);
      expect(r.message, contains('Bluetooth du téléphone est désactivé'));
    });

    test('adresse invalide : message dédié', () async {
      final r = await PrinterService.instance.printBytes(ticket, imprimante: bt('12:34'));
      expect(r.success, isFalse);
      expect(r.message, contains('Adresse Bluetooth invalide'));
    });

    test('deux impressions simultanées : envoyées l\'une après l\'autre', () async {
      final r = await Future.wait([
        PrinterService.instance.printBytes(ticket, imprimante: bt(a)),
        PrinterService.instance.printBytes(ticket, imprimante: bt(a)),
      ]);
      expect(r.every((x) => x.success), isTrue);
      expect(faux.maxEcrituresSimultanees, 1);
    });
  });

  group('Étiquettes autocollantes', () {
    final produit = ProduitModel.fromJson({
      'id_produits': '4821',
      'designation_produits': 'iPhone 15 Pro Max Titane Naturel très longue désignation',
      'num_serie': 'F17FM3WZ0DXR',
      'nom_marque': '256Go',
      'nom_model': 'MU773',
      'prix_unitaire': 4480000,
    });
    PrinterConfig etq(int l, int h, {LangageEtiquette langage = LangageEtiquette.tspl, int espace = 2}) => PrinterConfig(
          type: PrinterType.bluetooth,
          bluetoothMac: 'AA:AA:AA:AA:AA:01',
          etiquette: true,
          langage: langage,
          largeurMm: l,
          hauteurMm: h,
          espaceMm: espace,
        );

    /// Vérifie que le QR dessiné dans la zone [x0,y0,cote] se relit.
    void verifierQr(dynamic image, int x0, int y0, int cote) {
      final qr = QrImage(QrCode.fromData(data: '4821', errorCorrectLevel: QrErrorCorrectLevel.M));
      final n = qr.moduleCount;
      final e = cote ~/ (n + 2);
      final reel = (n + 2) * e;
      final dx = x0 + (cote - reel) ~/ 2 + e;
      final dy = y0 + (cote - reel) ~/ 2 + e;
      for (var r = 0; r < n; r++) {
        for (var c = 0; c < n; c++) {
          final px = image.getPixel(dx + c * e + e ~/ 2, dy + r * e + e ~/ 2);
          expect(px.r < 128, qr.isDark(r, c), reason: 'module $r,$c');
        }
      }
    }

    test('40 × 30 : QR à gauche, texte à droite, taille exacte', () {
      final image = LabelBuilder.composer(ContenuEtiquette.depuisProduit(produit), etq(40, 30));
      expect(image.width, 320);
      expect(image.height, 240);
      verifierQr(image, 12, 40, 160);
      var noirsTexte = 0;
      for (var y = 0; y < 240; y++) {
        for (var x = 190; x < 320; x++) {
          if (image.getPixel(x, y).r < 128) noirsTexte++;
        }
      }
      expect(noirsTexte, greaterThan(200), reason: 'texte imprimé à droite du QR');
    });

    test('40 × 60 : QR en haut, texte en dessous', () {
      final image = LabelBuilder.composer(ContenuEtiquette.depuisProduit(produit), etq(40, 60));
      expect(image.width, 320);
      expect(image.height, 480);
      verifierQr(image, (320 - 278) ~/ 2, 12, 278.clamp(0, (480 * 0.58).floor()));
    });

    test('petits et grands formats : pas d\'erreur', () {
      for (final (l, h) in [(30, 20), (50, 25), (58, 40), (100, 150), (15, 10)]) {
        final image = LabelBuilder.composer(ContenuEtiquette.depuisProduit(produit), etq(l, h));
        expect(image.width % 8, 0);
        expect(image.height, h * 8);
      }
    });

    test('TSPL : taille, espace, bitmap exact et nombre de copies', () {
      final cfg = etq(40, 30, espace: 3);
      final bytes = LabelBuilder.tspl(LabelBuilder.composer(ContenuEtiquette.depuisProduit(produit), cfg), cfg, copies: 3);
      final texte = String.fromCharCodes(bytes.take(200));
      expect(texte, startsWith('SIZE 40 mm,30 mm\r\nGAP 3 mm,0 mm\r\n'));
      const entete = 'BITMAP 0,0,40,240,0,';
      final debut = texte.indexOf(entete) + entete.length;
      expect(debut, greaterThan(entete.length));
      final fin = String.fromCharCodes(bytes.skip(debut + 40 * 240));
      expect(fin, '\r\nPRINT 1,3\r\n');
    });

    test('ESC/POS étiquette : image puis saut d\'étiquette (GS FF) par copie', () async {
      final cfg = etq(40, 30, langage: LangageEtiquette.escpos);
      final bytes = await LabelBuilder.etiquetteArticle(produit, cfg, copies: 2);
      var sauts = 0;
      for (var i = 0; i + 1 < bytes.length; i++) {
        if (bytes[i] == 0x1D && bytes[i + 1] == 0x0C) sauts++;
      }
      expect(sauts, 2);
      expect(contient(bytes, [0x1D, 0x76, 0x30]), isTrue);
    });

    test("impression QR d'un article : étiquette si le papier est en autocollants", () async {
      PrinterService.instance.reinitialiserPourTest(active: etq(50, 30));
      final bytes = await TicketBuilder.buildArticleQrLabel(produit, copies: 2);
      expect(String.fromCharCodes(bytes.take(16)), 'SIZE 50 mm,30 mm');
      expect(String.fromCharCodes(bytes.skip(bytes.length - 13)), '\r\nPRINT 1,2\r\n');
      PrinterService.instance.reinitialiserPourTest(active: null);
    });

    test('réglages étiquettes : aller-retour et valeurs par défaut', () {
      final cfg = etq(58, 40, langage: LangageEtiquette.escpos).copyWith(retourner: true);
      final relu = PrinterConfig.fromJson(cfg.toJson());
      expect([relu.etiquette, relu.langage, relu.largeurMm, relu.hauteurMm, relu.espaceMm, relu.retourner],
          [true, LangageEtiquette.escpos, 58, 40, 2, true]);
      final ancien = PrinterConfig.fromJson({'type': 'bluetooth', 'bluetoothMac': 'AA:BB:CC:DD:EE:FF'});
      expect([ancien.etiquette, ancien.largeurMm, ancien.hauteurMm, ancien.espaceMm], [false, 40, 30, 2]);
    });
  });
}
