import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/location_service.dart';
import 'add_place_by_address_screen.dart';

/// Caregiver-only screen. Lists saved [PlaceEntity]s and lets the caregiver
/// add new ones two ways:
///
/// 1. **Mark current location** — GPS + (Android-only) Wi-Fi SSID. Use when
///    the caregiver is physically at the spot.
/// 2. **Add by address** — Mapbox forward-geocoding autocomplete with a
///    static-map confirmation thumbnail. Use for places the caregiver isn't
///    standing at (a relative's house, an upcoming clinic).
///
/// Both feed [LocationService] which resolves the chat-turn `Location:`
/// system-prompt block.
class PlacesScreen extends ConsumerStatefulWidget {
  const PlacesScreen({super.key});

  @override
  ConsumerState<PlacesScreen> createState() => _PlacesScreenState();
}

class _PlacesScreenState extends ConsumerState<PlacesScreen> {
  late final ZekraStore _store;
  late final LocationService _locationService;
  late final TextEditingController _labelController;
  final _uuid = const Uuid();
  bool _capturing = false;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
    _locationService = LocationService(_store);
    _labelController = TextEditingController();
  }

  @override
  void dispose() {
    _labelController.dispose();
    // TODO(dispose): LocationService leaks — needs a dispose method to
    // release any platform handles (GPS subscriptions, Wi-Fi scanners).
    super.dispose();
  }

  Future<void> _addCurrentLocation() async {
    if (_capturing) return;
    setState(() => _capturing = true);
    try {
      final captured = await _locationService.captureCurrent();
      if (!mounted) return;
      final label = await _promptForLabel();
      if (label == null || label.isEmpty || !mounted) return;

      _store.putPlace(PlaceEntity(
        uid: 'pl_${_uuid.v4()}',
        label: label,
        latitude: captured.position.latitude,
        longitude: captured.position.longitude,
        wifiSsid: captured.wifiSsid,
      ));
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved "$label"')),
      );
    } on LocationCaptureException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not capture location: $e')),
      );
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<String?> _promptForLabel() async {
    _labelController.clear();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Name this place'),
        content: TextField(
          controller: _labelController,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            hintText: 'Home, Dr. Samir, Sarah\'s house',
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(_labelController.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _addByAddress() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const AddPlaceByAddressScreen()),
    );
    if (saved == true && mounted) setState(() {});
  }

  void _deletePlace(PlaceEntity place) {
    _store.deletePlace(place.uid);
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Removed "${place.label}"')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final places = _store.listPlaces();
    return Scaffold(
      appBar: AppBar(title: const Text('Places')),
      body: SafeArea(
        top: false,
        child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: FilledButton.icon(
              onPressed: _capturing ? null : _addCurrentLocation,
              icon: _capturing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location),
              label: const Text('Mark current location'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: OutlinedButton.icon(
              onPressed: _capturing ? null : _addByAddress,
              icon: const Icon(Icons.search),
              label: const Text('Add by address'),
            ),
          ),
          if (places.isEmpty)
            const Expanded(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    "No places saved yet.\n"
                    "Tap 'Mark current location' if you're standing at the spot, or "
                    "'Add by address' to search for it on a map.",
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                itemCount: places.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final p = places[i];
                  return ListTile(
                    leading: const Icon(Icons.place_outlined),
                    title: Text(p.label),
                    subtitle: Text(_subtitleFor(p)),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _deletePlace(p),
                    ),
                  );
                },
              ),
            ),
        ],
        ),
      ),
    );
  }

  String _subtitleFor(PlaceEntity p) {
    final coords = '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}';
    final radius = '~${p.radiusMeters.round()}m';
    final wifi = p.wifiSsid != null && p.wifiSsid!.isNotEmpty
        ? ' · Wi-Fi ${p.wifiSsid}'
        : '';
    return '$coords · $radius$wifi';
  }
}
