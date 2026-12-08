import 'package:ifret/data/models.dart';

/// Lieux réels du Bénin, pour remplir les demandes dans les tests.
abstract final class TestPlaces {
  static const cotonou = kDefaultMapCenter;
  static const port = Place('Port autonome de Cotonou', 'Magasin B, portail 3 · Cotonou', 6.3486, 2.4313);
  static const arzeke = Place('Marché Arzèkè', 'Parakou', 9.3300, 2.6283);
}
