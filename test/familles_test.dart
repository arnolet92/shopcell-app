// Ordre des familles dans "Gestion d'article" (noms réels de la base).
import 'package:flutter_test/flutter_test.dart';
import 'package:shopcell/models/printer_config.dart';
import 'package:shopcell/models/produit_model.dart';

ProduitGroup groupe(String famille, String designation) => ProduitGroup(
      designation: designation,
      items: [
        ProduitModel.fromJson({'id_produits': designation, 'designation_produits': designation, 'nom_sous_type': famille}),
      ],
    );

void main() {
  test('familles en ordre alphabétique naturel', () {
    final noms = [
      'iPhone Series  14', 'iPhone Series 11', 'iPhone Series  X', 'iPhone Series 7', 'iPhone Series  18',
      'Pièce', 'Pieces', 'AirPods ', ' Watch', 'service', 'Cache Ecran', 'iPad', 'REDMI Series ', 'Housse', '13',
    ];
    final familles = ProduitFamille.groupBy([for (var i = 0; i < noms.length; i++) groupe(noms[i], 'art $i')]);
    expect(familles.map((f) => f.nom).toList(), [
      '13', 'AirPods', 'Cache Ecran', 'Housse', 'iPad',
      'iPhone Series 7', 'iPhone Series 11', 'iPhone Series 14', 'iPhone Series 18', 'iPhone Series X',
      'Pièce', 'Pieces', 'REDMI Series', 'service', ' Watch',
    ]);
  });

  test('"iPhone Series  15" et "iPhone Series 15" : une seule famille', () {
    final familles = ProduitFamille.groupBy([groupe('iPhone Series  15', 'a'), groupe('iPhone Series 15', 'b')]);
    expect(familles.length, 1);
    expect(familles.single.groups.length, 2);
  });

  test("adresse Bluetooth : MAC (Android) et identifiant UUID (iPhone)", () {
    expect(PrinterConfig.normaliserMac('8c:aa:b5:12:34:56'), '8C:AA:B5:12:34:56');
    expect(PrinterConfig.normaliserMac('8c3b2a10-1234-5678-9abc-def012345678'), '8C3B2A10-1234-5678-9ABC-DEF012345678');
    expect(PrinterConfig.normaliserMac('8C3B2A10'), isNull);
  });
}
