import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../models/lookup_model.dart';
import '../../models/produit_model.dart';
import '../../models/user_model.dart';
import '../../services/app_data_cache.dart';
import '../../services/auth_service.dart';
import '../../services/cart_service.dart';
import '../../services/produit_service.dart';
import '../echange/echange_simulation_screen.dart';
import '../vente/cart_screen.dart';
import 'produit_form_screen.dart';
import 'widgets/achat_confirme_widgets.dart';
import 'widgets/produit_famille_header.dart';
import 'widgets/produit_filter_bar.dart';
import 'widgets/produit_group_card.dart';
import 'widgets/stat_bar.dart';

/// Écran "Gestion d'article" — reprend l'organisation d'affichage de
/// `http://.../Produit/lst` côté web : barre de recherche + filtres
/// (famille, capacité, couleur, batterie, carton, défaut), les 3 vues
/// (Tous / En attente / Vendus, comme `Produit::lst()`/`lst_attente()`/
/// `lst_vente()`), la création/modification d'article, et une liste
/// d'articles regroupés par désignation, chaque groupe ventilé par
/// capacité/lieu de stockage (même logique que tabproduit2.php).
class ProduitListScreen extends StatefulWidget {
  const ProduitListScreen({super.key});

  @override
  State<ProduitListScreen> createState() => _ProduitListScreenState();
}

class _ProduitListScreenState extends State<ProduitListScreen> {
  final _searchController = TextEditingController();
  // Arborescence par famille : familles ouvertes / refermées à la main
  // (une recherche ou un filtre qui ne renvoie que peu d'articles ouvre les
  // familles d'office, sauf celles refermées explicitement).
  final Set<String> _famillesOuvertes = {};
  final Set<String> _famillesFermees = {};
  Timer? _debounce;

  ProduitFilters _filters = ProduitFilters.empty();
  FilterSelection _selection = FilterSelection.empty;
  String _query = '';
  ProduitVue _vue = ProduitVue.tous;

  List<ProduitModel> _produits = [];
  bool _loading = true;
  String? _error;
  String? _baseUrl;
  UserModel? _user;
  Map<String, String> _imagesParDesignation = {};

  // Onglet "Achat confirmé" : panneau "classeurs" par bulk (voir
  // Produit/lst_achat_confirme côté web). '__tous__'/'__sans_bulk__' sont
  // des repères spéciaux, sinon un nom de bulk existant.
  String _bulkFiltreActif = '__sans_bulk__';
  final Set<String> _selectedBulkIds = {};
  bool get _canOrganizeBulk => _user?.role == 'patron' || _user?.role == 'gerant';
  // Compte "stock" : consultation seule (aucune action). Seuls patron,
  // gérant et magasinier peuvent créer/modifier un article.
  bool get _readOnly => _user?.isStock ?? false;
  bool get _canEdit => _user?.canEditArticle ?? false;
  // Tiroir des bulks de la page "Achat confirmé" (fermé par défaut, ouvert par
  // l'icône dossier de l'en-tête) — distinct du tiroir principal de HomeShell.
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    CartService.instance.addListener(_onCartChanged);
    // Écran persistant (IndexedStack de HomeShell) : sans cet abonnement,
    // une vente/annulation/échange effectué depuis un autre écran (qui
    // invalide le cache produits) ne rafraîchit cette liste qu'au
    // redémarrage complet de l'app.
    AppDataCache.instance.addListener(_onProduitsCacheChanged);
    _bootstrap();
    ApiClient.instance.baseUrl.then((url) {
      if (!mounted) return;
      setState(() => _baseUrl = url);
      if (url != null) {
        ProduitService.instance.loadImagesParDesignation(url).then((map) {
          if (mounted) setState(() => _imagesParDesignation = map);
        });
      }
    });
    AuthService.instance.currentUser.then((user) {
      if (mounted) setState(() => _user = user);
    });
  }

  @override
  void dispose() {
    CartService.instance.removeListener(_onCartChanged);
    AppDataCache.instance.removeListener(_onProduitsCacheChanged);
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onCartChanged() {
    if (mounted) setState(() {});
  }

  void _onProduitsCacheChanged() {
    // Ne recharge que si le cache a bien été invalidé (pas à chaque
    // notification d'un autre domaine, ex: facturesPayees) — cet écran fait
    // toujours un vrai appel réseau (filtres actifs), pas la peine de le
    // déclencher pour rien.
    if (AppDataCache.instance.produits == null) _reload();
  }

  void _addToCart(ProduitModel p) {
    CartService.instance.add(p, qte: 1);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(duration: const Duration(milliseconds: 900), content: Text('${p.designation} ajouté au ticket')),
    );
  }

  Future<void> _openCart() async {
    if (_user == null) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CartScreen(user: _user!, baseUrl: _baseUrl)));
  }

  Future<void> _bootstrap() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        ProduitService.instance.loadFilters(),
        ProduitService.instance.loadArticles(vue: _vue),
      ]);
      if (!mounted) return;
      setState(() {
        _filters = results[0] as ProduitFilters;
        _produits = results[1] as List<ProduitModel>;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Impossible de charger les articles.';
      });
    }
  }

  void _onSearchChanged(String value) {
    setState(() => _query = value);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _reload);
  }

  void _onSelectionChanged(FilterSelection selection) {
    setState(() => _selection = selection);
    _reload();
  }

  void _onVueChanged(ProduitVue vue) {
    setState(() {
      _vue = vue;
      _bulkFiltreActif = '__sans_bulk__';
      _selectedBulkIds.clear();
      // La page "Achat confirmé" n'a ni champ de recherche ni filtres
      // (famille, capacité...) : on ne garde surtout pas ceux d'un autre
      // onglet, qui filtreraient la liste sans qu'on puisse les voir.
      if (vue == ProduitVue.achatConfirme) {
        _query = '';
        _selection = FilterSelection.empty;
        _searchController.clear();
      }
    });
    _reload();
  }

  void _onBulkFiltreChanged(String filtre) {
    setState(() {
      _bulkFiltreActif = filtre;
      _selectedBulkIds.clear();
    });
  }

  void _onBulkCheckChanged(String idProduits, bool checked) {
    setState(() {
      if (checked) {
        _selectedBulkIds.add(idProduits);
      } else {
        _selectedBulkIds.remove(idProduits);
      }
    });
  }

  Future<void> _entrerToutStock(String bulk) async {
    final ok = await _confirmDialog('Entrer tout ce lot en stock ?', 'Tous les articles du classeur "$bulk" deviendront vendables normalement.');
    if (!ok || !mounted) return;
    final result = await ProduitService.instance.entrerStockBulk(bulk: bulk);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Opération effectuée.' : 'Échec.'))),
    );
    if (result.success) {
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  void _toggleSelectAllBulk(List<ProduitModel> visibles) {
    final allSelected = visibles.isNotEmpty && visibles.every((p) => _selectedBulkIds.contains(p.idProduits));
    setState(() {
      if (allSelected) {
        for (final p in visibles) {
          _selectedBulkIds.remove(p.idProduits);
        }
      } else {
        for (final p in visibles) {
          _selectedBulkIds.add(p.idProduits);
        }
      }
    });
  }

  Future<void> _renommerBulk(String ancien) async {
    final controller = TextEditingController(text: ancien);
    final nouveau = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.bgCard,
        title: const Text('Renommer le classeur', style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w700)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: AppColors.textPrimary),
          decoration: const InputDecoration(
            enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: AppColors.border)),
            focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: AppColors.borderAccent)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Renommer', style: TextStyle(color: AppColors.accentLight, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (nouveau == null || nouveau.isEmpty || nouveau == ancien || !mounted) return;
    final result = await ProduitService.instance.renommerBulk(ancien: ancien, nouveau: nouveau);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Classeur renommé.' : 'Échec.'))),
    );
    if (result.success) {
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  Future<void> _ouvrirModalDeplacer(List<String> bulkNames) async {
    if (_selectedBulkIds.isEmpty) return;
    final selectedProduits = _produits.where((p) => _selectedBulkIds.contains(p.idProduits)).toList();
    final bulk = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _DeplacerBulkSheet(bulkNames: bulkNames, selectedProduits: selectedProduits),
    );
    if (bulk == null || bulk.trim().isEmpty || !mounted) return;
    final result = await ProduitService.instance.assignerBulk(ids: _selectedBulkIds.toList(), bulk: bulk.trim());
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Opération effectuée.' : 'Échec.'))),
    );
    if (result.success) {
      setState(() => _selectedBulkIds.clear());
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await ProduitService.instance.loadArticles(
        vue: _vue,
        recherche: _query,
        idFamille: _selection.familleId,
        idMarque: _selection.marqueId,
        idCouleur: _selection.couleurId,
        idBatterie: _selection.batterieId,
        idCarton: _selection.cartonId,
        idDefaut: _selection.defautId,
        idUser: _user?.idUser,
      );
      if (!mounted) return;
      setState(() {
        _produits = list;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Impossible de charger les articles.';
      });
    }
  }

  Future<void> _openCreate() async {
    if (_user == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ProduitFormScreen(filters: _filters, user: _user!)),
    );
    if (saved == true) _reload();
  }

  Future<void> _openEdit(ProduitModel p, String? imageUrl) async {
    if (_user == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ProduitFormScreen(filters: _filters, user: _user!, existing: p, existingImageUrl: imageUrl)),
    );
    if (saved == true) _reload();
  }

  Future<void> _valider(ProduitModel p, bool valider) async {
    final result = await ProduitService.instance.validerAttente(idProduits: p.idProduits, valider: valider);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Opération effectuée.' : 'Échec.'))),
    );
    if (result.success) {
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  Future<void> _remettreEnStock(ProduitModel p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.bgCard,
        title: const Text('Remettre en stock ?', style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w700)),
        content: const Text(
          'Cet article redeviendra visible et vendable normalement.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Confirmer', style: TextStyle(color: AppColors.accentLight, fontWeight: FontWeight.w700))),
        ],
      ),
    );
    if (ok != true) return;
    final result = await ProduitService.instance.remettreEnStock(idProduits: p.idProduits);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Article remis en stock.' : 'Échec.'))),
    );
    if (result.success) {
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  Future<String?> _promptMotif({required String title, required String confirmLabel, String? initial, String hint = 'Défaut / motif...'}) {
    final controller = TextEditingController(text: initial ?? '');
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.bgCard,
        title: Text(title, style: GoogleFonts.inter(color: AppColors.textPrimary, fontWeight: FontWeight.w700, fontSize: 16)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          style: const TextStyle(color: AppColors.textPrimary),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: AppColors.textMuted),
            enabledBorder: OutlineInputBorder(borderSide: const BorderSide(color: AppColors.border), borderRadius: BorderRadius.circular(10)),
            focusedBorder: OutlineInputBorder(borderSide: const BorderSide(color: AppColors.borderAccent), borderRadius: BorderRadius.circular(10)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: Text(confirmLabel, style: const TextStyle(color: AppColors.accentLight, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Future<void> _miseEnReparation(ProduitModel p) async {
    final motif = await _promptMotif(title: 'Mise en réparation', confirmLabel: 'Mettre en réparation', initial: p.motifReparationProduits);
    if (motif == null || !mounted) return;
    final result = await ProduitService.instance.miseEnReparation(idProduits: p.idProduits, motif: motif);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Opération effectuée.' : 'Échec.'))),
    );
    if (result.success) {
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  bool get _isPatron => _user?.role == 'patron';

  Future<void> _apresEnquete(SaveProduitResult result) async {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Opération effectuée.' : 'Échec.'))),
    );
    if (result.success) {
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  // Articles en enquête : réservé au patron (revérifié côté serveur).
  Future<void> _miseEnEnquete(ProduitModel p) async {
    final motif = await _promptMotif(title: 'Mise en enquête', confirmLabel: 'Mettre en enquête', hint: "Motif de l'enquête (obligatoire)");
    if (motif == null || !mounted) return;
    if (motif.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Le motif est obligatoire.')));
      return;
    }
    await _apresEnquete(await ProduitService.instance.miseEnEnquete(idProduits: p.idProduits, motif: motif, idUser: _user!.idUser));
  }

  Future<void> _remettreStockEnquete(ProduitModel p) async {
    final ok = await _confirmDialog('Remettre en stock ?', "Cet article sortira de l'enquête et redeviendra visible et vendable.");
    if (!ok || !mounted) return;
    await _apresEnquete(await ProduitService.instance.remettreStockEnquete(idProduits: p.idProduits, idUser: _user!.idUser));
  }

  Future<void> _supprimerEnquete(ProduitModel p) async {
    final motif = await _promptMotif(title: "Supprimer l'article", confirmLabel: 'Continuer', hint: 'Motif de la suppression (obligatoire)');
    if (motif == null || !mounted) return;
    if (motif.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Le motif de la suppression est obligatoire.')));
      return;
    }
    final ok = await _confirmDialog('Supprimer définitivement ?', "${p.designation}\nL'article sera retiré du stock. Le motif est conservé.");
    if (!ok || !mounted) return;
    await _apresEnquete(await ProduitService.instance.supprimerEnquete(idProduits: p.idProduits, motif: motif, idUser: _user!.idUser));
  }

  Future<void> _terminerReparation(ProduitModel p) async {
    final motif = await _promptMotif(title: 'Terminer la réparation', confirmLabel: 'Enregistrer', initial: p.motifReparationProduits);
    if (motif == null || !mounted) return;
    final result = await ProduitService.instance.terminerReparation(idProduits: p.idProduits, motif: motif);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Opération effectuée.' : 'Échec.'))),
    );
    if (result.success) {
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  Future<bool> _confirmDialog(String title, String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.bgCard,
        title: Text(title, style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w700)),
        content: Text(message, style: const TextStyle(color: AppColors.textSecondary)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Confirmer', style: TextStyle(color: AppColors.accentLight, fontWeight: FontWeight.w700))),
        ],
      ),
    );
    return ok == true;
  }

  // Onglet "Achat confirmé" — équivalent de Produit::entrer_en_stock_achat().
  Future<void> _entrerEnStockAchat(ProduitModel p) async {
    final ok = await _confirmDialog('Entrer en stock ?', 'Cet article deviendra vendable normalement.');
    if (!ok || !mounted) return;
    final result = await ProduitService.instance.entrerEnStockAchat(idProduits: p.idProduits);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Article entré en stock.' : 'Échec.'))),
    );
    if (result.success) {
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  // Onglet "Achat en attente" (patron uniquement) — équivalent de
  // Produit::confirmer_achat().
  Future<void> _confirmerAchat(ProduitModel p) async {
    final ok = await _confirmDialog('Confirmer cet achat ?', '');
    if (!ok || !mounted) return;
    final result = await ProduitService.instance.confirmerAchat(idProduits: p.idProduits);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Achat confirmé.' : 'Échec.'))),
    );
    if (result.success) {
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  // Bouton "Mettre en achat" de l'onglet "En attente" (patron uniquement) —
  // équivalent de Produit::mettre_en_achat_depuis_attente().
  Future<void> _mettreEnAchatDepuisAttente(ProduitModel p) async {
    final ok = await _confirmDialog('Mettre cet article en achat ?', '');
    if (!ok || !mounted) return;
    final result = await ProduitService.instance.mettreEnAchatDepuisAttente(idProduits: p.idProduits);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message ?? (result.success ? 'Article mis en achat.' : 'Échec.'))),
    );
    if (result.success) {
      AppDataCache.instance.invalidate(CacheDomain.produits);
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAchatConfirmeVue = _vue == ProduitVue.achatConfirme;
    final groups = isAchatConfirmeVue ? const <ProduitGroup>[] : ProduitGroup.groupBy(_produits);
    final familles = ProduitFamille.groupBy(groups);
    final stockGlobal = familles.fold(0.0, (s, f) => s + f.totalStock);
    final ouvertureAuto = familles.length == 1 || groups.length <= 6 || _searchController.text.trim().isNotEmpty;
    bool estOuverte(ProduitFamille f) =>
        ouvertureAuto ? !_famillesFermees.contains(f.nom) : _famillesOuvertes.contains(f.nom);
    // Liste à plat pour le SliverList : entête de famille puis, si elle est
    // ouverte, ses désignations (cartes habituelles).
    final entrees = <Object>[];
    for (final f in familles) {
      entrees.add(f);
      if (estOuverte(f)) {
        for (var i = 0; i < f.groups.length; i++) {
          entrees.add(_GroupeDeFamille(f, f.groups[i], dernier: i == f.groups.length - 1));
        }
      }
    }
    void basculerFamille(ProduitFamille f) {
      setState(() {
        if (estOuverte(f)) {
          _famillesOuvertes.remove(f.nom);
          _famillesFermees.add(f.nom);
        } else {
          _famillesOuvertes.add(f.nom);
          _famillesFermees.remove(f.nom);
        }
      });
    }
    final toutesOuvertes = familles.isNotEmpty && familles.every(estOuverte);
    void basculerToutes() {
      setState(() {
        for (final f in familles) {
          if (toutesOuvertes) {
            _famillesOuvertes.remove(f.nom);
            _famillesFermees.add(f.nom);
          } else {
            _famillesOuvertes.add(f.nom);
            _famillesFermees.remove(f.nom);
          }
        }
      });
    }
    final valeurVente = _produits.fold(0.0, (sum, p) => sum + (p.totalStock * p.prixUnitaire));
    final valeurAchat = _produits.fold(0.0, (sum, p) => sum + (p.totalStock * p.prixAchats));
    // Comptes hors patron/gérant/magasinier : n'affichent que prix de vente,
    // modèle, n° de série, IMEI et batterie sur les articles (le rôle n'est
    // pas encore chargé -> restriction par défaut, par sécurité).
    final fullAccess = _user?.hasFullArticleAccess ?? false;
    // Caissier : tous les détails sauf prix d'achat/revient/fournisseur.
    final restrictedInfo = !(fullAccess || (_user?.isCaissier ?? false));
    final hidePrixAchat = !fullAccess;
    final showFournisseur = _user?.canSeeFournisseur ?? false;

    // Panneau "classeurs" (onglet "Achat confirmé") : comptage par bulk,
    // calculé côté client à partir de la liste déjà chargée (pas d'appel
    // réseau supplémentaire par filtre, voir Produit/lst_achat_confirme
    // côté web pour l'équivalent serveur).
    final bulkCounts = <String, int>{};
    var sansBulkCount = 0;
    if (isAchatConfirmeVue) {
      for (final p in _produits) {
        final b = (p.bulk ?? '').trim();
        if (b.isEmpty) {
          sansBulkCount++;
        } else {
          bulkCounts[b] = (bulkCounts[b] ?? 0) + 1;
        }
      }
    }
    final bulkNames = bulkCounts.keys.toList()..sort();
    List<ProduitModel> achatFiltres = const [];
    if (isAchatConfirmeVue) {
      if (_bulkFiltreActif == '__tous__') {
        achatFiltres = _produits;
      } else if (_bulkFiltreActif == '__sans_bulk__') {
        achatFiltres = _produits.where((p) => (p.bulk ?? '').trim().isEmpty).toList();
      } else {
        achatFiltres = _produits.where((p) => (p.bulk ?? '').trim() == _bulkFiltreActif).toList();
      }
    }
    // Même présentation groupée par désignation que les autres onglets
    // (voir Produit/lst côté web), au lieu d'une simple liste à plat.
    final achatGroups = isAchatConfirmeVue ? ProduitGroup.groupBy(achatFiltres) : const <ProduitGroup>[];
    final isAchatSansBulk = _bulkFiltreActif == '__sans_bulk__';
    final isAchatBulkNomme = isAchatConfirmeVue && !isAchatSansBulk && _bulkFiltreActif != '__tous__';

    final cart = CartService.instance;

    if (isAchatConfirmeVue) {
      // Page "Achat confirmé" : pas d'en-tête de stats (déplacées en pied de
      // page), ni recherche ni filtres ; les menus "Sans bulk"/"Afficher
      // tout"/bulks sont dans un tiroir à gauche, fermé par défaut ; le titre
      // suit le menu choisi ; "Créer un article" se réduit à un "+".
      final valeurStockAchat = achatFiltres.fold(0.0, (sum, p) => sum + (p.totalStock * p.prixUnitaire));
      // "Total achat" de cette page = coût réel (prix de revient), pas le
      // prix d'achat brut — même règle que les entêtes de groupe ci-dessous.
      final valeurAchatAchat = achatFiltres.fold(0.0, (sum, p) => sum + (p.totalStock * p.prixRevient));
      return Scaffold(
        key: _scaffoldKey,
        backgroundColor: AppColors.bgDeep,
        drawerEnableOpenDragGesture: false,
        drawer: AchatBulkDrawer(
          filtreActif: _bulkFiltreActif,
          totalCount: _produits.length,
          sansBulkCount: sansBulkCount,
          bulkCounts: bulkCounts,
          bulkNames: bulkNames,
          onChanged: _onBulkFiltreChanged,
          canRename: _canOrganizeBulk,
          onRename: _renommerBulk,
        ),
        floatingActionButton: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (!cart.isEmpty && !_readOnly) ...[
              FloatingActionButton.extended(
                heroTag: 'produit-cart-fab',
                onPressed: _openCart,
                backgroundColor: AppColors.green,
                icon: const Icon(Icons.shopping_cart_rounded, color: Colors.black),
                label: Text(
                  '${cart.count} · ${cart.total.toStringAsFixed(0)} Ar',
                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_canEdit) FloatingActionButton(
              heroTag: 'produit-create-fab',
              tooltip: 'Créer un article',
              onPressed: _openCreate,
              backgroundColor: AppColors.accent,
              child: const Icon(Icons.add_rounded, color: Colors.white, size: 28),
            ),
          ],
        ),
        bottomNavigationBar: AchatFooterBar(
          nbArticles: achatFiltres.length,
          valeurStock: valeurStockAchat,
          valeurAchat: valeurAchatAchat,
          restrictedInfo: hidePrixAchat,
        ),
        body: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: AppColors.accentLight,
            backgroundColor: AppColors.bgCard,
            onRefresh: _bootstrap,
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: AchatConfirmeHeader(
                    titre: titreBulkFiltre(_bulkFiltreActif),
                    sousTitre: 'Achat confirmé · ${achatFiltres.length} article${achatFiltres.length > 1 ? 's' : ''}',
                    onMenu: () => _scaffoldKey.currentState?.openDrawer(),
                  ),
                ),
                SliverToBoxAdapter(child: _VueTabs(vue: _vue, onChanged: _onVueChanged, stockOnly: _readOnly, patron: _isPatron)),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                if (isAchatBulkNomme && _canOrganizeBulk) ...[
                  SliverToBoxAdapter(
                    child: _EntrerToutStockHeader(bulk: _bulkFiltreActif, onTap: () => _entrerToutStock(_bulkFiltreActif)),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 10)),
                ],
                if (_canOrganizeBulk) ...[
                  SliverToBoxAdapter(
                    child: _SelectionToolbar(
                      allSelected: achatFiltres.isNotEmpty && achatFiltres.every((p) => _selectedBulkIds.contains(p.idProduits)),
                      onToggleSelectAll: () => _toggleSelectAllBulk(achatFiltres),
                      count: _selectedBulkIds.length,
                      onDeplacer: () => _ouvrirModalDeplacer(bulkNames),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 10)),
                ],
                if (_loading)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: CircularProgressIndicator(color: AppColors.accentLight)),
                  )
                else if (_error != null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _ErrorState(message: _error!, onRetry: _reload),
                  )
                else if (achatGroups.isEmpty)
                  const SliverFillRemaining(hasScrollBody: false, child: _EmptyState())
                else
                  SliverList.builder(
                    itemCount: achatGroups.length,
                    itemBuilder: (context, i) => ProduitGroupCard(
                      group: achatGroups[i],
                      baseUrl: _baseUrl,
                      imagesParDesignation: _imagesParDesignation,
                      restrictedInfo: restrictedInfo,
                      hidePrixAchat: hidePrixAchat,
                      showFournisseur: showFournisseur,
                      isAchatConfirmeVue: true,
                      onEdit: _canEdit ? (p, imageUrl) => _openEdit(p, imageUrl) : null,
                      onEntrerEnStockAchat: _readOnly ? null : _entrerEnStockAchat,
                      selectionMode: _canOrganizeBulk,
                      selectedIds: _selectedBulkIds,
                      onCheckChanged: _onBulkCheckChanged,
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 90)),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.bgDeep,
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!cart.isEmpty && !_readOnly) ...[
            FloatingActionButton.extended(
              heroTag: 'produit-cart-fab',
              onPressed: _openCart,
              backgroundColor: AppColors.green,
              icon: const Icon(Icons.shopping_cart_rounded, color: Colors.black),
              label: Text(
                '${cart.count} · ${cart.total.toStringAsFixed(0)} Ar',
                style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_canEdit) FloatingActionButton.extended(
            heroTag: 'produit-create-fab',
            onPressed: _openCreate,
            backgroundColor: AppColors.accent,
            icon: const Icon(Icons.add_rounded, color: Colors.white),
            label: const Text('Créer un article', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.accentLight,
          backgroundColor: AppColors.bgCard,
          onRefresh: _bootstrap,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: AppColors.accentGlow,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: const Icon(Icons.inventory_2_rounded, size: 17, color: AppColors.accentLight),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        "Gestion d'article",
                        style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(child: _VueTabs(vue: _vue, onChanged: _onVueChanged, stockOnly: _readOnly, patron: _isPatron)),
              const SliverToBoxAdapter(child: SizedBox(height: 10)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: StatBar(
                    nbArticles: _produits.length,
                    valeurStock: valeurVente,
                    valeurAchat: valeurAchat,
                    restrictedInfo: hidePrixAchat,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ProduitFilterBar(
                  searchController: _searchController,
                  onSearchChanged: _onSearchChanged,
                  filters: _filters,
                  selection: _selection,
                  onSelectionChanged: _onSelectionChanged,
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 4)),
              if (_loading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator(color: AppColors.accentLight)),
                )
              else if (_error != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _ErrorState(message: _error!, onRetry: _reload),
                )
              else if (groups.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyState(),
                )
              else ...[
                SliverToBoxAdapter(
                  child: _FamillesBarre(
                    nbFamilles: familles.length,
                    toutesOuvertes: toutesOuvertes,
                    onBasculer: basculerToutes,
                  ),
                ),
                SliverList.builder(
                  itemCount: entrees.length,
                  itemBuilder: (context, i) {
                    final e = entrees[i];
                    if (e is ProduitFamille) {
                      return ProduitFamilleHeader(
                        famille: e,
                        ouverte: estOuverte(e),
                        onTap: () => basculerFamille(e),
                        stockGlobal: stockGlobal,
                        baseUrl: _baseUrl,
                        imagesParDesignation: _imagesParDesignation,
                        restrictedInfo: restrictedInfo,
                        hidePrixAchat: hidePrixAchat,
                      );
                    }
                    final g = e as _GroupeDeFamille;
                    final couleur = familleCouleur(g.famille.nom);
                    return Padding(
                      padding: EdgeInsets.only(bottom: g.dernier ? 10 : 0),
                      child: Stack(
                        children: [
                          // Fil de l'arborescence (couleur de la famille).
                          Positioned(
                            left: 22,
                            top: 0,
                            bottom: g.dernier ? 22 : 0,
                            child: Container(
                              width: 2,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(2),
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [couleur.withValues(alpha: 0.45), couleur.withValues(alpha: g.dernier ? 0.05 : 0.3)],
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(left: 14),
                            child: ProduitGroupCard(
                    // Clé stable : l'état (déplié, filtre capacité) reste
                    // attaché à la bonne désignation quand on ouvre/ferme
                    // une famille (les positions dans la liste changent).
                    key: ValueKey('grp-${g.famille.nom}-${g.groupe.designation}'),
                    group: g.groupe,
                    baseUrl: _baseUrl,
                    imagesParDesignation: _imagesParDesignation,
                    showValiderAction: _vue == ProduitVue.attente,
                    restrictedInfo: restrictedInfo,
                    hidePrixAchat: hidePrixAchat,
                    showFournisseur: showFournisseur,
                    isAchatConfirmeVue: _vue == ProduitVue.achatConfirme,
                    isAchatAttenteVue: _vue == ProduitVue.achatAttente,
                    showMettreEnAchatAction: _vue == ProduitVue.attente && _user?.role == 'patron',
                    isPatron: _user?.role == 'patron',
                    onEdit: _canEdit ? (p, imageUrl) => _openEdit(p, imageUrl) : null,
                    onValider: _readOnly ? null : (p) => _valider(p, true),
                    onMiseEnReparation: _readOnly ? null : _miseEnReparation,
                    onTerminerReparation: _readOnly ? null : _terminerReparation,
                    onAddToCart: _readOnly ? null : _addToCart,
                    onRemettreEnStock: _readOnly ? null : _remettreEnStock,
                    onMiseEnEnquete: (_isPatron && _vue != ProduitVue.enquete) ? _miseEnEnquete : null,
                    onRemettreStockEnquete: _isPatron ? _remettreStockEnquete : null,
                    onSupprimerEnquete: _isPatron ? _supprimerEnquete : null,
                    onEntrerEnStockAchat: _readOnly ? null : _entrerEnStockAchat,
                    onConfirmerAchat: _readOnly ? null : _confirmerAchat,
                    onMettreEnAchat: _readOnly ? null : _mettreEnAchatDepuisAttente,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 90)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Désignation affichée sous sa famille dans l'arborescence.
class _GroupeDeFamille {
  _GroupeDeFamille(this.famille, this.groupe, {this.dernier = false});
  final ProduitFamille famille;
  final ProduitGroup groupe;
  final bool dernier;
}

/// Barre au-dessus de l'arborescence : nombre de familles + tout déplier /
/// tout replier.
class _FamillesBarre extends StatelessWidget {
  const _FamillesBarre({required this.nbFamilles, required this.toutesOuvertes, required this.onBasculer});
  final int nbFamilles;
  final bool toutesOuvertes;
  final VoidCallback onBasculer;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 16, 4),
      child: Row(
        children: [
          const Icon(Icons.account_tree_rounded, size: 15, color: AppColors.accentLight),
          const SizedBox(width: 7),
          Text("FAMILLES D'ARTICLES",
              style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: AppColors.textSecondary)),
          const SizedBox(width: 7),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
            decoration: BoxDecoration(color: AppColors.accentGlow, borderRadius: BorderRadius.circular(20)),
            child: Text('$nbFamilles', style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppColors.accentLight)),
          ),
          const Spacer(),
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onBasculer,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(20)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(toutesOuvertes ? Icons.unfold_less_rounded : Icons.unfold_more_rounded, size: 14, color: AppColors.textSecondary),
                  const SizedBox(width: 4),
                  Text(toutesOuvertes ? 'Tout replier' : 'Tout déplier',
                      style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VueTabs extends StatelessWidget {
  const _VueTabs({required this.vue, required this.onChanged, this.stockOnly = false, this.patron = false});
  final ProduitVue vue;
  /// Compte "stock" : seulement les 4 pages autorisées + la simulation
  /// d'échange (comme côté web).
  final bool stockOnly;
  final bool patron;
  final ValueChanged<ProduitVue> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget chip(ProduitVue v, String label, IconData icon) {
      final selected = v == vue;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: selected ? Colors.white : AppColors.textSecondary),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(fontSize: 12.5, color: selected ? Colors.white : AppColors.textSecondary)),
            ],
          ),
          selected: selected,
          selectedColor: AppColors.accent,
          backgroundColor: AppColors.bgElevated,
          onSelected: (_) => onChanged(v),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          chip(ProduitVue.tous, "Gestion d'article", Icons.list_rounded),
          // Compte stock : onglet "Simulation échange" (comme Produit/lst
          // côté web) — simple calculateur local, rien n'est enregistré.
          if (stockOnly)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                avatar: const Icon(Icons.calculate_rounded, size: 14, color: Color(0xFFA78BFA)),
                label: const Text('Simulation échange', style: TextStyle(fontSize: 12.5, color: Color(0xFFA78BFA))),
                backgroundColor: const Color(0x1AA78BFA),
                side: const BorderSide(color: Color(0x59A78BFA)),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const EchangeSimulationScreen()),
                ),
              ),
            ),
          chip(ProduitVue.attente, 'En attente', Icons.access_time_rounded),
          chip(ProduitVue.apresEchange, 'Après échange', Icons.undo_rounded),
          if (!stockOnly) chip(ProduitVue.vente, 'Articles vendus', Icons.shopping_cart_rounded),
          chip(ProduitVue.reparation, 'Article en réparation', Icons.build_rounded),
          if (!stockOnly) chip(ProduitVue.achatConfirme, 'Achat confirmé', Icons.check_circle_rounded),
          if (!stockOnly) chip(ProduitVue.achatAttente, 'Achat en attente', Icons.hourglass_bottom_rounded),
          if (patron) chip(ProduitVue.enquete, 'Articles en enquête', Icons.policy_rounded),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.inbox_rounded, size: 40, color: AppColors.textMuted),
          const SizedBox(height: 12),
          Text('Aucun article trouvé', style: GoogleFonts.inter(color: AppColors.textSecondary, fontSize: 13.5)),
        ],
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.wifi_off_rounded, size: 36, color: AppColors.red),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(message, textAlign: TextAlign.center, style: GoogleFonts.inter(color: AppColors.textSecondary, fontSize: 13)),
          ),
          const SizedBox(height: 14),
          TextButton(onPressed: onRetry, child: const Text('Réessayer', style: TextStyle(color: AppColors.accentLight))),
        ],
      ),
    );
  }
}

/// Bouton "Entrer tout dans stock" (classeur nommé sélectionné, patron/gérant
/// uniquement) — affiché en haut de la liste d'articles, comme
/// `.aca-entrer-tout-header` côté web.
class _EntrerToutStockHeader extends StatelessWidget {
  const _EntrerToutStockHeader({required this.bulk, required this.onTap});
  final String bulk;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [AppColors.red.withValues(alpha: 0.1), AppColors.red.withValues(alpha: 0.03)]),
        border: Border.all(color: AppColors.red.withValues(alpha: 0.25)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                const Icon(Icons.folder_open_rounded, size: 16, color: AppColors.textPrimary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Classeur « $bulk »',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [AppColors.red, Color(0xFFA3123F)]),
              borderRadius: BorderRadius.circular(9),
              boxShadow: [BoxShadow(color: AppColors.red.withValues(alpha: 0.35), blurRadius: 14, offset: const Offset(0, 4))],
            ),
            child: ElevatedButton.icon(
              onPressed: onTap,
              icon: const Icon(Icons.move_to_inbox_rounded, size: 16),
              label: const Text('Entrer tout dans stock'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Barre de sélection (toutes les vues, patron/gérant) : "Tout
/// sélectionner"/"Tout désélectionner" toujours visible, et "N
/// sélectionné(s) / Déplacer sur un bulk" dès qu'un article est coché —
/// affichée en haut de la liste d'articles (pas en bas), comme
/// `.aca-selection-toolbar` côté web.
class _SelectionToolbar extends StatelessWidget {
  const _SelectionToolbar({
    required this.allSelected,
    required this.onToggleSelectAll,
    required this.count,
    required this.onDeplacer,
  });

  final bool allSelected;
  final VoidCallback onToggleSelectAll;
  final int count;
  final VoidCallback onDeplacer;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            onPressed: onToggleSelectAll,
            icon: const Icon(Icons.checklist_rounded, size: 16),
            label: Text(allSelected ? 'Tout désélectionner' : 'Tout sélectionner'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.textPrimary,
              side: const BorderSide(color: AppColors.border),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
              textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
            ),
          ),
          if (count > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF141826), Color(0xFF0D1018)]),
                border: Border.all(color: AppColors.borderAccent),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_circle_rounded, size: 15, color: AppColors.green),
                  const SizedBox(width: 6),
                  Text('$count sélectionné(s)', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.green)),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: onDeplacer,
                    icon: const Icon(Icons.folder_open_rounded, size: 15),
                    label: const Text('Déplacer sur un bulk'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                      textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Bottom sheet "Déplacer sur un bulk" : liste des articles sélectionnés,
/// choix unique d'un bulk existant ou création d'un nouveau — équivalent
/// mobile du modal de `lst_achat_confirme.php` côté web.
class _DeplacerBulkSheet extends StatefulWidget {
  const _DeplacerBulkSheet({required this.bulkNames, required this.selectedProduits});
  final List<String> bulkNames;
  final List<ProduitModel> selectedProduits;

  @override
  State<_DeplacerBulkSheet> createState() => _DeplacerBulkSheetState();
}

class _DeplacerBulkSheetState extends State<_DeplacerBulkSheet> {
  late List<String> _choices;
  String? _selected;
  final _newBulkController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _choices = List.of(widget.bulkNames);
  }

  @override
  void dispose() {
    _newBulkController.dispose();
    super.dispose();
  }

  void _ajouterNouveau() {
    final nom = _newBulkController.text.trim();
    if (nom.isEmpty) return;
    setState(() {
      if (!_choices.contains(nom)) _choices.insert(0, nom);
      _selected = nom;
      _newBulkController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: AppColors.bgCard,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(2))),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.folder_open_rounded, size: 18, color: AppColors.accentLight),
                        const SizedBox(width: 8),
                        Text('Déplacer sur un bulk', style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: AppColors.bgElevated, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.border)),
                      constraints: const BoxConstraints(maxHeight: 130),
                      child: ListView(
                        shrinkWrap: true,
                        children: widget.selectedProduits
                            .map((p) => Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 2),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(child: Text(p.designation, overflow: TextOverflow.ellipsis, style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary))),
                                      Text(p.numSerie ?? '', style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted)),
                                    ],
                                  ),
                                ))
                            .toList(),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _newBulkController,
                            style: const TextStyle(color: AppColors.textPrimary, fontSize: 13.5),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Créer un nouveau bulk...',
                              hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 13),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: AppColors.border)),
                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: AppColors.border)),
                              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: AppColors.borderAccent)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: _ajouterNouveau,
                          style: ElevatedButton.styleFrom(backgroundColor: AppColors.accent, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9))),
                          child: const Text('Ajouter'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (_choices.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text('Aucun bulk existant — créez-en un ci-dessus.', style: GoogleFonts.inter(fontSize: 12.5, color: AppColors.textMuted)),
                      )
                    else
                      ..._choices.map((b) => RadioListTile<String>(
                            value: b,
                            groupValue: _selected,
                            onChanged: (v) => setState(() => _selected = v),
                            activeColor: AppColors.green,
                            contentPadding: EdgeInsets.zero,
                            title: Text(b, style: const TextStyle(color: AppColors.textPrimary, fontSize: 13.5)),
                          )),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            style: OutlinedButton.styleFrom(foregroundColor: AppColors.textSecondary, side: const BorderSide(color: AppColors.border), padding: const EdgeInsets.symmetric(vertical: 13)),
                            child: const Text('Annuler'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: _selected == null ? null : () => Navigator.of(context).pop(_selected),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.green,
                              foregroundColor: Colors.black,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            child: const Text('Valider', style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
