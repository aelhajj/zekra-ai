import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/mapbox_geocoding_service.dart';

/// Address field with inline Mapbox Search Box autocomplete. Use in
/// onboarding + profile editing for `homeAddress`. Falls back to a plain
/// TextField when [MapboxGeocodingService.isConfigured] is false (no
/// `MAPBOX_PUBLIC_TOKEN`).
///
/// The widget is intentionally dumb about persistence — caller passes the
/// initial value + an [onChanged] string callback, and we surface picks the
/// same way as raw typing. The structured Mapbox result (lat/lon/etc.) is
/// dropped on purpose: PatientProfileEntity stores the address as a plain
/// string, and the agent re-geocodes via [LocationService] when it needs
/// coordinates.
class MapboxAddressField extends StatefulWidget {
  final String initialValue;
  final void Function(String address) onChanged;
  final String? hintText;

  const MapboxAddressField({
    super.key,
    required this.initialValue,
    required this.onChanged,
    this.hintText,
  });

  @override
  State<MapboxAddressField> createState() => _MapboxAddressFieldState();
}

class _MapboxAddressFieldState extends State<MapboxAddressField> {
  static const _debounce = Duration(milliseconds: 350);

  late final TextEditingController _controller;
  late final MapboxGeocodingService _geocoder;
  final FocusNode _focus = FocusNode();
  Timer? _timer;
  List<MapboxSuggestion> _suggestions = const [];
  bool _searching = false;
  bool _resolving = false;
  String? _error;
  bool _suppressNextSearch = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _geocoder = MapboxGeocodingService();
    _focus.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _focus.dispose();
    _controller.dispose();
    _geocoder.close();
    super.dispose();
  }

  void _onFocusChanged() {
    // Hide the suggestion list when the field loses focus so it doesn't
    // hover over the Continue button.
    if (!_focus.hasFocus) {
      setState(() => _suggestions = const []);
    }
  }

  void _onTyped(String value) {
    widget.onChanged(value);
    if (_suppressNextSearch) {
      _suppressNextSearch = false;
      return;
    }
    _timer?.cancel();
    _timer = Timer(_debounce, () => _runSearch(value));
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (!_geocoder.isConfigured || trimmed.length < 3) {
      setState(() {
        _suggestions = const [];
        _searching = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final results = await _geocoder.suggest(trimmed);
      if (!mounted) return;
      setState(() {
        _suggestions = results;
        _searching = false;
      });
    } on MapboxConfigException {
      if (!mounted) return;
      setState(() {
        _suggestions = const [];
        _searching = false;
      });
    } on MapboxRequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _suggestions = const [];
        _searching = false;
        _error = e.message;
      });
    }
  }

  Future<void> _pick(MapboxSuggestion suggestion) async {
    setState(() => _resolving = true);
    try {
      final resolved = await _geocoder.retrieve(suggestion.mapboxId);
      if (!mounted) return;
      final formatted = resolved.fullAddress.isNotEmpty
          ? resolved.fullAddress
          : resolved.name;
      _suppressNextSearch = true;
      _controller.text = formatted;
      widget.onChanged(formatted);
      setState(() {
        _suggestions = const [];
        _resolving = false;
      });
      _geocoder.newSession();
      _focus.unfocus();
    } on MapboxRequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _resolving = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _controller,
          focusNode: _focus,
          decoration: InputDecoration(
            hintText: widget.hintText ?? 'Street, city',
            suffixIcon: _searching || _resolving
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : null,
          ),
          minLines: 1,
          maxLines: 3,
          textCapitalization: TextCapitalization.words,
          onChanged: _onTyped,
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Text(
            _error!,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.error),
          ),
        ],
        if (_suggestions.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: theme.colorScheme.outlineVariant
                    .withValues(alpha: 0.6),
              ),
            ),
            child: Column(
              children: [
                for (var i = 0; i < _suggestions.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      color: theme.colorScheme.outlineVariant
                          .withValues(alpha: 0.4),
                    ),
                  _SuggestionTile(
                    suggestion: _suggestions[i],
                    onTap: () => _pick(_suggestions[i]),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SuggestionTile extends StatelessWidget {
  final MapboxSuggestion suggestion;
  final VoidCallback onTap;

  const _SuggestionTile({required this.suggestion, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.place_outlined,
                size: 22, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    suggestion.name,
                    style: theme.textTheme.bodyLarge
                        ?.copyWith(fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (suggestion.fullAddress.isNotEmpty)
                    Text(
                      suggestion.fullAddress,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
