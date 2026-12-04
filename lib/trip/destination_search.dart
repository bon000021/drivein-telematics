// Search bar + autocomplete dropdown for picking a trip destination.
// Sits as a Positioned overlay in TripScreen's map Stack. Collapsed state
// is a 44 px tall pill with a search icon; tapping expands to a focused
// TextField with live suggestions from PlacesService.
//
// Debounces input by 300 ms to keep the autocomplete bill predictable.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/theme.dart';
import 'places_service.dart';

class DestinationSearch extends StatefulWidget {
  /// Called once the user picks a suggestion and we've resolved it to lat/lng.
  final void Function(PlaceDetails) onPlaceSelected;

  /// Used to bias autocomplete results toward the user's location.
  final LatLng? userLocation;

  const DestinationSearch({
    super.key,
    required this.onPlaceSelected,
    this.userLocation,
  });

  @override
  State<DestinationSearch> createState() => _DestinationSearchState();
}

class _DestinationSearchState extends State<DestinationSearch> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  final PlacesService _places = PlacesService();

  bool _expanded = false;
  bool _loading = false;
  String _sessionToken = newPlacesSessionToken();
  List<PlaceSuggestion> _suggestions = [];
  Timer? _debounce;

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _expand() {
    setState(() => _expanded = true);
    Future.delayed(const Duration(milliseconds: 50), () {
      if (mounted) _focus.requestFocus();
    });
  }

  void _collapse() {
    _focus.unfocus();
    setState(() {
      _expanded = false;
      _ctrl.clear();
      _suggestions = [];
    });
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _runQuery(value));
  }

  Future<void> _runQuery(String value) async {
    if (value.trim().length < 2) {
      setState(() => _suggestions = []);
      return;
    }
    setState(() => _loading = true);
    final results = await _places.autocomplete(
      query: value,
      sessionToken: _sessionToken,
      origin: widget.userLocation,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _suggestions = results;
    });
  }

  Future<void> _onPick(PlaceSuggestion s) async {
    _focus.unfocus();
    setState(() => _loading = true);
    final details = await _places.fetchDetails(
      placeId: s.placeId,
      sessionToken: _sessionToken,
    );
    if (!mounted) return;
    // Rotate the session token — the next search starts a new billed session.
    _sessionToken = newPlacesSessionToken();
    setState(() {
      _loading = false;
      _expanded = false;
      _ctrl.clear();
      _suggestions = [];
    });
    if (details != null) widget.onPlaceSelected(details);
  }

  @override
  Widget build(BuildContext context) {
    if (!_expanded) return _collapsedPill();
    return _expandedPanel();
  }

  Widget _collapsedPill() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _expand,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.62),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.18),
              width: 0.5,
            ),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.search_rounded,
                color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Text(t('Where to?'),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                )),
          ]),
        ),
      ),
    );
  }

  Widget _expandedPanel() {
    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.18),
            width: 0.5,
          ),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // Search input row
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Row(children: [
              const Icon(Icons.search_rounded,
                  color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  focusNode: _focus,
                  onChanged: _onChanged,
                  autocorrect: false,
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    hintText: t('Search destination'),
                    hintStyle: TextStyle(
                      color: Colors.white.withValues(alpha: 0.45),
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded,
                    color: Colors.white, size: 20),
                onPressed: _collapse,
                splashRadius: 18,
              ),
            ]),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: SizedBox(
                width: 18, height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white70),
              ),
            ),
          if (_suggestions.isNotEmpty) _suggestionList(),
        ]),
      ),
    );
  }

  Widget _suggestionList() {
    return Container(
      constraints: const BoxConstraints(maxHeight: 320),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
              color: Colors.white.withValues(alpha: 0.10), width: 0.5),
        ),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: _suggestions.length,
        separatorBuilder: (_, _) => Divider(
          height: 1,
          color: Colors.white.withValues(alpha: 0.06),
        ),
        itemBuilder: (_, i) {
          final s = _suggestions[i];
          return InkWell(
            onTap: () => _onPick(s),
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                Icon(Icons.location_on_outlined,
                    color: Colors.white.withValues(alpha: 0.55), size: 18),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.primaryText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          )),
                      if (s.secondaryText.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(s.secondaryText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.55),
                              fontSize: 12,
                            )),
                      ],
                    ],
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }
}
