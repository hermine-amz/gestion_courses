import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as FM;
import 'package:latlong2/latlong.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:async'; // TimeoutException
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:gestion_courses/constants/app_colors.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  late final FM.MapController _mapController;
  List<FM.Marker> _fmMarkers = [];
  // Position par défaut : Cotonou, tant que la géolocalisation n'a pas répondu
  LatLng _userLocation = const LatLng(6.3703, 2.3912);
  bool _hasRealLocation = false;
  List<Map<String, dynamic>> _shops = [];
  bool _isLoadingShops = true;
  bool _isLoadingLocation = true;

  // Itinéraire calculé dans l'application (service OSRM)
  Map<String, dynamic>? _routeShop;
  List<LatLng> _routePoints = [];
  double? _routeDistanceM;
  double? _routeDurationS;
  bool _isLoadingRoute = false;

  @override
  void initState() {
    super.initState();
    _mapController = FM.MapController();
    _initializeData();
  }
  
  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _initializeData() async {
    try {
      await Future.wait([
        _getUserLocation(),
        _loadShopsFromFirebase(),
      ]);
    } catch (e) {
      print('Erreur initialisation: $e');
      if (mounted) {
        setState(() {
          _isLoadingLocation = false;
          _isLoadingShops = false;
        });
      }
    }
  }

  Future<void> _getUserLocation() async {
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() => _isLoadingLocation = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'La localisation est désactivée. Activez-la dans les paramètres.',
              ),
            ),
          );
        }
        return;
      }

      if (permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always) {
        final position = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
        );
        
        if (mounted) {
          setState(() {
            _userLocation = LatLng(position.latitude, position.longitude);
            _hasRealLocation = true;
            _isLoadingLocation = false;
          });
          _updateDistances();
          _addMarkersToMap();
          
          WidgetsBinding.instance.addPostFrameCallback((_) {
            try {
              _mapController.move(_userLocation, 14);
            } catch (_) {}
          });
        }
      } else {
        if (mounted) {
          setState(() => _isLoadingLocation = false);
        }
      }
    } catch (e) {
      print('Erreur localisation: $e');
      if (mounted) {
        setState(() => _isLoadingLocation = false);
      }
    }
  }

  Future<void> _loadShopsFromFirebase() async {
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('boutiques')
          .get()
          .timeout(const Duration(seconds: 10));

      List<Map<String, dynamic>> boutiques = [];
      for (var doc in snapshot.docs) {
        final data = doc.data();
        final lat = (data['latitude'] as num?)?.toDouble();
        final lng = (data['longitude'] as num?)?.toDouble();

        if (lat != null && lng != null) {
          boutiques.add({
            'id': doc.id,
            'name': data['nom'] ?? 'Boutique',
            'adresse': data['adresse'] ?? 'Localisation inconnue',
            'latitude': lat,
            'longitude': lng,
            'rating': (data['rating'] as num?)?.toDouble() ?? 4.0,
            'distance': data['distance'] as num? ?? 0,
          });
        }
      }

      if (mounted) {
        setState(() {
          _shops = boutiques;
          _isLoadingShops = false;
        });

        _updateDistances();
        _addMarkersToMap();
      }
    } on TimeoutException catch (_) { // Correction: TimeoutException est maintenant disponible
      if (mounted) {
        setState(() => _isLoadingShops = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Timeout lors du chargement des boutiques')),
        );
      }
    } catch (e) {
      print('Erreur chargement boutiques: $e');
      if (mounted) {
        setState(() => _isLoadingShops = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur: ${e.toString()}')),
        );
      }
    }
  }

  // Distance à vol d'oiseau entre l'utilisateur et chaque boutique, puis tri par proximité
  void _updateDistances() {
    if (_shops.isEmpty) return;
    for (final shop in _shops) {
      shop['distance'] = Geolocator.distanceBetween(
        _userLocation.latitude,
        _userLocation.longitude,
        shop['latitude'],
        shop['longitude'],
      );
    }
    _shops.sort(
        (a, b) => (a['distance'] as num).compareTo(b['distance'] as num));
    if (mounted) setState(() {});
  }

  static String _formatDistance(num? metres) {
    if (metres == null) return '—';
    if (metres < 1000) return '${metres.round()} m';
    return '${(metres / 1000).toStringAsFixed(metres < 10000 ? 1 : 0)} km';
  }

  static String _formatDuration(num seconds) {
    final minutes = (seconds / 60).round();
    if (minutes < 60) return '$minutes min';
    return '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')}';
  }

  // Calcule l'itinéraire routier vers la boutique et le trace sur la carte
  Future<void> _showRoute(Map<String, dynamic> shop) async {
    setState(() {
      _isLoadingRoute = true;
      _routeShop = shop;
      _routePoints = [];
      _routeDistanceM = null;
      _routeDurationS = null;
    });
    _addMarkersToMap();

    final destination = LatLng(shop['latitude'], shop['longitude']);
    final uri = Uri.parse(
      'https://router.project-osrm.org/route/v1/driving/'
      '${_userLocation.longitude},${_userLocation.latitude};'
      '${destination.longitude},${destination.latitude}'
      '?overview=full&geometries=geojson',
    );

    try {
      final response =
          await http.get(uri).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        throw Exception('statut ${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final routes = data['routes'] as List<dynamic>?;
      if (routes == null || routes.isEmpty) {
        throw Exception('aucun itinéraire');
      }
      final route = routes.first as Map<String, dynamic>;
      final coords = (route['geometry']['coordinates'] as List<dynamic>)
          .map((c) => LatLng(
              (c[1] as num).toDouble(), (c[0] as num).toDouble()))
          .toList();

      if (!mounted) return;
      setState(() {
        _routePoints = coords;
        _routeDistanceM = (route['distance'] as num).toDouble();
        _routeDurationS = (route['duration'] as num).toDouble();
        _isLoadingRoute = false;
      });
    } catch (e) {
      // Sans réseau ou service indisponible : trajet en ligne droite
      if (!mounted) return;
      setState(() {
        _routePoints = [_userLocation, destination];
        _routeDistanceM = (shop['distance'] as num?)?.toDouble();
        _routeDurationS = null;
        _isLoadingRoute = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              "Itinéraire routier indisponible : trajet affiché à vol d'oiseau."),
        ),
      );
    }
    _fitRoute();
  }

  void _fitRoute() {
    if (_routePoints.length < 2) return;
    try {
      _mapController.fitCamera(
        FM.CameraFit.coordinates(
          coordinates: _routePoints,
          padding: const EdgeInsets.fromLTRB(40, 140, 40, 120),
        ),
      );
    } catch (_) {}
  }

  void _clearRoute() {
    setState(() {
      _routeShop = null;
      _routePoints = [];
      _routeDistanceM = null;
      _routeDurationS = null;
    });
    _addMarkersToMap();
  }

  void _recenterOnUser() {
    try {
      _mapController.move(_userLocation, 14);
    } catch (_) {}
  }

  void _addMarkersToMap() {
    final markers = <FM.Marker>[];

    // Marker pour la localisation de l'utilisateur
    markers.add(
      FM.Marker(
        width: 40,
        height: 40,
        point: _userLocation,
        child: GestureDetector(
          onTap: () {
            try {
              _mapController.move(_userLocation, 14);
            } catch (_) {}
          },
          child: const Icon(
            Icons.my_location,
            color: Colors.blue,
            size: 28,
          ),
        ),
      ),
    );

    // Markers pour chaque boutique (celle de l'itinéraire en couleur de l'app)
    for (var shop in _shops) {
      final point = LatLng(shop['latitude'], shop['longitude']);
      final isRouteTarget = _routeShop?['id'] == shop['id'];
      markers.add(
        FM.Marker(
          width: isRouteTarget ? 48 : 40,
          height: isRouteTarget ? 48 : 40,
          point: point,
          child: GestureDetector(
            onTap: () => _showShopDetails(shop),
            child: Icon(
              Icons.location_on,
              color: isRouteTarget ? AppColors.tropicalTeal : Colors.red,
              size: isRouteTarget ? 44 : 36,
            ),
          ),
        ),
      );
    }

    if (mounted) {
      setState(() {
        _fmMarkers = markers;
      });
    }
  }

  void _showShopDetails(Map<String, dynamic> shop) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SingleChildScrollView(
        child: Container(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // En-tête
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          shop['name'],
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Icon(Icons.star,
                                size: 16, color: Colors.amber),
                            const SizedBox(width: 4),
                            Text(
                              '${shop['rating']}/5',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 16),
                            const Icon(Icons.near_me,
                                size: 16, color: AppColors.tropicalTeal),
                            const SizedBox(width: 4),
                            Text(
                              "${_formatDistance(shop['distance'] as num?)} à vol d'oiseau",
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Localisation
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.softIvory,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.location_on,
                        color: AppColors.tropicalTeal, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Adresse',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey,
                            ),
                          ),
                          Text(
                            shop['adresse'],
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Coordonnées GPS
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.softIvory,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.gps_fixed,
                        color: AppColors.tropicalTeal, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Coordonnées GPS',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey,
                            ),
                          ),
                          Text(
                            '${shop['latitude'].toStringAsFixed(4)}, ${shop['longitude'].toStringAsFixed(4)}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Boutons d'action
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        _showRoute(shop);
                      },
                      icon: const Icon(Icons.directions),
                      label: const Text('Itinéraire'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.tropicalTeal,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        _centerMapOnShop(shop);
                        Navigator.pop(context);
                      },
                      icon: const Icon(Icons.map),
                      label: const Text('Sur carte'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.grey[400],
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Center(
                child: TextButton.icon(
                  onPressed: () => _openInGoogleMaps(shop),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Ouvrir dans Google Maps (navigation guidée)'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _centerMapOnShop(Map<String, dynamic> shop) {
    final lat = shop['latitude'];
    final lng = shop['longitude'];
    if (lat != null && lng != null) {
      try {
        _mapController.move(LatLng(lat, lng), 15);
      } catch (_) {}
    }
  }

  Future<void> _openInGoogleMaps(Map<String, dynamic> shop) async {
    final destinationLat = shop['latitude'];
    final destinationLng = shop['longitude'];
    
    final url =
        'https://www.google.com/maps/dir/?api=1&origin=${_userLocation.latitude},${_userLocation.longitude}&destination=$destinationLat,$destinationLng&travelmode=driving';

    try {
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Impossible d\'ouvrir Google Maps.'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erreur: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Carte des Boutiques'),
        backgroundColor: AppColors.tropicalTeal,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '${_shops.length} boutique(s)',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: _isLoadingLocation || _isLoadingShops
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Chargement de la carte...'),
                ],
              ),
            )
          : Stack(
              children: [
                FM.FlutterMap(
                  mapController: _mapController,
                  options: FM.MapOptions(
                    initialCenter: _userLocation, 
                    initialZoom: 14,          
                    maxZoom: 18,
                  ),
                  children: [
                    FM.TileLayer(
                      urlTemplate: 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
                      subdomains: const ['a', 'b', 'c'],
                      userAgentPackageName: 'com.example.app',
                    ),
                    if (_routePoints.length >= 2)
                      FM.PolylineLayer(
                        polylines: [
                          FM.Polyline(
                            points: _routePoints,
                            strokeWidth: 5,
                            color: AppColors.tropicalTeal,
                            borderStrokeWidth: 2,
                            borderColor: Colors.white,
                          ),
                        ],
                      ),
                    FM.MarkerLayer(markers: _fmMarkers),
                  ],
                ),

                // Bandeau de l'itinéraire en cours
                if (_routeShop != null)
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 12,
                    child: _buildRouteBanner(),
                  ),

                // Recentrer sur ma position
                Positioned(
                  right: 20,
                  bottom: 90,
                  child: FloatingActionButton.small(
                    heroTag: 'recentrer',
                    onPressed: _recenterOnUser,
                    backgroundColor: Colors.white,
                    foregroundColor: AppColors.tropicalTeal,
                    tooltip: 'Ma position',
                    child: Icon(_hasRealLocation
                        ? Icons.my_location
                        : Icons.location_searching),
                  ),
                ),

                // Bouton liste des boutiques en bas
                Positioned(
                  bottom: 20,
                  left: 20,
                  right: 20,
                  child: _shops.isEmpty
                      ? Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.1),
                                blurRadius: 10,
                              ),
                            ],
                          ),
                          child: const Text(
                            'Aucune boutique trouvée',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.grey),
                          ),
                        )
                      : ElevatedButton(
                          onPressed: () => _showShopsList(),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.tropicalTeal,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              vertical: 14,
                              horizontal: 20,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.list),
                              const SizedBox(width: 8),
                              Text(
                                'Liste des ${_shops.length} boutiques',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ],
            ),
    );
  }

  Widget _buildRouteBanner() {
    final shop = _routeShop!;
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(14),
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          children: [
            const Icon(Icons.directions_car, color: AppColors.tropicalTeal),
            const SizedBox(width: 12),
            Expanded(
              child: _isLoadingRoute
                  ? const Text('Calcul de l\'itinéraire…')
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          shop['name'],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          _routeDurationS != null
                              ? '${_formatDistance(_routeDistanceM)} · ${_formatDuration(_routeDurationS!)} en voiture'
                              : "${_formatDistance(_routeDistanceM)} à vol d'oiseau",
                          style: const TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
            ),
            if (_isLoadingRoute)
              const Padding(
                padding: EdgeInsets.all(8),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            IconButton(
              tooltip: 'Ouvrir dans Google Maps',
              onPressed: () => _openInGoogleMaps(shop),
              icon: const Icon(Icons.open_in_new,
                  color: AppColors.tropicalTeal),
            ),
            IconButton(
              tooltip: 'Fermer l\'itinéraire',
              onPressed: _clearRoute,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }

  void _showShopsList() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (context, scrollController) => Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              // Handle
              Container(
                margin: const EdgeInsets.symmetric(vertical: 12),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  'Boutiques, de la plus proche à la plus loin',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              Expanded(
                child: ListView.separated(
                  controller: scrollController,
                  padding: const EdgeInsets.all(16),
                  itemCount: _shops.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final shop = _shops[index];
                    return Card(
                      elevation: 2,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: ListTile(
                        leading: Icon(
                          Icons.store,
                          color: AppColors.tropicalTeal,
                          size: 28,
                        ),
                        title: Text(
                          shop['name'],
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Row(
                          children: [
                            Icon(Icons.location_on,
                                size: 14, color: Colors.grey),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(shop['adresse']),
                            ),
                          ],
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              _formatDistance(shop['distance'] as num?),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: AppColors.tropicalTeal,
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.star,
                                    size: 14, color: Colors.amber),
                                const SizedBox(width: 2),
                                Text('${shop['rating']}'),
                              ],
                            ),
                          ],
                        ),
                        onTap: () {
                          _centerMapOnShop(shop);
                          Navigator.pop(context);
                          _showShopDetails(shop);
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}