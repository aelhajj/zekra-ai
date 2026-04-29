import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/mapbox_geocoding_service.dart';

/// Caregiver flow: type an address or place name → pick from Mapbox
/// autocomplete results → confirm against a static-map thumbnail → save as a
/// [PlaceEntity]. Counterpart to "Mark current location" for spots the
/// caregiver isn't physically standing at.
///
/// Tap the thumbnail to verify in the device's maps app before saving — this
/// catches the "two clinics with the same name" case without needing an
/// interactive map SDK.
class AddPlaceByAddressScreen extends ConsumerStatefulWidget {
  const AddPlaceByAddressScreen({super.key});

  @override
  ConsumerState<AddPlaceByAddressScreen> createState() =>
      _AddPlaceByAddressScreenState();
}

class _AddPlaceByAddressScreenState
    extends ConsumerState<AddPlaceByAddressScreen> {
  static const Duration _debounceDelay = Duration(milliseconds: 350);

  late final ZekraStore _store;
  late final MapboxGeocodingService _geocoder;
  final _uuid = const Uuid();

  final _searchController = TextEditingController();
  final _labelController = TextEditingController();

  Timer? _debounce;
  bool _searching = false;
  bool _saving = false;
  String? _searchError;
  List<MapboxSuggestion> _suggestions = const [];
  MapboxSuggestion? _selected;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
    _geocoder = MapboxGeocodingService();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _labelController.dispose();
    _geocoder.close();
    super.dispose();
  }

  void _onQueryChanged(String query) {
    _debounce?.cancel();
    _debounce = Timer(_debounceDelay, () => _runSearch(query));
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _suggestions = const [];
        _searchError = null;
        _searching = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final results = await _geocoder.suggest(trimmed);
      if (!mounted) return;
      setState(() {
        _suggestions = results;
        _searching = false;
      });
    } on MapboxConfigException catch (e) {
      if (!mounted) return;
      setState(() {
        _suggestions = const [];
        _searching = false;
        _searchError = e.message;
      });
    } on MapboxRequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _suggestions = const [];
        _searching = false;
        _searchError = e.message;
      });
    }
  }

  void _selectSuggestion(MapboxSuggestion suggestion) {
    setState(() {
      _selected = suggestion;
      // Pre-fill the label with the short name; caregiver can rename it to
      // something patient-friendly like "Home" or "Dr. Samir".
      if (_labelController.text.isEmpty) {
        _labelController.text = suggestion.name;
      }
    });
  }

  Future<void> _openInMapsApp() async {
    final selected = _selected;
    if (selected == null) return;
    final uri = MapboxGeocodingService.mapAppUri(
      latitude: selected.latitude,
      longitude: selected.longitude,
      label: _labelController.text.trim().isEmpty
          ? selected.name
          : _labelController.text.trim(),
    );
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No maps app available to open this.')),
      );
    }
  }

  Future<void> _save() async {
    final selected = _selected;
    if (selected == null || _saving) return;
    final label = _labelController.text.trim();
    if (label.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Give this place a short name first.')),
      );
      return;
    }
    setState(() => _saving = true);
    _store.putPlace(PlaceEntity(
      uid: 'pl_${_uuid.v4()}',
      label: label,
      latitude: selected.latitude,
      longitude: selected.longitude,
    ));
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add by address')),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _searchController,
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: "Type an address or place — e.g. Dr. Samir clinic",
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searching
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : null,
                  border: const OutlineInputBorder(),
                ),
                onChanged: _onQueryChanged,
              ),
            ),
            if (_searchError != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  _searchError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    final selected = _selected;
    if (selected != null) return _buildSelectedView(selected);
    if (_suggestions.isEmpty) return _buildEmptyHint();
    return ListView.separated(
      itemCount: _suggestions.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final suggestion = _suggestions[i];
        return ListTile(
          leading: const Icon(Icons.place_outlined),
          title: Text(suggestion.name),
          subtitle: suggestion.fullAddress != suggestion.name
              ? Text(suggestion.fullAddress)
              : null,
          onTap: () => _selectSuggestion(suggestion),
        );
      },
    );
  }

  Widget _buildEmptyHint() {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Text(
          'Search for any address, business, or landmark.\n'
          'Pick the right match, then save it with a name the patient knows.',
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  Widget _buildSelectedView(MapboxSuggestion selected) {
    final imageUrl = _geocoder.staticMapImageUrl(
      latitude: selected.latitude,
      longitude: selected.longitude,
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                onTap: _openInMapsApp,
                child: AspectRatio(
                  aspectRatio: 2,
                  child: Image.network(
                    imageUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const ColoredBox(
                      color: Colors.black12,
                      child: Center(child: Icon(Icons.map_outlined, size: 48)),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      selected.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      selected.fullAddress,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _openInMapsApp,
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Open in Maps'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _labelController,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Name this place',
            hintText: "Home, Dr. Samir, Sarah's house",
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => setState(() => _selected = null),
                child: const Text('Pick a different result'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: const Text('Save'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
