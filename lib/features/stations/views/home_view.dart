import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/backend_status_banner.dart';
import '../../admin/views/admin_view.dart';
import '../../auth/models/user_session.dart';
import '../../auth/services/auth_service.dart';
import '../../orders/services/order_service.dart';
import '../../orders/views/orders_view.dart';
import '../../schedules/views/schedules_view.dart';
import '../../wallet/views/wallet_profile_view.dart';
import '../models/station_model.dart';
import '../services/api_service.dart';
import '../services/location_service.dart';
import 'widgets/station_grid.dart';
import 'widgets/station_map.dart';

class HomeView extends StatefulWidget {
  final UserSession? session;

  const HomeView({super.key, this.session});

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  final ApiService _apiService = ApiService();
  final LocationService _locationService = LocationService();

  int _currentTabIndex = 0;

  List<Station> _stations = [];
  bool _loadingStations = true;
  String? _stationsError;

  UserLocationSnapshot? _locationSnapshot;
  bool _loadingLocation = false;
  double? _selectedRadiusKm = 50.0;
  String _searchQuery = '';
  bool _onlyAvailable = false;
  int _fetchSeq = 0;

  bool get _isStaffSession {
    final active = widget.session ?? AuthService().currentSession;
    return active?.isStaff ?? false;
  }

  @override
  void initState() {
    super.initState();
    if (!_isStaffSession) {
      unawaited(_initDriverFeed());
      unawaited(OrderService().loadCachedOrders());
    }
  }

  Future<void> _initDriverFeed() async {
    final cached = await LocationService.loadCachedCoordinates();
    if (!mounted) return;
    if (cached.lat != null && cached.lng != null) {
      setState(() {
        _locationSnapshot = UserLocationSnapshot(
          lat: cached.lat,
          lng: cached.lng,
          fromCache: true,
          state: LocationPermissionState.cachedOnly,
          statusMessage: 'Usando última localização salva',
        );
      });
    }

    unawaited(_fetchStations());
    await _refreshLocation(requestPermission: true, onlyReloadIfCoordsChanged: true);
  }

  Future<void> _refreshLocation({
    bool requestPermission = true,
    bool onlyReloadIfCoordsChanged = false,
  }) async {
    if (!mounted) return;
    final prev = _locationSnapshot;
    setState(() => _loadingLocation = true);

    final snap = await _locationService.getActiveLocation(
      requestPermission: requestPermission,
    );
    if (!mounted) return;

    final coordsChanged =
        snap.lat != prev?.lat || snap.lng != prev?.lng;
    setState(() {
      _locationSnapshot = snap;
      _loadingLocation = false;
    });

    if (!onlyReloadIfCoordsChanged || coordsChanged) {
      await _fetchStations();
    }
  }

  Future<void> _fetchStations() async {
    final seq = ++_fetchSeq;
    if (mounted) {
      setState(() {
        _loadingStations = true;
        _stationsError = null;
      });
    }

    final hasCoords = _locationSnapshot?.hasCoordinates == true;
    try {
      final fetched = await _apiService.fetchAvailableStations(
        lat: hasCoords ? _locationSnapshot!.lat : null,
        lng: hasCoords ? _locationSnapshot!.lng : null,
        radiusKm: hasCoords ? _selectedRadiusKm : null,
        query: _searchQuery,
        availableOnly: _onlyAvailable ? true : null,
        limit: 20,
      );
      if (!mounted || seq != _fetchSeq) return;
      setState(() {
        _stations = fetched;
        _loadingStations = false;
        _stationsError = null;
      });
    } catch (e) {
      if (!mounted || seq != _fetchSeq) return;
      setState(() {
        _loadingStations = false;
        _stationsError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _reloadStations() async {
    if (_isStaffSession) return;
    await _fetchStations();
  }

  void _navigateToTab(int index) {
    setState(() {
      _currentTabIndex = index;
    });
  }

  String _getTitle(bool isStaff) {
    if (isStaff) return 'Administração';
    switch (_currentTabIndex) {
      case 0:
        return 'Chuveiros Próximos';
      case 1:
        return 'Mapa de Chuveiros';
      case 2:
        return 'Horários de Banho';
      case 3:
        return 'Meus QR Codes';
      case 4:
        return 'Minha Carteira';
      default:
        return 'iShower';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeSession = widget.session ?? AuthService().currentSession;
    final isStaff = activeSession?.isStaff ?? false;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_getTitle(isStaff)),
            if (activeSession != null)
              Text(
                '${activeSession.name} (${activeSession.roleLabel})',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: isDark
                      ? AppColors.textSecondary
                      : AppColors.lightTextSecondary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          if (!isStaff)
            IconButton(
              icon: Icon(
                Icons.refresh,
                color: isDark ? AppColors.buttonSky : AppColors.primary,
              ),
              tooltip: 'Atualizar localização e postos',
              onPressed: (_loadingLocation || _loadingStations)
                  ? null
                  : () {
                      unawaited(_refreshLocation(requestPermission: true));
                    },
            ),
          IconButton(
            icon: Icon(
              isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              color: isDark ? AppColors.buttonSky : AppColors.primary,
            ),
            tooltip: isDark ? 'Ativar Modo Claro' : 'Ativar Modo Escuro',
            onPressed: AppTheme.toggleTheme,
          ),
          if (activeSession != null)
            IconButton(
              icon: const Icon(Icons.logout_outlined),
              tooltip: 'Sair da conta',
              onPressed: () {
                OrderService().clearLocalOrders();
                AuthService().logout();
              },
            ),
        ],
      ),
      body: Column(
        children: [
          BackendStatusBanner(onRetry: _reloadStations),
          Expanded(
            child: isStaff
                ? AdminView(onStationsChanged: _reloadStations)
                : ValueListenableBuilder<bool>(
                    valueListenable: ApiService.isUsingOfflineCacheNotifier,
                    builder: (context, usingOfflineCache, _) {
                      return IndexedStack(
                        index: _currentTabIndex,
                        children: [
                          StationGrid(
                            stations: _stations,
                            isLoading: _loadingStations,
                            errorMessage: _stationsError,
                            isUsingOfflineCache: usingOfflineCache,
                            locationSnapshot: _locationSnapshot,
                            isLoadingLocation: _loadingLocation,
                            selectedRadiusKm: _selectedRadiusKm,
                            searchQuery: _searchQuery,
                            onlyAvailable: _onlyAvailable,
                            onRefresh: _reloadStations,
                            onSearchChanged: (q) {
                              setState(() => _searchQuery = q);
                              unawaited(_fetchStations());
                            },
                            onAvailableOnlyChanged: (v) {
                              setState(() => _onlyAvailable = v);
                              unawaited(_fetchStations());
                            },
                            onRadiusChanged: (rad) {
                              setState(() => _selectedRadiusKm = rad);
                              unawaited(_fetchStations());
                            },
                            onClearFilters: () {
                              setState(() {
                                _searchQuery = '';
                                _onlyAvailable = false;
                                _selectedRadiusKm = null;
                              });
                              unawaited(_fetchStations());
                            },
                            onRequestLocation: () {
                              unawaited(_refreshLocation(requestPermission: true));
                            },
                            onOpenLocationSettings: _locationSnapshot == null
                                ? null
                                : () {
                                    unawaited(
                                      _locationService.openSettingsForPermission(
                                        _locationSnapshot!.state,
                                      ),
                                    );
                                  },
                          ),
                          StationMap(
                            stations: _stations,
                            userLocation: _locationSnapshot,
                          ),
                          const SchedulesView(embedded: true),
                          OrdersView(
                            embedded: true,
                            onExploreStations: () => _navigateToTab(0),
                          ),
                          const WalletProfileView(),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
      bottomNavigationBar: isStaff
          ? null
          : NavigationBar(
              selectedIndex: _currentTabIndex,
              onDestinationSelected: _navigateToTab,
              height: 66,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.shower_outlined),
                  selectedIcon: Icon(Icons.shower),
                  label: 'Chuveiros',
                ),
                NavigationDestination(
                  icon: Icon(Icons.map_outlined),
                  selectedIcon: Icon(Icons.map),
                  label: 'Mapa',
                ),
                NavigationDestination(
                  icon: Icon(Icons.schedule_outlined),
                  selectedIcon: Icon(Icons.schedule),
                  label: 'Horários',
                ),
                NavigationDestination(
                  icon: Icon(Icons.qr_code_outlined),
                  selectedIcon: Icon(Icons.qr_code),
                  label: 'QR Code',
                ),
                NavigationDestination(
                  icon: Icon(Icons.account_balance_wallet_outlined),
                  selectedIcon: Icon(Icons.account_balance_wallet),
                  label: 'Carteira',
                ),
              ],
            ),
    );
  }
}
