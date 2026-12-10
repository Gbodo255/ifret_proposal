import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:google_maps_places_autocomplete_widgets/address_autocomplete_widgets.dart' as google;
import 'package:google_maps_places_autocomplete_widgets_native/google_maps_places_autocomplete_widgets_native.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/backend.dart' show ApiException, ApiProfile;
import '../data/store.dart';
import '../services/device.dart';
import '../services/place_autocomplete.dart';
import '../theme/tokens.dart';
import 'brand.dart';
import 'extras.dart';
import 'ui.dart';

// Carte Google Maps (SDK Android / iOS). La clé est injectée à la compilation depuis `.env`
// (voir docs/google-maps.md) ; les itinéraires viennent du serveur.

@visibleForTesting
PlaceAutocomplete? placeAutocompleteForTesting;

LatLng _ll(Place p) => LatLng(p.lat, p.lng);

/// Clé de la carte, pour la retrouver dans les tests.
const mapKey = ValueKey('ifret-google-map');

/// Carte Google, ou, pendant `flutter test` (pas de vue native), un simple fond qui tient sa place.
Widget _googleMap({
  required CameraPosition initial,
  Set<Marker> markers = const {},
  Set<Polyline> polylines = const {},
  EdgeInsets padding = EdgeInsets.zero,
  MapCreatedCallback? onCreated,
  CameraPositionCallback? onMove,
  VoidCallback? onIdle,
}) {
  if (inTest) return const ColoredBox(key: mapKey, color: Color(0xFFEDEBE6), child: SizedBox.expand());
  return GoogleMap(
    key: mapKey,
    initialCameraPosition: initial,
    markers: markers,
    polylines: polylines,
    padding: padding,
    onMapCreated: onCreated,
    onCameraMove: onMove,
    onCameraIdle: onIdle,
    // Carte à plat, toujours orientée au nord, sans la barre d'outils Google ni le point bleu natif
    // (la position de l'appareil est dessinée par l'app).
    rotateGesturesEnabled: false,
    tiltGesturesEnabled: false,
    compassEnabled: false,
    mapToolbarEnabled: false,
    zoomControlsEnabled: false,
    myLocationEnabled: false,
    myLocationButtonEnabled: false,
    indoorViewEnabled: false,
    buildingsEnabled: false,
    trafficEnabled: false,
  );
}

/// Déplace la carte. Tant qu'elle n'est pas prête (pas encore affichée, ou dimensions inconnues sur
/// Android pour un cadrage par limites), la commande échoue : on l'ignore.
Future<void> _whenShown(Future<void> Function() move) async {
  try {
    await move();
  } catch (_) {
    // Carte pas encore affichée.
  }
}

/// Rectangle qui englobe tous les points.
LatLngBounds _bounds(Iterable<LatLng> points) {
  var s = 90.0, w = 180.0, n = -90.0, e = -180.0;
  for (final p in points) {
    s = math.min(s, p.latitude);
    n = math.max(n, p.latitude);
    w = math.min(w, p.longitude);
    e = math.max(e, p.longitude);
  }
  return LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e));
}

// ───────────── Marqueurs ─────────────

/// Pastille ronde dessinée une fois en image (le SDK Google n'affiche pas de widget comme marqueur).
class _Disc {
  const _Disc({
    required this.size,
    required this.fill,
    required this.border,
    required this.borderWidth,
    this.icon,
    this.iconSize = 0,
    this.iconColor = Colors.transparent,
    this.shadow,
    this.shadowBlur = 0,
    this.shadowOffset = Offset.zero,
    this.halo = 0,
  });

  final double size;
  final Color fill;
  final Color border;
  final double borderWidth;
  final IconData? icon;
  final double iconSize;
  final Color iconColor;
  final Color? shadow;
  final double shadowBlur;
  final Offset shadowOffset;

  /// Auréole pleine autour de la pastille (couleur [shadow]), comme un `spreadRadius`.
  final double halo;

  /// Marge autour de la pastille pour l'ombre ou l'auréole ; identique sur les quatre côtés
  /// pour que le centre de l'image reste le centre de la pastille.
  double get _margin => math.max(halo, shadowBlur + shadowOffset.distance);

  String get _id => [size, fill.toARGB32(), border.toARGB32(), borderWidth, icon?.codePoint, iconSize, iconColor.toARGB32(), shadow?.toARGB32(), shadowBlur, shadowOffset, halo].join('|');

  Future<BitmapDescriptor> paint(double dpr) async {
    final side = size + 2 * _margin;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr);
    final center = Offset(side / 2, side / 2);
    final r = size / 2;
    if (shadow != null && halo > 0) canvas.drawCircle(center, r + halo, Paint()..color = shadow!);
    if (shadow != null && shadowBlur > 0) {
      canvas.drawCircle(center + shadowOffset, r, Paint()..color = shadow!..maskFilter = MaskFilter.blur(BlurStyle.normal, Shadow.convertRadiusToSigma(shadowBlur)));
    }
    canvas.drawCircle(center, r, Paint()..color = border);
    canvas.drawCircle(center, r - borderWidth, Paint()..color = fill);
    final glyph = icon;
    if (glyph != null) {
      final text = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(glyph.codePoint),
          style: TextStyle(fontFamily: glyph.fontFamily, package: glyph.fontPackage, fontSize: iconSize, color: iconColor, height: 1),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, center - Offset(text.width / 2, text.height / 2));
    }
    final px = (side * dpr).ceil();
    final image = await recorder.endRecording().toImage(px, px);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return BitmapDescriptor.bytes(png!.buffer.asUint8List(), width: side, height: side);
  }
}

/// Images des marqueurs déjà dessinées, partagées par toutes les cartes.
final _bitmaps = <String, Future<BitmapDescriptor>>{};
final _ready = <String, BitmapDescriptor>{};

/// Marqueurs aux couleurs de la charte, dessinés à la demande puis gardés en cache.
mixin _MarkerIcons<T extends StatefulWidget> on State<T> {
  final _waiting = <String>{};

  /// Image du marqueur si elle est prête ; sinon, la dessine et redessine la carte ensuite.
  BitmapDescriptor? icon(_Disc disc) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final key = '${disc._id}@$dpr';
    final done = _ready[key];
    if (done != null) return done;
    final future = _bitmaps[key] ??= disc.paint(dpr).then((b) => _ready[key] = b);
    if (_waiting.add(key)) {
      future.then((_) {
        if (mounted) setState(() {});
      }, onError: (Object _) {
        // Dessin raté : on réessaiera au prochain affichage.
        _bitmaps.remove(key);
        _waiting.remove(key);
      });
    }
    return null;
  }

  /// Marqueur centré sur [at] ; absent tant que son image n'est pas prête.
  Marker? marker(String id, LatLng at, _Disc disc, {double z = 0}) {
    final bitmap = icon(disc);
    if (bitmap == null) return null;
    return Marker(markerId: MarkerId(id), position: at, icon: bitmap, anchor: const Offset(.5, .5), zIndexInt: z.round(), consumeTapEvents: true);
  }
}

/// Marqueur de chargement (anneau) ou de livraison (drapeau jaune), aux couleurs de la charte.
_Disc _pin(IfretColors c, {required bool dropoff}) => _Disc(
      size: 28,
      fill: dropoff ? c.primary : c.surface,
      border: c.ink,
      borderWidth: dropoff ? 2 : 6,
      icon: dropoff ? LucideIcons.flag : null,
      iconSize: 14,
      iconColor: c.onPrimary,
      shadow: c.shadow,
      shadowBlur: 10,
      shadowOffset: const Offset(0, 3),
    );

/// Camion du transporteur.
_Disc _truck(IfretColors c) => _Disc(
      size: 44,
      fill: c.primary,
      border: c.ink,
      borderWidth: 3,
      icon: LucideIcons.truck,
      iconSize: 18,
      iconColor: c.onPrimary,
      shadow: c.shadow,
      shadowBlur: 12,
      shadowOffset: const Offset(0, 4),
    );

/// Position de l'appareil : point bleu cerclé de blanc.
const _hereDot = _Disc(size: 18, fill: Color(0xFF1D5FC2), border: Colors.white, borderWidth: 3, shadow: Color(0x331D5FC2), halo: 6);

// ───────────── Carte du trajet ─────────────

/// Carte du trajet : chargement, livraison, tracé et position du transporteur.
/// Google Maps dans l'application ; fond neutre (tests) quand [hasLiveMap] est faux.
class IfMap extends StatefulWidget {
  const IfMap({super.key, this.pickup, this.dropoff, this.progress, this.route = const [], this.showFallbackLine = true, this.truck});
  final Place? pickup;
  final Place? dropoff;

  /// Avancement du transporteur entre les deux points, de 0 à 1. Nul : pas de camion affiché.
  final double? progress;

  /// Itinéraire routier calculé par le serveur ; vide : trait droit entre les deux points.
  final List<Place> route;
  final bool showFallbackLine;

  /// Position réelle du camion (temps réel) ; prime sur [progress].
  final Place? truck;

  @override
  State<IfMap> createState() => _IfMapState();
}

class _IfMapState extends State<IfMap> with _MarkerIcons {
  GoogleMapController? _controller;

  // Place laissée à ce qui recouvre la carte : boutons flottants en haut, feuille du bas
  // (qui empiète de 44 px, voir `MapSheetScreen`) ; le logo Google reste ainsi visible.
  static const _padding = EdgeInsets.fromLTRB(0, 48, 0, 52);
  static const _fitPadding = 40.0;

  /// Points à faire tenir à l'écran : le trajet et, s'il est connu, l'itinéraire complet.
  List<LatLng> get _framed => [
        for (final p in [widget.pickup, widget.dropoff]) ?(p == null ? null : _ll(p)),
        for (final p in widget.route) _ll(p),
      ];

  /// Cadre la carte sur le trajet, ou sur le seul point connu.
  Future<void> _fit({bool animate = false}) async {
    final controller = _controller;
    if (controller == null) return;
    final points = _framed;
    if (points.isEmpty) return;
    final b = _bounds(points);
    final update = b.southwest == b.northeast ? CameraUpdate.newLatLngZoom(points.first, 14) : CameraUpdate.newLatLngBounds(b, _fitPadding);
    await _whenShown(() => animate ? controller.animateCamera(update) : controller.moveCamera(update));
  }

  @override
  void didUpdateWidget(IfMap old) {
    super.didUpdateWidget(old);
    if (old.pickup == widget.pickup && old.dropoff == widget.dropoff && old.route == widget.route) return;
    _fit(animate: true);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.pickup, b = widget.dropoff, t = widget.progress, truck = widget.truck;
    if (!hasLiveMap) return MapView(progress: t ?? .45, showCarrier: t != null || truck != null);
    final line = widget.route.length >= 2 ? [for (final p in widget.route) _ll(p)] : (widget.showFallbackLine && a != null && b != null ? [_ll(a), _ll(b)] : const <LatLng>[]);
    final truckAt = truck != null ? _ll(truck) : (a != null && b != null && t != null ? LatLng(a.lat + (b.lat - a.lat) * t, a.lng + (b.lng - a.lng) * t) : null);
    final c = context.c;
    final here = context.store.here;
    return _googleMap(
      initial: CameraPosition(target: _ll(a ?? b ?? here ?? kDefaultMapCenter), zoom: 14),
      padding: _padding,
      onCreated: (controller) {
        _controller = controller;
        // Le cadrage par limites demande des dimensions connues : on attend la fin de l'image.
        WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
      },
      // Itinéraire du serveur (`routePolyline`) ; à défaut, trait droit entre les deux points.
      polylines: {
        if (line.isNotEmpty) ...{
          Polyline(polylineId: const PolylineId('route-halo'), points: line, width: 8, color: Colors.white, zIndex: 1),
          Polyline(polylineId: const PolylineId('route'), points: line, width: 4, color: c.ink, zIndex: 2),
        },
      },
      markers: {
        if (here != null) ?marker('here', _ll(here), _hereDot, z: 1),
        if (a != null) ?marker('pickup', _ll(a), _pin(c, dropoff: false), z: 2),
        if (b != null) ?marker('dropoff', _ll(b), _pin(c, dropoff: true), z: 2),
        if (truckAt != null) ?marker('truck', truckAt, _truck(c), z: 3),
      },
    );
  }
}

/// Choix d'un lieu sur la carte : on déplace la carte sous l'épingle, ou on cherche une adresse.
/// Se ferme en renvoyant le [Place] confirmé.
class PlacePickerScreen extends StatefulWidget {
  const PlacePickerScreen({super.key, required this.title, this.initial});
  final String title;
  final Place? initial;

  @override
  State<PlacePickerScreen> createState() => _PlacePickerScreenState();
}

class _PlacePickerScreenState extends State<PlacePickerScreen> with _MarkerIcons {
  GoogleMapController? _controller;
  final _search = TextEditingController();
  late Place _place;
  bool _resolving = false;
  bool _searching = false;
  bool _selecting = false;
  bool _showSuggestions = false;
  List<Place> _suggestions = [];
  List<google.Suggestion> _googleSuggestions = [];
  late final PlaceAutocomplete? _autocomplete = placeAutocompleteForTesting ??
      (NativePlaceApiProvider.isSupported ? GooglePlaceAutocomplete() : null);
  String? _searchError;
  Timer? _searchDelay;
  int _searchRequest = 0;
  Timer? _idle;
  int _request = 0;
  bool _init = false;

  /// Centre courant de la carte, sous l'épingle.
  LatLng? _center;

  /// Vrai pendant un déplacement lancé par l'app (et non par le doigt) : son arrêt ne relance pas la recherche du nom.
  bool _moving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    _place = widget.initial ?? context.store.here ?? kDefaultMapCenter;
  }

  @override
  void dispose() {
    _idle?.cancel();
    _searchDelay?.cancel();
    _search.dispose();
    _controller?.dispose();
    super.dispose();
  }

  /// Va sur un lieu déjà nommé (adresse enregistrée, résultat de recherche, ma position).
  void _goTo(Place place) {
    _idle?.cancel();
    _searchDelay?.cancel();
    _searchRequest++;
    _request++;
    FocusScope.of(context).unfocus();
    _search.text = place.name;
    setState(() {
      _place = place;
      _resolving = false;
      _searching = false;
      _selecting = false;
      _showSuggestions = false;
    });
    final controller = _controller;
    if (!hasLiveMap || controller == null) return;
    _moving = true;
    _whenShown(() => controller.animateCamera(CameraUpdate.newLatLngZoom(_ll(place), 16)));
  }

  /// Profil sous lequel interroger le serveur (adresses : chargeur ou transporteur).
  ApiProfile get _profile => context.store.role == Role.chargeur ? ApiProfile.shipper : ApiProfile.carrier;

  /// La carte bouge : sous le doigt, le nom affiché n'est plus le bon.
  void _onMove(CameraPosition camera) {
    _center = camera.target;
    if (_moving) return;
    _idle?.cancel();
    if (_selecting) {
      _searchRequest++;
      setState(() {
        _selecting = false;
        _searching = false;
      });
    }
    if (!_resolving) setState(() => _resolving = true);
  }

  /// La carte s'arrête : on attend un instant, puis on cherche le nom du lieu sous l'épingle.
  void _onIdle() {
    final center = _center;
    if (_moving || center == null) {
      _moving = false;
      return;
    }
    _idle?.cancel();
    final store = context.store, profile = _profile;
    _idle = Timer(const Duration(milliseconds: 450), () async {
      final request = ++_request;
      final place = await describePlace(center.latitude, center.longitude, api: store.api, profile: profile);
      // Une réponse arrivée après un nouveau déplacement est ignorée.
      if (!mounted || request != _request) return;
      setState(() {
        _place = place;
        _resolving = false;
      });
    });
  }

  void _onSearchChanged(String value) {
    _searchDelay?.cancel();
    final request = ++_searchRequest;
    final query = value.trim();
    setState(() {
      _suggestions = [];
      _googleSuggestions = [];
      _searchError = null;
      _selecting = false;
      _showSuggestions = query.length >= 3;
      _searching = _showSuggestions;
    });
    if (query.length < 3) return;
    _searchDelay = Timer(const Duration(milliseconds: 350), () => _loadSuggestions(query, request));
  }

  Future<void> _find(String value) async {
    final query = value.trim();
    if (query.isEmpty) return;
    _searchDelay?.cancel();
    final request = ++_searchRequest;
    setState(() {
      _showSuggestions = true;
      _searching = true;
      _selecting = false;
      _searchError = null;
      _suggestions = [];
      _googleSuggestions = [];
    });
    await _loadSuggestions(query, request, selectFirst: true);
  }

  Future<void> _loadSuggestions(String query, int request, {bool selectFirst = false}) async {
    final store = context.store;
    final saved = [
      for (final a in store.addresses)
        if ('${a.label} ${a.place.detail}'.toLowerCase().contains(query.toLowerCase()))
          Place(a.label, a.place.detail, a.place.lat, a.place.lng),
    ];
    if (selectFirst && saved.isNotEmpty) return _goTo(saved.first);
    var places = saved;
    var googleSuggestions = <google.Suggestion>[];
    String? error;
    try {
      final autocomplete = _autocomplete;
      if (autocomplete != null) {
        googleSuggestions = await autocomplete.search(query).timeout(const Duration(seconds: 6));
      } else {
        final found = await store.api.geoSearch(query, profile: _profile).timeout(const Duration(seconds: 6));
        places = [
          ...saved,
          for (final p in found)
            if (!saved.any((s) => s.lat == p.lat && s.lng == p.lng))
              Place(p.name, p.detail, p.lat, p.lng),
        ];
      }
    } on ApiException catch (e) {
      error = e.code == 'PROVIDER_UNAVAILABLE' ? 'La recherche d’adresses est indisponible. Réessaie dans un instant.' : e.userMessage;
    } on PlaceAutocompleteException catch (e) {
      error = e.message;
    } on TimeoutException {
      error = 'La recherche d’adresses prend trop de temps. Réessaie.';
    }
    if (!mounted || request != _searchRequest) return;
    setState(() {
      _searching = false;
      _suggestions = places;
      _googleSuggestions = googleSuggestions;
      _searchError = error;
    });
    if (selectFirst && error == null) {
      if (places.isNotEmpty) {
        _goTo(places.first);
      } else if (googleSuggestions.isNotEmpty) {
        await _selectGoogleSuggestion(googleSuggestions.first);
      }
    }
  }

  Future<void> _selectGoogleSuggestion(google.Suggestion suggestion) async {
    final autocomplete = _autocomplete;
    if (autocomplete == null) return;
    _searchDelay?.cancel();
    final request = ++_searchRequest;
    setState(() {
      _searching = true;
      _selecting = true;
      _searchError = null;
    });
    try {
      final place = await autocomplete.resolve(suggestion).timeout(const Duration(seconds: 6));
      if (mounted && request == _searchRequest) _goTo(place);
    } on PlaceAutocompleteException catch (e) {
      if (mounted && request == _searchRequest) {
        setState(() {
          _searching = false;
          _selecting = false;
          _searchError = e.message;
        });
      }
    } on TimeoutException {
      if (mounted && request == _searchRequest) {
        setState(() {
          _searching = false;
          _selecting = false;
          _searchError = 'La recherche d’adresses prend trop de temps. Réessaie.';
        });
      }
    }
  }

  Future<void> _myPosition() async {
    final store = context.store, profile = _profile;
    final (_, here) = await locate();
    if (!mounted) return;
    if (here == null) return toast(context, 'Position introuvable pour l’instant.');
    store.update(() => store.here = here);
    final named = await describePlace(here.lat, here.lng, api: store.api, profile: profile);
    if (mounted) _goTo(named);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final store = context.store;
    final here = store.here;
    final hereMarker = here == null ? null : marker('here', _ll(here), _hereDot);
    // Hauteur de la feuille du bas : l'épingle vise le centre de la partie de carte visible au-dessus.
    const sheet = 230.0;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          Positioned.fill(
            bottom: hasLiveMap ? sheet - kRadius : 0,
            child: hasLiveMap
                ? _googleMap(
                    initial: CameraPosition(target: _ll(_place), zoom: 15),
                    // Le logo Google reste visible au-dessus de l'arrondi de la feuille du bas ; la marge
                    // est symétrique pour que le centre de la carte reste sous l'épingle.
                    padding: const EdgeInsets.symmetric(vertical: kRadius),
                    markers: {?hereMarker},
                    onCreated: (controller) => _controller = controller,
                    onMove: _onMove,
                    onIdle: _onIdle,
                  )
                : const MapView(showCarrier: false),
          ),
          // Épingle fixe : sa pointe marque le lieu choisi, au centre de la carte.
          const Positioned.fill(
            bottom: sheet - kRadius,
            child: IgnorePointer(
              child: Center(child: Padding(padding: EdgeInsets.only(bottom: 40), child: Icon(LucideIcons.mapPin, size: 44, color: Color(0xFF333029)))),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    spacing: 10,
                    children: [
                      IconBtn(LucideIcons.arrowLeft, label: 'Retour', tone: IbTone.floating, onTap: () => Navigator.maybePop(context)),
                      Expanded(
                        child: Box(
                          color: c.surface,
                          radius: kRadius,
                          shadow: true,
                          height: 44,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            spacing: 8,
                            children: [
                              _searching ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(LucideIcons.search, size: 18, color: c.muted),
                              Expanded(
                                child: TextField(
                                  controller: _search,
                                  textInputAction: TextInputAction.search,
                                  onChanged: _onSearchChanged,
                                  onSubmitted: _find,
                                  style: TextStyle(fontSize: 15, color: c.ink),
                                  decoration: InputDecoration.collapsed(hintText: 'Chercher une adresse', hintStyle: TextStyle(color: c.muted)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_showSuggestions)
                    Padding(
                      padding: const EdgeInsets.only(left: 54, top: 8),
                      child: Material(
                        color: c.surface,
                        elevation: 4,
                        borderRadius: BorderRadius.circular(kRadius),
                        clipBehavior: Clip.antiAlias,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: math.max(0, math.min(240, MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).top - MediaQuery.viewInsetsOf(context).bottom - 100)),
                          ),
                          child: ListView(
                            padding: EdgeInsets.zero,
                            shrinkWrap: true,
                            children: [
                              if (_searchError != null)
                                ListTile(title: Text(_searchError!, style: TextStyle(color: c.danger))),
                              for (final place in _suggestions)
                                ListTile(
                                  leading: Icon(LucideIcons.mapPin, color: c.muted),
                                  title: Text(place.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                                  subtitle: place.detail.isEmpty ? null : Text(place.detail, maxLines: 2, overflow: TextOverflow.ellipsis),
                                  onTap: () => _goTo(place),
                                ),
                              for (final suggestion in _googleSuggestions)
                                ListTile(
                                  leading: Icon(LucideIcons.mapPin, color: c.muted),
                                  title: Text(suggestion.mainText ?? suggestion.description, maxLines: 2, overflow: TextOverflow.ellipsis),
                                  subtitle: suggestion.secondaryText == null || suggestion.secondaryText!.isEmpty
                                      ? null
                                      : Text(suggestion.secondaryText!, maxLines: 2, overflow: TextOverflow.ellipsis),
                                  onTap: _searching ? null : () => _selectGoogleSuggestion(suggestion),
                                ),
                              if (_googleSuggestions.isNotEmpty)
                                const Padding(
                                  padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
                                  child: Align(alignment: Alignment.centerRight, child: Text('Google Maps')),
                                ),
                              if (_searching)
                                const ListTile(title: Text('Recherche d’adresses…'))
                              else if (_searchError == null && _suggestions.isEmpty && _googleSuggestions.isEmpty)
                                const ListTile(title: Text('Aucune adresse trouvée. Déplace la carte pour placer l’épingle.')),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: IconBtn(LucideIcons.locateFixed, label: 'Ma position', tone: IbTone.floating, size: 44, onTap: _myPosition),
                ),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: sheet),
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(kRadius)),
                    boxShadow: const [BoxShadow(color: Color(0x1A1E1E1E), blurRadius: 24, offset: Offset(0, -8))],
                  ),
                  child: SafeArea(
                    top: false,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: kContentMax),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 12,
                            children: [
                              Lab(widget.title),
                              Semantics(
                                liveRegion: true,
                                child: Row(
                                  spacing: 12,
                                  children: [
                                    const RouteDot(),
                                    Expanded(
                                      child: _resolving
                                          ? const Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [Skeleton(width: 180), Skeleton(width: 120, height: 12)])
                                          : Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(_place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                                                if (_place.detail.isNotEmpty) Lab(_place.detail, maxLines: 1),
                                              ],
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                              if (store.addresses.isNotEmpty)
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    spacing: 8,
                                    children: [
                                      for (final a in store.addresses) Tag(a.label, tone: Tone.outline, icon: LucideIcons.mapPin, height: 32, onTap: () => _goTo(Place(a.label, a.place.detail, a.place.lat, a.place.lng))),
                                    ],
                                  ),
                                ),
                              Cta('Confirmer ce lieu', busy: _resolving || _selecting, onTap: () => Navigator.pop(context, _place)),
                            ],
                          ),
                        ),
                      ),
                    ),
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

/// Ouvre le choix d'un lieu et renvoie celui qui a été confirmé.
Future<Place?> pickPlace(BuildContext context, {required String title, Place? initial}) =>
    Navigator.of(context).push<Place>(MaterialPageRoute(builder: (_) => PlacePickerScreen(title: title, initial: initial)));
