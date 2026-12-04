import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:pdf/widgets.dart' as pw;
import 'package:permission_handler/permission_handler.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:printing/printing.dart';

import '../core/local_db.dart';
import '../models/printer_config.dart';

/// Accès Bluetooth utilisé pour l'impression (le plugin
/// `print_bluetooth_thermal` dans l'application ; remplaçable en test).
abstract class BluetoothImpression {
  Future<bool> active();
  Future<bool> statut();
  Future<bool> connecter(String mac);
  Future<bool> ecrire(List<int> bytes);
  Future<bool> deconnecter();
  Future<List<BluetoothInfo>> appairees();
}

class _PluginBluetooth implements BluetoothImpression {
  const _PluginBluetooth();
  @override
  Future<bool> active() => PrintBluetoothThermal.bluetoothEnabled;
  @override
  Future<bool> statut() => PrintBluetoothThermal.connectionStatus;
  @override
  Future<bool> connecter(String mac) => PrintBluetoothThermal.connect(macPrinterAddress: mac);
  @override
  Future<bool> ecrire(List<int> bytes) => PrintBluetoothThermal.writeBytes(bytes);
  @override
  Future<bool> deconnecter() => PrintBluetoothThermal.disconnect;
  /// Liste lue directement sur le canal du plugin : celui-ci découpe
  /// "nom#adresse" sur le PREMIER "#", si bien qu'une imprimante dont le nom
  /// contient "#" donnait une adresse fausse. On coupe sur le dernier "#".
  @override
  Future<List<BluetoothInfo>> appairees() async {
    if (!(Platform.isAndroid || Platform.isIOS)) return PrintBluetoothThermal.pairedBluetooths;
    final brut = await const MethodChannel('groons.web.app/print').invokeMethod<List<dynamic>>('pairedbluetooths') ?? const [];
    final liste = <BluetoothInfo>[];
    for (final e in brut) {
      final t = '$e';
      final i = t.lastIndexOf('#');
      if (i < 0) continue;
      liste.add(BluetoothInfo(name: t.substring(0, i), macAdress: t.substring(i + 1).trim()));
    }
    return liste;
  }
}

class PrintResult {
  PrintResult({required this.success, this.message, this.aucuneImprimante = false});
  final bool success;
  final String? message;

  /// Échec parce qu'aucune imprimante ticket n'est choisie (l'écran peut
  /// alors proposer directement d'en choisir une).
  final bool aucuneImprimante;
}

/// Envoie des tickets ESC/POS (générés avec `esc_pos_utils_plus`, voir
/// `TicketBuilder`) vers l'imprimante active, en WiFi (socket réseau brut,
/// port 9100 par défaut) ou en Bluetooth (profil SPP classique via
/// `print_bluetooth_thermal`), et gère la liste des imprimantes
/// enregistrées (changement d'imprimante à tout moment).
///
/// Fiabilité :
///  - impressions mises en file (deux taps rapides n'envoient pas deux
///    connexions concurrentes) ;
///  - délais maximum partout : une imprimante éteinte donne une erreur
///    claire au lieu d'un bouton qui tourne indéfiniment ;
///  - Bluetooth : vérifie que le Bluetooth est activé et que l'autorisation
///    "Appareils à proximité" est accordée ; coupe la connexion en cours
///    quand on change d'imprimante (le plugin ne se connecte pas à une
///    nouvelle imprimante tant qu'une autre connexion est ouverte, et
///    imprimait alors sur l'ancienne) ; une reconnexion automatique si la
///    connexion est tombée.
class PrinterService {
  PrinterService._();
  static final PrinterService instance = PrinterService._();

  PrinterConfig? _config;
  List<PrinterConfig>? _liste;

  @visibleForTesting
  BluetoothImpression bluetooth = const _PluginBluetooth();

  @visibleForTesting
  void reinitialiserPourTest({PrinterConfig? active, List<PrinterConfig>? liste}) {
    _config = active;
    _liste = liste;
    _macConnectee = null;
    _file = Future.value();
  }

  /// Délais maximum (réduits en test).
  @visibleForTesting
  Duration delaiConnexion = const Duration(seconds: 15);
  @visibleForTesting
  Duration delaiEcriture = const Duration(seconds: 30);

  /// Imprimante Bluetooth actuellement connectée via le plugin (null si
  /// aucune, ou inconnue).
  String? _macConnectee;

  Future<PrinterConfig?> get config async {
    if (_config != null) return _config;
    _config = PrinterConfig.decode(await _lire(LocalDb.keyPrinterConfig));
    return _config;
  }

  // Base locale : une erreur de lecture/écriture ne doit jamais bloquer
  // l'impression ni l'écran des paramètres (l'état reste en mémoire).
  Future<String?> _lire(String cle) async {
    try {
      return await LocalDb.instance.getConfig(cle);
    } catch (_) {
      return null;
    }
  }

  Future<void> _ecrireCle(String cle, String valeur) async {
    try {
      await LocalDb.instance.setConfig(cle, valeur);
    } catch (_) {}
  }

  /// Définit l'imprimante active (et l'ajoute aux imprimantes enregistrées).
  Future<void> saveConfig(PrinterConfig config) async {
    final ancienne = await this.config;
    if (ancienne != null && ancienne.id != config.id && ancienne.type == PrinterType.bluetooth) {
      await _deconnecter();
    }
    _config = config;
    await _ecrireCle(LocalDb.keyPrinterConfig, PrinterConfig.encode(config));
    final liste = [...await imprimantes()];
    final i = liste.indexWhere((c) => c.id == config.id);
    if (i >= 0) {
      liste[i] = config;
    } else {
      liste.insert(0, config);
    }
    await _sauverListe(liste);
  }

  Future<void> clearConfig() async {
    await _deconnecter();
    _config = null;
    try {
      await LocalDb.instance.clearConfig(LocalDb.keyPrinterConfig);
    } catch (_) {}
  }

  /// Imprimantes enregistrées (l'active comprise).
  Future<List<PrinterConfig>> imprimantes() async {
    if (_liste != null) return _liste!;
    var liste = PrinterConfig.decodeList(await _lire(LocalDb.keyPrinterList));
    final active = await config;
    if (active != null && active.isConfigured && !liste.any((c) => c.id == active.id)) {
      liste = [active, ...liste];
      await _ecrireCle(LocalDb.keyPrinterList, PrinterConfig.encodeList(liste));
    }
    _liste = liste;
    return liste;
  }

  Future<void> _sauverListe(List<PrinterConfig> liste) async {
    _liste = liste;
    await _ecrireCle(LocalDb.keyPrinterList, PrinterConfig.encodeList(liste));
  }

  /// Retire une imprimante enregistrée ; si c'était l'active, la suivante
  /// de la liste devient active (ou aucune).
  Future<void> supprimer(PrinterConfig c) async {
    final liste = [...await imprimantes()]..removeWhere((x) => x.id == c.id);
    await _sauverListe(liste);
    final active = await config;
    if (active != null && active.id == c.id) {
      if (liste.isNotEmpty) {
        await saveConfig(liste.first);
      } else {
        await clearConfig();
      }
    }
  }

  Future<List<BluetoothInfo>> pairedBluetoothPrinters() async {
    return bluetooth.appairees().timeout(const Duration(seconds: 10));
  }

  /// null si le Bluetooth est prêt (activé + autorisation accordée), sinon
  /// le message à afficher. [demander] : demande l'autorisation si besoin.
  Future<String?> verifierBluetooth({bool demander = true}) async {
    bool actif;
    try {
      actif = await bluetooth.active().timeout(const Duration(seconds: 5));
    } catch (_) {
      actif = false;
    }
    if (!actif) {
      return 'Le Bluetooth du téléphone est désactivé. Activez-le (volet des notifications) puis réessayez.';
    }
    if (Platform.isAndroid) {
      var st = await Permission.bluetoothConnect.status;
      if (!st.isGranted && demander) st = await Permission.bluetoothConnect.request();
      if (!st.isGranted) {
        return st.isPermanentlyDenied
            ? "Autorisation « Appareils à proximité » refusée. Activez-la dans Réglages Android > Applications > ShopCell > Autorisations."
            : "L'autorisation « Appareils à proximité » est nécessaire pour imprimer en Bluetooth.";
      }
    }
    return null;
  }

  // ---- Imprimante A4 (système Android, ex: Canon G3800) ----

  bool? _a4Enabled;

  Future<bool> get isA4Enabled async {
    if (_a4Enabled != null) return _a4Enabled!;
    final raw = await _lire(LocalDb.keyA4PrinterEnabled);
    _a4Enabled = raw == '1';
    return _a4Enabled!;
  }

  Future<void> setA4Enabled(bool enabled) async {
    _a4Enabled = enabled;
    await _ecrireCle(LocalDb.keyA4PrinterEnabled, enabled ? '1' : '0');
  }

  /// Ouvre le système d'impression Android (sélection d'imprimante réseau/
  /// Mopria, ex: Canon G3800) avec le PDF donné.
  Future<PrintResult> printPdf(pw.Document doc, {String docName = 'Ticket'}) async {
    try {
      final bytes = await doc.save();
      final ok = await Printing.layoutPdf(
        onLayout: (_) async => Uint8List.fromList(bytes),
        name: docName,
      );
      return PrintResult(success: ok, message: ok ? null : 'Impression annulée.');
    } catch (e) {
      return PrintResult(success: false, message: "Impression A4 impossible : $e");
    }
  }

  /// Repli quand le sélecteur d'imprimantes intégré ne trouve pas
  /// l'imprimante (bug connu de découverte réseau selon les appareils) :
  /// ouvre le menu de partage Android standard, pour imprimer via une autre
  /// application (Google Drive, un lecteur PDF...) où l'imprimante est déjà
  /// détectée.
  Future<PrintResult> sharePdf(pw.Document doc, {String filename = 'ticket.pdf'}) async {
    try {
      final bytes = await doc.save();
      // Côté natif Android (plugin `printing`), le nom de fichier est utilisé
      // tel quel dans un chemin (`new File(shareDirectory, filename)`) : un
      // caractère "/" (ex: un n° de facture "4/2026-08-24") est alors compris
      // comme un sous-dossier inexistant, l'écriture échoue et l'exception
      // est avalée côté plugin — le partage ne s'ouvre jamais, sans qu'aucune
      // erreur ne remonte à Flutter. On assainit donc le nom avant l'appel.
      final safeFilename = filename.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-');
      final ok = await Printing.sharePdf(bytes: Uint8List.fromList(bytes), filename: safeFilename);
      return PrintResult(success: ok);
    } catch (e) {
      return PrintResult(success: false, message: "Partage du PDF impossible : $e");
    }
  }

  // ---- Imprimante ticket ----

  Future<void> _file = Future.value();

  /// Imprime sur l'imprimante active (ou [imprimante] si fournie, pour un
  /// test avant de l'enregistrer). Jamais d'exception : toujours un
  /// [PrintResult] avec un message clair en cas d'échec.
  Future<PrintResult> printBytes(List<int> bytes, {PrinterConfig? imprimante}) {
    final termine = Completer<PrintResult>();
    _file = _file.then((_) async {
      try {
        termine.complete(await _imprimer(bytes, imprimante));
      } catch (e) {
        termine.complete(PrintResult(success: false, message: "Erreur d'impression : $e"));
      }
    });
    return termine.future;
  }

  Future<PrintResult> _imprimer(List<int> bytes, PrinterConfig? imprimante) async {
    final cfg = imprimante ?? await config;
    if (cfg == null || !cfg.isConfigured) {
      return PrintResult(
        success: false,
        aucuneImprimante: true,
        message: 'Aucune imprimante ticket choisie. Ajoutez-en une dans Paramètres > Imprimante.',
      );
    }
    if (cfg.type == PrinterType.wifi) {
      return _printWifi(cfg, bytes);
    }
    return _printBluetooth(cfg, bytes);
  }

  Future<PrintResult> _printWifi(PrinterConfig cfg, List<int> bytes) async {
    Socket? socket;
    try {
      socket = await Socket.connect(cfg.wifiIp, cfg.wifiPort, timeout: const Duration(seconds: 6));
      socket.add(bytes);
      await socket.flush().timeout(const Duration(seconds: 20));
      await socket.close().timeout(const Duration(seconds: 5), onTimeout: () => null);
      return PrintResult(success: true);
    } on TimeoutException {
      return PrintResult(success: false, message: "L'imprimante ${cfg.wifiIp} ne répond pas. Vérifiez qu'elle est allumée.");
    } catch (_) {
      return PrintResult(
        success: false,
        message: "Connexion à l'imprimante ${cfg.wifiIp}:${cfg.wifiPort} impossible. Vérifiez qu'elle est allumée, "
            "que le téléphone est sur le même réseau WiFi et que l'adresse IP est correcte.",
      );
    } finally {
      socket?.destroy();
    }
  }

  Future<PrintResult> _printBluetooth(PrinterConfig cfg, List<int> bytes) async {
    final mac = PrinterConfig.normaliserMac(cfg.bluetoothMac ?? '');
    if (mac == null) {
      return PrintResult(success: false, message: "Adresse Bluetooth invalide pour ${cfg.label}. Rechoisissez l'imprimante dans Paramètres > Imprimante.");
    }
    final pasPret = await verifierBluetooth();
    if (pasPret != null) return PrintResult(success: false, message: pasPret);

    // Déjà connecté à cette imprimante ? (sinon on repart d'une connexion
    // propre : une ancienne connexion, ou une tentative arrivée en retard,
    // empêcherait le plugin de se connecter à la bonne imprimante.)
    var connecte = false;
    if (_macConnectee == mac) {
      try {
        connecte = await bluetooth.statut().timeout(const Duration(seconds: 4));
      } catch (_) {
        connecte = false;
      }
    }
    if (!connecte) {
      await _deconnecter();
      if (!await _connecter(mac)) {
        return PrintResult(
          success: false,
          message: "Impossible de se connecter à ${cfg.label}. Vérifiez qu'elle est allumée, chargée, à moins de "
              "10 m, et qu'elle n'est pas déjà connectée à un autre téléphone.",
        );
      }
    }

    var ok = await _ecrire(bytes);
    if (!ok) {
      // Connexion tombée (imprimante éteinte puis rallumée...) : une
      // nouvelle tentative après reconnexion.
      await _deconnecter();
      if (await _connecter(mac)) ok = await _ecrire(bytes);
    }
    if (!ok) {
      await _deconnecter();
      return PrintResult(success: false, message: "La connexion avec ${cfg.label} a été perdue. Rapprochez l'imprimante et réessayez.");
    }
    return PrintResult(success: true);
  }

  Future<bool> _connecter(String mac) async {
    try {
      final ok = await bluetooth.connecter(mac).timeout(delaiConnexion, onTimeout: () => false);
      _macConnectee = ok ? mac : null;
      return ok;
    } catch (_) {
      _macConnectee = null;
      return false;
    }
  }

  Future<bool> _ecrire(List<int> bytes) async {
    try {
      return await bluetooth.ecrire(bytes).timeout(delaiEcriture, onTimeout: () => false);
    } catch (_) {
      return false;
    }
  }

  Future<void> _deconnecter() async {
    _macConnectee = null;
    try {
      await bluetooth.deconnecter().timeout(const Duration(seconds: 4), onTimeout: () => false);
    } catch (_) {}
  }
}
