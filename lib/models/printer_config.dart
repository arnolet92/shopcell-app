import 'dart:convert';

enum PrinterType { wifi, bluetooth }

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
  });

  final PrinterType type;
  final String? wifiIp;
  final int wifiPort;
  final String? bluetoothMac;
  final String? bluetoothName;

  /// Papier 80 mm (sinon 58 mm, le plus courant sur les imprimantes
  /// portables Bluetooth).
  final bool paper80;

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
    return '${type == PrinterType.wifi ? 'WiFi' : 'Bluetooth'} · $adresse · ${paper80 ? '80' : '58'} mm';
  }

  PrinterConfig copyWith({bool? paper80, String? bluetoothName}) => PrinterConfig(
        type: type,
        wifiIp: wifiIp,
        wifiPort: wifiPort,
        bluetoothMac: bluetoothMac,
        bluetoothName: bluetoothName ?? this.bluetoothName,
        paper80: paper80 ?? this.paper80,
      );

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'wifiIp': wifiIp,
        'wifiPort': wifiPort,
        'bluetoothMac': bluetoothMac,
        'bluetoothName': bluetoothName,
        'paper80': paper80,
      };

  factory PrinterConfig.fromJson(Map<String, dynamic> json) => PrinterConfig(
        type: json['type'] == 'bluetooth' ? PrinterType.bluetooth : PrinterType.wifi,
        wifiIp: json['wifiIp'] as String?,
        wifiPort: (json['wifiPort'] as num?)?.toInt() ?? 9100,
        bluetoothMac: json['bluetoothMac'] as String?,
        bluetoothName: json['bluetoothName'] as String?,
        paper80: json['paper80'] == true,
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

  /// Adresse MAC Bluetooth normalisée (majuscules, séparateur ":"), ou null
  /// si le format est invalide (12 chiffres hexadécimaux).
  static String? normaliserMac(String saisie) {
    final hex = saisie.toUpperCase().replaceAll(RegExp(r'[^0-9A-F]'), '');
    if (hex.length != 12) return null;
    final parts = <String>[];
    for (var i = 0; i < 12; i += 2) {
      parts.add(hex.substring(i, i + 2));
    }
    return parts.join(':');
  }
}
