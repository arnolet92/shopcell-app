/// Reflète une ligne renvoyée par `Mob/produits_gestion` (ou `Mob/allprod`),
/// équivalent JSON de application/models/Produits.php::select_func().
///
/// Chaque ligne représente une unité physique (souvent identifiée par un
/// numéro de série / IMEI) ; l'écran "Gestion d'article" les regroupe par
/// désignation, à l'identique de la vue web `tabproduit2.php`.
class ProduitModel {
  ProduitModel({
    required this.idProduits,
    required this.designation,
    required this.codeProduits,
    required this.codeBarProduits,
    required this.numSerie,
    required this.imei1,
    required this.imei2,
    required this.qteProduits,
    required this.prixUnitaire,
    required this.prixAchats,
    required this.prixRevient,
    required this.totalStock,
    required this.description,
    required this.nomMarque,
    required this.nomTypePiece,
    required this.nomSousCategoriePiece,
    required this.nomCarton,
    required this.nomDefaut,
    required this.nomLieu,
    required this.nomFrns,
    required this.nomModel,
    required this.nomSysteme,
    required this.nomSousType,
    required this.imgProduit,
    this.isReparationProduits = false,
    this.isEchangeReservation = false,
    this.isEnquete = false,
    this.motifEnquete,
    this.enqueteAt,
    this.motifReparationProduits,
    this.isRepareeProduits = false,
    this.produitApresEchange = false,
    this.bulk,
    this.isAchat = false,
    this.achatAttente = false,
  });

  final String idProduits;
  final String designation;
  final String? codeProduits;
  final String? codeBarProduits;
  final String? numSerie;
  final String? imei1;
  final String? imei2;
  final double qteProduits;
  final double prixUnitaire;
  final double prixAchats;
  final double prixRevient;
  final double totalStock;
  final String? description;
  final String? nomMarque; // "Capacité"
  final String? nomTypePiece; // "Couleur"
  final String? nomSousCategoriePiece; // "Batterie"
  final String? nomCarton;
  final String? nomDefaut;
  final String? nomLieu;
  final String? nomFrns; // Fournisseur
  final String? nomModel; // "Modèle"
  final String? nomSysteme; // "Système"
  final String? nomSousType; // Famille
  final String? imgProduit;
  final bool isReparationProduits; // actuellement en réparation
  /// Article bloqué par un échange en réservation (ancien ou nouveau) :
  /// jamais vendable tant que la réservation n'est ni validée ni annulée.
  final bool isEchangeReservation;
  /// Article mis en enquête par le patron : hors listes et hors vente.
  final bool isEnquete;
  final String? motifEnquete;
  final String? enqueteAt;
  final String? motifReparationProduits;
  final bool isRepareeProduits; // a déjà été réparé (historique)
  /// Repris en échange, en attente de remise en stock explicite (voir
  /// Produit/lst_apres_echange côté web).
  final bool produitApresEchange;
  /// Lot en gros ("Mettre en achat" du formulaire de création) : voir
  /// Produit/lst_achat_confirme et Produit/lst_achat_attente côté web.
  final String? bulk;
  final bool isAchat;
  final bool achatAttente;

  /// URL réelle de la photo, sur le même principe que
  /// `Media::get_url_file($id, $img, 'photo', 'produit', false)` côté web :
  /// `<base>/uploads/photo/produit/<id_produits>/<img_produit>`.
  String? imageUrl(String baseUrl) {
    if (imgProduit == null) return null;
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    return '$base/uploads/photo/produit/$idProduits/$imgProduit';
  }

  static double _d(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse('$v') ?? 0;
  }

  static String? _s(dynamic v) {
    if (v == null) return null;
    final s = '$v'.trim();
    return s.isEmpty ? null : s;
  }

  factory ProduitModel.fromJson(Map<String, dynamic> json) {
    return ProduitModel(
      idProduits: '${json['id_produits'] ?? ''}',
      designation: _s(json['designation_produits']) ?? 'Sans désignation',
      codeProduits: _s(json['code_produits']),
      codeBarProduits: _s(json['code_bar_produits']),
      numSerie: _s(json['num_serie']),
      imei1: _s(json['imei1']),
      imei2: _s(json['imei2']),
      qteProduits: _d(json['qte_produits']),
      prixUnitaire: _d(json['prix_unitaire']),
      prixAchats: _d(json['prix_achats']),
      prixRevient: _d(json['prix_revient_produits']),
      totalStock: _d(json['total_stock']),
      description: _s(json['description']),
      nomMarque: _s(json['nom_marque']),
      nomTypePiece: _s(json['nom_type_piece']),
      nomSousCategoriePiece: _s(json['nom_sous_categorie_piece']),
      nomCarton: _s(json['nom_carton']),
      nomDefaut: _s(json['nom_defaut']),
      nomLieu: _s(json['nom_lieu']),
      nomFrns: _s(json['nom_frns']),
      nomModel: _s(json['nom_model']),
      nomSysteme: _s(json['nom_systeme']),
      nomSousType: _s(json['nom_sous_type']),
      imgProduit: _s(json['img_produit']),
      isReparationProduits: _d(json['isreparation_produits']) == 1,
      isEchangeReservation: _d(json['is_echange_reservation']) == 1,
      isEnquete: _d(json['is_enquete']) == 1,
      motifEnquete: _s(json['motif_enquete']),
      enqueteAt: _s(json['enquete_at']),
      motifReparationProduits: _s(json['motif_reparation_produits']),
      isRepareeProduits: _d(json['isreparee_produits']) == 1,
      produitApresEchange: _d(json['produit_apres_echange']) == 1,
      bulk: _s(json['bulk']),
      isAchat: _d(json['is_achat']) == 1,
      achatAttente: _d(json['achat_attente']) == 1,
    );
  }

  static String _normalize(String designation) =>
      designation.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// Reproduit `$images_par_designation` de `allproduct.php`/`tabproduit2.php` :
/// beaucoup d'unités partagent la même désignation (même modèle de
/// téléphone) mais une seule a une photo — on la réutilise pour toutes les
/// unités de ce modèle plutôt que de n'afficher une image que pour l'unité
/// qui la possède réellement.
///
/// La liste chargée à l'écran (Vente/Gestion) est déjà filtrée par stock
/// (`qte_produits>0`, `isvendable=1`...), donc l'unité qui porte la photo
/// d'un modèle peut très bien être absente de cette liste. On complète donc
/// toujours avec la carte globale non filtrée renvoyée par
/// `Mob/images_par_designation` (voir `ProduitService.loadImagesParDesignation`),
/// qui est prioritaire sur ce qui a pu être trouvé localement.
class ProduitImageResolver {
  ProduitImageResolver(List<ProduitModel> produits, String? baseUrl) {
    if (baseUrl == null) return;
    for (final p in produits) {
      final url = p.imageUrl(baseUrl);
      if (url == null) continue;
      _byDesignation.putIfAbsent(ProduitModel._normalize(p.designation), () => url);
    }
  }

  final Map<String, String> _byDesignation = {};

  void seedGlobalMap(Map<String, String> globalMap) {
    _byDesignation.addAll(globalMap);
  }

  String? resolve(ProduitModel produit, String? baseUrl) {
    if (baseUrl == null) return null;
    return produit.imageUrl(baseUrl) ?? _byDesignation[ProduitModel._normalize(produit.designation)];
  }
}

/// Groupe de produits partageant la même désignation normalisée
/// (même principe que `$groupedProducts` dans tabproduit2.php).
class ProduitGroup {
  ProduitGroup({required this.designation, required this.items});

  final String designation;
  final List<ProduitModel> items;

  double get totalStock => items.fold(0.0, (sum, p) => sum + p.totalStock);
  double get totalAchat =>
      items.fold(0.0, (sum, p) => sum + (p.totalStock * p.prixAchats));
  /// "Achat confirmé" (Produit/lst_achat_confirme) uniquement : le "Total
  /// achat" de chaque entête reflète le prix de REVIENT (achat + charges),
  /// pas le prix d'achat brut — voir tabproduit2.php côté web.
  double get totalRevient =>
      items.fold(0.0, (sum, p) => sum + (p.totalStock * p.prixRevient));

  /// Ventilation du stock par "capacité" (marque), comme `$stockByCapacity`.
  Map<String, double> get stockByCapacity {
    final map = <String, double>{};
    for (final p in items) {
      final key = p.nomMarque;
      if (key == null) continue;
      map[key] = (map[key] ?? 0) + p.totalStock;
    }
    return map;
  }

  /// Ventilation du stock par lieu de stockage, comme `$stockByLocation`.
  Map<String, double> get stockByLocation {
    final map = <String, double>{};
    for (final p in items) {
      final key = p.nomLieu;
      if (key == null) continue;
      map[key] = (map[key] ?? 0) + p.totalStock;
    }
    return map;
  }

  /// Nombre par fournisseur (stock ; 1 par unité vendue à stock nul), comme
  /// `$nbByFrns` dans tabproduit2.php.
  Map<String, double> get nbByFournisseur {
    final map = <String, double>{};
    for (final p in items) {
      final key = fournisseurLabel(p);
      map[key] = (map[key] ?? 0) + (p.totalStock > 0 ? p.totalStock : 1);
    }
    final keys = map.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {for (final k in keys) k: map[k]!};
  }

  static String fournisseurLabel(ProduitModel p) {
    final n = (p.nomFrns ?? '').trim();
    return n.isEmpty ? 'Sans fournisseur' : n;
  }

  /// Famille (sous_type_produit) du groupe : la plus fréquente parmi ses
  /// unités, comme `$famCountByDesig` dans tabproduit2.php côté web.
  String get famille {
    final count = <String, int>{};
    for (final p in items) {
      // Espaces multiples ramenés à un seul : "iPhone Series  15" et
      // "iPhone Series 15" sont la même famille.
      final f = (p.nomSousType ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
      final k = f.isEmpty ? ProduitFamille.sansFamille : f;
      count[k] = (count[k] ?? 0) + 1;
    }
    if (count.isEmpty) return ProduitFamille.sansFamille;
    return count.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  static List<ProduitGroup> groupBy(List<ProduitModel> produits) {
    final map = <String, List<ProduitModel>>{};
    for (final p in produits) {
      final key = p.designation.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
      map.putIfAbsent(key, () => []).add(p);
    }
    final groups = map.entries
        .map((e) => ProduitGroup(designation: e.value.first.designation, items: e.value))
        .toList();
    groups.sort((a, b) => _compareAlphaBeforeDigits(a.designation.toLowerCase(), b.designation.toLowerCase()));
    return groups;
  }

  static bool _isDigitAt(String s, int i) {
    if (i >= s.length) return false;
    final c = s.codeUnitAt(i);
    return c >= 0x30 && c <= 0x39;
  }

  /// Même règle de tri que côté web (`tabproduit2.php`) : les désignations
  /// commençant par une lettre passent avant celles commençant par un
  /// chiffre, puis tri "naturel" (numérique) à l'intérieur de chaque groupe
  /// pour que "2" passe avant "10" au lieu d'un tri alphabétique strict.
  static int _compareAlphaBeforeDigits(String a, String b) {
    final aDigit = _isDigitAt(a, 0);
    final bDigit = _isDigitAt(b, 0);
    if (aDigit != bDigit) return aDigit ? 1 : -1;
    return _naturalCompare(a, b);
  }

  static final RegExp _runRegExp = RegExp(r'\d+|\D+');

  static int _naturalCompare(String a, String b) {
    final ra = _runRegExp.allMatches(a).map((m) => m.group(0)!).toList();
    final rb = _runRegExp.allMatches(b).map((m) => m.group(0)!).toList();
    final len = ra.length < rb.length ? ra.length : rb.length;
    for (var i = 0; i < len; i++) {
      final sa = ra[i], sb = rb[i];
      final na = int.tryParse(sa);
      final nb = int.tryParse(sb);
      final cmp = (na != null && nb != null) ? na.compareTo(nb) : sa.compareTo(sb);
      if (cmp != 0) return cmp;
    }
    return ra.length.compareTo(rb.length);
  }
}

/// Premier niveau de l'arborescence de "Gestion d'article" : une famille
/// (sous_type_produit) et ses désignations — même principe que
/// l'arborescence par famille de Produit/lst côté web (tabproduit2.php).
class ProduitFamille {
  ProduitFamille({required this.nom, required this.groups});

  static const sansFamille = 'Sans famille';

  /// Valeur d'une capacité en Go pour le tri ("1To" = 1024 Go, après
  /// "512Go") ; le premier nombre sinon (ex. "12/256Go" -> 12).
  static int capaciteEnGo(String s) {
    final m = RegExp(r'(\d+)\s*(to|tb)\b', caseSensitive: false).firstMatch(s);
    if (m != null) return (int.tryParse(m.group(1)!) ?? 0) * 1024;
    return int.tryParse(RegExp(r'\d+').firstMatch(s)?.group(0) ?? '') ?? 0;
  }

  final String nom;
  final List<ProduitGroup> groups;

  double get totalStock => groups.fold(0.0, (s, g) => s + g.totalStock);
  double get totalAchat => groups.fold(0.0, (s, g) => s + g.totalAchat);
  double get totalRevient => groups.fold(0.0, (s, g) => s + g.totalRevient);
  int get nbUnites => groups.fold(0, (s, g) => s + g.items.length);
  int get nbReparation => groups.fold(0, (s, g) => s + g.items.where((p) => p.isReparationProduits).length);

  /// Stock par capacité sur toute la famille, trié numériquement.
  List<MapEntry<String, double>> get capacites {
    final map = <String, double>{};
    for (final g in groups) {
      g.stockByCapacity.forEach((k, v) => map[k] = (map[k] ?? 0) + v);
    }
    int n(String s) => ProduitFamille.capaciteEnGo(s);
    final list = map.entries.toList()
      ..sort((a, b) {
        final c = n(a.key).compareTo(n(b.key));
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    return list;
  }

  /// Nom sans symbole de tête (ex. logo Apple devant "Watch"), pour le tri
  /// et les initiales.
  static String _nomNu(String s) => s.replaceFirst(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '');

  String get initiales {
    final mots = _nomNu(nom).trim().split(RegExp(r'\s+'));
    final buf = StringBuffer();
    for (final m in mots) {
      final c = RegExp(r'[\p{L}\p{N}]', unicode: true).firstMatch(m)?.group(0);
      if (c != null) buf.write(c.toUpperCase());
      if (buf.length >= 2) break;
    }
    return buf.isEmpty ? '?' : buf.toString();
  }

  /// Regroupe des désignations par famille ; ordre des désignations
  /// conservé, familles par ordre alphabétique, "Sans famille" en dernier.
  static List<ProduitFamille> groupBy(List<ProduitGroup> groups) {
    final map = <String, List<ProduitGroup>>{};
    for (final g in groups) {
      map.putIfAbsent(g.famille, () => []).add(g);
    }
    final list = map.entries.map((e) => ProduitFamille(nom: e.key, groups: e.value)).toList();
    list.sort((a, b) {
      if (a.nom == sansFamille) return 1;
      if (b.nom == sansFamille) return -1;
      return comparerNoms(a.nom, b.nom);
    });
    return list;
  }

  static const _accents = {
    'à': 'a', 'â': 'a', 'ä': 'a', 'á': 'a', 'ã': 'a', 'å': 'a', 'ç': 'c', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
    'î': 'i', 'ï': 'i', 'í': 'i', 'ì': 'i', 'ô': 'o', 'ö': 'o', 'ó': 'o', 'ò': 'o', 'õ': 'o', 'ù': 'u', 'û': 'u',
    'ü': 'u', 'ú': 'u', 'ÿ': 'y', 'ñ': 'n', 'œ': 'oe', 'æ': 'ae',
  };

  /// Clé de tri : sans symbole de tête (logo Apple), minuscules, sans
  /// accents, espaces multiples ramenés à un seul.
  static String cleTri(String nom) {
    final base = _nomNu(nom).trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final buf = StringBuffer();
    for (final r in base.runes) {
      final ch = String.fromCharCode(r);
      buf.write(_accents[ch] ?? ch);
    }
    return buf.toString();
  }

  /// Ordre alphabétique "naturel" : les nombres sont comparés comme des
  /// nombres ("Series 7" avant "Series 11"), accents, casse et espaces
  /// multiples ignorés.
  static int comparerNoms(String a, String b) {
    final re = RegExp(r'\d+|\D+');
    final ta = re.allMatches(cleTri(a)).map((m) => m.group(0)!).toList();
    final tb = re.allMatches(cleTri(b)).map((m) => m.group(0)!).toList();
    for (var i = 0; i < ta.length && i < tb.length; i++) {
      final na = int.tryParse(ta[i]);
      final nb = int.tryParse(tb[i]);
      final c = (na != null && nb != null) ? na.compareTo(nb) : ta[i].compareTo(tb[i]);
      if (c != 0) return c;
    }
    final c = ta.length.compareTo(tb.length);
    return c != 0 ? c : a.compareTo(b);
  }
}
