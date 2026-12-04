import 'dart:convert';

enum PrinterType { wifi, bluetooth }

/// Langage d'une imprimante d'étiquettes : TSPL (imprimantes d'étiquettes
/// type TSC/Xprinter XP-365B...) ou ESC/POS (imprimante ticket en mode
/// étiquette, avance à l'étiquette suivante par GS FF).
enum LangageEtiquette { tspl, escpos }

/// Une imprimante ticket (WiFi ou Bluetooth). L'imprimante active est
/// persistée en base locale (`LocalDb.keyPrinterConfig`) ; toutes les
/// imprimantes enregistrées le sont aussi (`LocalDb.keyPrinterList`) pour
/// pouvoir changer d'imprimante à tout moment en un tap.
class PrinterConfig {
  PrinterConfig({
    required this.type,
    this.wifiIp,
    this.wifiPort = 9100,
    this.bluetoothMac,
    this.bluetoothName,
    this.paper80 = false,
    this.etiquette = false,
    this.langage = LangageEtiquette.tspl,
    this.largeurMm = 40,
    this.hauteurMm = 30,
    this.espaceMm = 2,
    this.retourner = false,
  });

  final PrinterType type;
  final String? wifiIp;
  final int wifiPort;
  final String? bluetoothMac;
  final String? bluetoothName;

  /// Papier 80 mm (sinon 58 mm, le plus courant sur les imprimantes
  /// portables Bluetooth).
  final bool paper80;

  /// Papier en étiquettes autocollantes (non continu) : les étiquettes QR
  /// sont mises en page sur chaque autocollant ([largeurMm] × [hauteurMm],
  /// [espaceMm] entre deux étiquettes).
  final bool etiquette;
  final LangageEtiquette langage;
  final int largeurMm;
  final int hauteurMm;
  final int espaceMm;

  /// Étiquette imprimée à l'envers : la retourner de 180°.
  final bool retourner;

  String get formatEtiquette => '$largeurMm × $hauteurMm mm';

  bool get isConfigured => type == PrinterType.wifi ? (wifiIp?.isNotEmpty ?? false) : (bluetoothMac?.isNotEmpty ?? false);

  /// Identifiant stable (type + adresse), pour retrouver une imprimante
  /// dans la liste des imprimantes enregistrées.
  String get id => type == PrinterType.wifi ? 'wifi:${wifiIp ?? ''}:$wifiPort' : 'bt:${(bluetoothMac ?? '').toUpperCase()}';

  String get label {
    if (type == PrinterType.wifi) {
      return wifiIp != null ? 'Imprimante WiFi $wifiIp' : 'WiFi (non configurée)';
    }
    return bluetoothName ?? bluetoothMac ?? 'Bluetooth (non configurée)';
  }

  /// Adresse + type + papier, affichés sous le nom.
  String get details {
    final adresse = type == PrinterType.wifi ? '$wifiIp:$wifiPort' : (bluetoothMac ?? '');
    final papier = etiquette ? 'étiquettes $formatEtiquette' : '${paper80 ? '80' : '58'} mm';
    return '${type == PrinterType.wifi ? 'WiFi' : 'Bluetooth'} · $adresse · $papier';
  }

  PrinterConfig copyWith({
    bool? paper80,
    String? bluetoothName,
    bool? etiquette,
    LangageEtiquette? langage,
    int? largeurMm,
    int? hauteurMm,
    int? espaceMm,
    bool? retourner,
  }) =>
      PrinterConfig(
        type: type,
        wifiIp: wifiIp,
        wifiPort: wifiPort,
        bluetoothMac: bluetoothMac,
        bluetoothName: bluetoothName ?? this.bluetoothName,
        paper80: paper80 ?? this.paper80,
        etiquette: etiquette ?? this.etiquette,
        langage: langage ?? this.langage,
        largeurMm: largeurMm ?? this.largeurMm,
        hauteurMm: hauteurMm ?? this.hauteurMm,
        espaceMm: espaceMm ?? this.espaceMm,
        retourner: retourner ?? this.retourner,
      );

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'wifiIp': wifiIp,
        'wifiPort': wifiPort,
        'bluetoothMac': bluetoothMac,
        'bluetoothName': bluetoothName,
        'paper80': paper80,
        'etiquette': etiquette,
        'langage': langage.name,
        'largeurMm': largeurMm,
        'hauteurMm': hauteurMm,
        'espaceMm': espaceMm,
        'retourner': retourner,
      };

  factory PrinterConfig.fromJson(Map<String, dynamic> json) => PrinterConfig(
        type: json['type'] == 'bluetooth' ? PrinterType.bluetooth : PrinterType.wifi,
        wifiIp: json['wifiIp'] as String?,
        wifiPort: (json['wifiPort'] as num?)?.toInt() ?? 9100,
        bluetoothMac: json['bluetoothMac'] as String?,
        bluetoothName: json['bluetoothName'] as String?,
        paper80: json['paper80'] == true,
        etiquette: json['etiquette'] == true,
        langage: json['langage'] == 'escpos' ? LangageEtiquette.escpos : LangageEtiquette.tspl,
        largeurMm: ((json['largeurMm'] as num?)?.toInt() ?? 40).clamp(15, 110),
        hauteurMm: ((json['hauteurMm'] as num?)?.toInt() ?? 30).clamp(10, 150),
        espaceMm: ((json['espaceMm'] as num?)?.toInt() ?? 2).clamp(0, 10),
        retourner: json['retourner'] == true,
      );

  static String encode(PrinterConfig config) => jsonEncode(config.toJson());
  static PrinterConfig? decode(String? raw) {
    if (raw == null) return null;
    try {
      return PrinterConfig.fromJson(Map<String, dynamic>.from(jsonDecode(raw)));
    } catch (_) {
      return null;
    }
  }

  static String encodeList(List<PrinterConfig> list) => jsonEncode(list.map((c) => c.toJson()).toList());
  static List<PrinterConfig> decodeList(String? raw) {
    if (raw == null) return [];
    try {
      final data = jsonDecode(raw);
      if (data is! List) return [];
      return data.whereType<Map>().map((e) => PrinterConfig.fromJson(Map<String, dynamic>.from(e))).where((c) => c.isConfigured).toList();
    } catch (_) {
      return [];
    }
  }

  /// Adresse Bluetooth normalisée, ou null si le format est invalide :
  ///  - Android : adresse MAC, 12 chiffres hexadécimaux -> "AA:BB:CC:DD:EE:FF" ;
  ///  - iPhone : iOS ne donne pas l'adresse MAC mais un identifiant UUID
  ///    (8-4-4-4-12 hexadécimaux, ex. "8C3B2A10-...") -> gardé tel quel en
  ///    majuscules (c'est lui que le plugin utilise pour se connecter).
  ///    Avant, ce format était refusé : « Adresse Bluetooth invalide : 8C... ».
  static String? normaliserMac(String saisie) {
    final brut = saisie.trim().toUpperCase();
    if (RegExp(r'^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$').hasMatch(brut)) {
      return brut;
    }
    final hex = brut.replaceAll(RegExp(r'[^0-9A-F]'), '');
    if (hex.length != 12) return null;
    final parts = <String>[];
    for (var i = 0; i < 12; i += 2) {
      parts.add(hex.substring(i, i + 2));
    }
    return parts.join(':');
  }
}
