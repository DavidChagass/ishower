import 'dart:async';

import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/station_model.dart';
import '../../services/location_service.dart';
import 'station_card.dart';

class StationGrid extends StatefulWidget {
  final List<Station> stations;
  final bool isLoading;
  final String? errorMessage;
  final bool isUsingOfflineCache;
  final UserLocationSnapshot? locationSnapshot;
  final bool isLoadingLocation;
  final double? selectedRadiusKm;
  final String searchQuery;
  final bool onlyAvailable;
  final Future<void> Function()? onRefresh;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<bool> onAvailableOnlyChanged;
  final ValueChanged<double?> onRadiusChanged;
  final VoidCallback onClearFilters;
  final VoidCallback onRequestLocation;
  final VoidCallback? onOpenLocationSettings;

  const StationGrid({
    super.key,
    required this.stations,
    this.isLoading = false,
    this.errorMessage,
    this.isUsingOfflineCache = false,
    this.locationSnapshot,
    this.isLoadingLocation = false,
    this.selectedRadiusKm = 50.0,
    this.searchQuery = '',
    this.onlyAvailable = false,
    this.onRefresh,
    required this.onSearchChanged,
    required this.onAvailableOnlyChanged,
    required this.onRadiusChanged,
    required this.onClearFilters,
    required this.onRequestLocation,
    this.onOpenLocationSettings,
  });

  @override
  State<StationGrid> createState() => _StationGridState();
}

class _StationGridState extends State<StationGrid> {
  static const List<double?> _radiusOptions = [15.0, 50.0, 100.0, null];

  late final TextEditingController _searchController;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(text: widget.searchQuery);
  }

  @override
  void didUpdateWidget(covariant StationGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchQuery != oldWidget.searchQuery &&
        widget.searchQuery.isEmpty &&
        _searchController.text.isNotEmpty) {
      _searchController.clear();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _handleSearchInput(String value) {
    setState(() {});
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) {
        widget.onSearchChanged(value.trim());
      }
    });
  }

  Widget _buildLocationBanner(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryBlue = isDark ? AppColors.buttonSky : AppColors.primary;
    final textSub =
        isDark ? AppColors.textSecondary : AppColors.lightTextSecondary;
    final snap = widget.locationSnapshot;
    final hasCoords = snap?.hasCoordinates == true;
    final needsSettings = snap?.state == LocationPermissionState.deniedForever ||
        snap?.state == LocationPermissionState.serviceDisabled;

    final IconData iconData = widget.isLoadingLocation
        ? Icons.gps_not_fixed
        : hasCoords
            ? Icons.my_location
            : Icons.location_off_outlined;
    final Color accentColor = hasCoords
        ? AppColors.statusAvailable
        : widget.isLoadingLocation
            ? primaryBlue
            : AppColors.accentGold;

    final String label = widget.isLoadingLocation
        ? 'Buscando sua localização GPS...'
        : snap?.statusMessage ??
            'Ative o GPS para ordenar pela menor distância';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accentColor.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Icon(iconData, size: 17, color: accentColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : AppColors.lightTextPrimary,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (needsSettings && widget.onOpenLocationSettings != null)
            TextButton(
              onPressed: widget.onOpenLocationSettings,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 30),
              ),
              child: const Text('Ajustes', style: TextStyle(fontSize: 11.5)),
            ),
          TextButton(
            onPressed: widget.isLoadingLocation ? null : widget.onRequestLocation,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 30),
              foregroundColor: primaryBlue,
            ),
            child: Text(
              hasCoords ? 'Atualizar GPS' : 'Ativar GPS',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: widget.isLoadingLocation ? textSub : primaryBlue,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textSub =
        isDark ? AppColors.textSecondary : AppColors.lightTextSecondary;
    final hasCoords = widget.locationSnapshot?.hasCoordinates == true;
    final currentText = _searchController.text;

    final content = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildLocationBanner(context),
              const SizedBox(height: 8),
              TextField(
                controller: _searchController,
                onChanged: _handleSearchInput,
                onSubmitted: (v) {
                  _searchDebounce?.cancel();
                  widget.onSearchChanged(v.trim());
                },
                decoration: InputDecoration(
                  hintText: 'Buscar posto, rodovia, cidade ou serviço...',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  isDense: true,
                  suffixIcon: currentText.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _searchDebounce?.cancel();
                            _searchController.clear();
                            setState(() {});
                            widget.onSearchChanged('');
                          },
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    label: const Text('Apenas disponíveis'),
                    selected: widget.onlyAvailable,
                    onSelected: widget.onAvailableOnlyChanged,
                  ),
                  if (hasCoords)
                    ..._radiusOptions.map((rad) {
                      final isSelected = widget.selectedRadiusKm == rad;
                      final label =
                          rad == null ? 'Todos km' : 'Até ${rad.round()} km';
                      return ChoiceChip(
                        label: Text(label),
                        selected: isSelected,
                        onSelected: (_) => widget.onRadiusChanged(rad),
                      );
                    }),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    '${widget.stations.length} posto(s)${hasCoords ? ' ordenados por proximidade' : ''}',
                    style: TextStyle(fontSize: 11.5, color: textSub),
                  ),
                  const Spacer(),
                  if (widget.isUsingOfflineCache)
                    Text(
                      'Cache local',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.accentGold,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (widget.isLoading && widget.stations.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: widget.isLoading && widget.stations.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : widget.errorMessage != null && widget.stations.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.cloud_off_outlined,
                              size: 48,
                              color: AppColors.accentGold,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              widget.errorMessage!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: textSub),
                            ),
                            const SizedBox(height: 16),
                            if (widget.onRefresh != null)
                              ElevatedButton.icon(
                                onPressed: widget.onRefresh,
                                icon: const Icon(Icons.refresh, size: 18),
                                label: const Text('Tentar novamente'),
                              ),
                          ],
                        ),
                      ),
                    )
                  : widget.stations.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.search_off_rounded,
                                  size: 48,
                                  color: textSub,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  hasCoords &&
                                          widget.selectedRadiusKm != null &&
                                          widget.searchQuery.isEmpty &&
                                          !widget.onlyAvailable
                                      ? 'Nenhum posto encontrado em até ${widget.selectedRadiusKm!.round()} km da sua localização.'
                                      : 'Nenhum posto encontrado para os filtros aplicados.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: textSub),
                                ),
                                const SizedBox(height: 12),
                                if (hasCoords && widget.selectedRadiusKm != null)
                                  ElevatedButton.icon(
                                    onPressed: () => widget.onRadiusChanged(null),
                                    icon: const Icon(Icons.public, size: 18),
                                    label: const Text(
                                      'Ver postos mais próximos (Todos km)',
                                    ),
                                  ),
                                if (widget.searchQuery.isNotEmpty ||
                                    widget.onlyAvailable)
                                  TextButton(
                                    onPressed: () {
                                      _searchDebounce?.cancel();
                                      _searchController.clear();
                                      widget.onClearFilters();
                                    },
                                    child: const Text('Limpar filtros'),
                                  ),
                              ],
                            ),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final width = constraints.maxWidth;
                            final crossAxisCount = width < 330
                                ? 1
                                : width < 700
                                    ? 2
                                    : width < 1024
                                        ? 3
                                        : 4;

                            return GridView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                              physics: const AlwaysScrollableScrollPhysics(),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: crossAxisCount,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                                mainAxisExtent: 238,
                              ),
                              itemCount: widget.stations.length,
                              itemBuilder: (context, index) {
                                return StationCard(
                                  station: widget.stations[index],
                                );
                              },
                            );
                          },
                        ),
        ),
      ],
    );

    if (widget.onRefresh != null) {
      return RefreshIndicator(
        onRefresh: widget.onRefresh!,
        child: content,
      );
    }
    return content;
  }
}
