import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme.dart';
import '../../../models/produit_model.dart';
import '../../../widgets/produit_image.dart';

/// Couleur propre à chaque famille (teinte stable calculée sur son nom),
/// comme `famHue()` dans tabproduit2.php côté web.
Color familleCouleur(String nom) {
  var h = 0;
  for (final c in nom.toLowerCase().codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.72, 0.64).toColor();
}

/// Entête d'une famille d'articles (premier niveau de "Gestion d'article") :
/// vignette, nom, nombre de références/unités, capacités, stock et valeur ;
/// un tap déplie/replie les désignations de la famille.
class ProduitFamilleHeader extends StatelessWidget {
  const ProduitFamilleHeader({
    super.key,
    required this.famille,
    required this.ouverte,
    required this.onTap,
    required this.stockGlobal,
    this.baseUrl,
    this.imagesParDesignation = const {},
    this.restrictedInfo = false,
    this.hidePrixAchat = false,
    this.baseRevient = false,
  });

  final ProduitFamille famille;
  final bool ouverte;
  final VoidCallback onTap;
  final double stockGlobal;
  final String? baseUrl;
  final Map<String, String> imagesParDesignation;
  final bool restrictedInfo;
  final bool hidePrixAchat;
  final bool baseRevient;

  String _fmt(double v) {
    final s = v.round().toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(' ');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  String? _image() {
    final base = baseUrl;
    if (base == null) return null;
    for (final g in famille.groups) {
      for (final p in g.items) {
        final u = p.imageUrl(base);
        if (u != null) return u;
      }
    }
    for (final g in famille.groups) {
      final key = g.designation.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
      final u = imagesParDesignation[key];
      if (u != null) return u;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final c = familleCouleur(famille.nom);
    final img = _image();
    final part = stockGlobal > 0 ? (famille.totalStock / stockGlobal).clamp(0.02, 1.0) : 0.0;
    final caps = restrictedInfo ? const <MapEntry<String, double>>[] : famille.capacites;
    final nbRef = famille.groups.length;
    final nbU = famille.nbUnites;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [c.withValues(alpha: ouverte ? 0.16 : 0.10), const Color(0xFF0F131B), const Color(0xFF0B0E14)],
            stops: const [0, 0.55, 1],
          ),
          border: Border.all(color: ouverte ? c.withValues(alpha: 0.45) : AppColors.border),
          boxShadow: [
            BoxShadow(
              color: ouverte ? c.withValues(alpha: 0.18) : Colors.black.withValues(alpha: 0.35),
              blurRadius: ouverte ? 26 : 18,
              offset: const Offset(0, 10),
              spreadRadius: -12,
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Vignette(couleur: c, url: img, initiales: famille.initiales),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('FAMILLE',
                                style: GoogleFonts.inter(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: c)),
                            const SizedBox(height: 2),
                            Text(
                              famille.nom,
                              style: GoogleFonts.inter(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                                letterSpacing: -0.2,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(_fmt(famille.totalStock),
                              style: GoogleFonts.inter(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.textPrimary, height: 1.05)),
                          Text('EN STOCK',
                              style: GoogleFonts.inter(fontSize: 9, fontWeight: FontWeight.w700, letterSpacing: 1.1, color: AppColors.textMuted)),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 11),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _Chip(icon: Icons.layers_rounded, label: '$nbRef référence${nbRef > 1 ? 's' : ''}', couleur: c),
                      _Chip(icon: Icons.qr_code_2_rounded, label: '$nbU unité${nbU > 1 ? 's' : ''}', couleur: c),
                      if (famille.nbReparation > 0)
                        _Chip(icon: Icons.build_rounded, label: '${famille.nbReparation} en réparation', couleur: AppColors.orange, plein: true),
                      for (final e in caps.take(4))
                        _Chip(icon: Icons.memory_rounded, label: '${e.key} · ${e.value.toStringAsFixed(0)}', couleur: c, plein: true),
                      if (caps.length > 4) _Chip(label: '+${caps.length - 4}', couleur: c, plein: true),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: (!restrictedInfo && !hidePrixAchat)
                            ? Row(
                                children: [
                                  Icon(Icons.account_balance_wallet_rounded, size: 13, color: AppColors.yellow.withValues(alpha: 0.85)),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      '${_fmt(baseRevient ? famille.totalRevient : famille.totalAchat)} Ar ${baseRevient ? 'revient' : 'achat'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.yellow),
                                    ),
                                  ),
                                ],
                              )
                            : const SizedBox.shrink(),
                      ),
                      const SizedBox(width: 8),
                      Text(ouverte ? 'Replier' : 'Voir',
                          style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: ouverte ? c : AppColors.textSecondary)),
                      const SizedBox(width: 6),
                      AnimatedRotation(
                        turns: ouverte ? 0.5 : 0,
                        duration: const Duration(milliseconds: 280),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: ouverte ? c.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.04),
                            border: Border.all(color: ouverte ? c.withValues(alpha: 0.45) : AppColors.border),
                          ),
                          child: Icon(Icons.expand_more_rounded, size: 18, color: ouverte ? c : AppColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Part de la famille dans le stock total affiché.
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: SizedBox(
                      height: 3,
                      child: Stack(
                        children: [
                          Container(color: Colors.white.withValues(alpha: 0.04)),
                          FractionallySizedBox(
                            widthFactor: part.toDouble(),
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(colors: [c, c.withValues(alpha: 0.25)]),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Vignette extends StatelessWidget {
  const _Vignette({required this.couleur, required this.url, required this.initiales});
  final Color couleur;
  final String? url;
  final String initiales;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [couleur.withValues(alpha: 0.38), couleur.withValues(alpha: 0.12)],
        ),
        border: Border.all(color: couleur.withValues(alpha: 0.4)),
        boxShadow: [BoxShadow(color: couleur.withValues(alpha: 0.25), blurRadius: 14, offset: const Offset(0, 6), spreadRadius: -6)],
      ),
      clipBehavior: Clip.antiAlias,
      child: url != null
          ? Stack(
              fit: StackFit.expand,
              children: [
                ProduitImage(url: url, size: 52, radius: 0),
                Positioned(
                  right: 3,
                  bottom: 3,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(5)),
                    child: Text(initiales, style: GoogleFonts.inter(fontSize: 8.5, fontWeight: FontWeight.w800, color: Colors.white)),
                  ),
                ),
              ],
            )
          : Center(
              child: Text(initiales,
                  style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: 0.5)),
            ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({this.icon, required this.label, required this.couleur, this.plein = false});
  final IconData? icon;
  final String label;
  final Color couleur;
  final bool plein;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: plein ? couleur.withValues(alpha: 0.13) : Colors.white.withValues(alpha: 0.04),
        border: Border.all(color: plein ? couleur.withValues(alpha: 0.35) : AppColors.border),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: couleur),
            const SizedBox(width: 4),
          ],
          Text(label,
              style: GoogleFonts.inter(
                  fontSize: 10.5, fontWeight: FontWeight.w600, color: plein ? AppColors.textPrimary : AppColors.textSecondary)),
        ],
      ),
    );
  }
}
