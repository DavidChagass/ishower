import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/backend_status_banner.dart';
import '../../auth/models/user_session.dart';
import '../../auth/services/auth_service.dart';
import '../../wallet/views/wallet_profile_view.dart';
import '../models/station_model.dart';
import '../services/api_service.dart';
import 'widgets/station_grid.dart';
import 'widgets/station_map.dart';
import '../../admin/views/admin_view.dart';
import '../../schedules/views/schedules_view.dart';
import '../../orders/services/order_service.dart';
import '../../orders/views/orders_view.dart';

class HomeView extends StatefulWidget {
  final UserSession? session;

  const HomeView({super.key, this.session});

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  final ApiService _apiService = ApiService();
  late Future<List<Station>> _stationsFuture;

  int _currentTabIndex = 0;

  @override
  void initState() {
    super.initState();
    _stationsFuture = _apiService.fetchAvailableStations();
  }

  void _navigateToTab(int index) {
    setState(() {
      _currentTabIndex = index;
    });
  }

  Future<void> _reloadStations() async {
    final future = _apiService.fetchAvailableStations();
    setState(() {
      _stationsFuture = future;
    });
    await future;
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
                : FutureBuilder<List<Station>>(
                    future: _stationsFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
                      } else if (snapshot.hasError) {
                        final msg = snapshot.error
                            .toString()
                            .replaceFirst('Exception: ', '');
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24.0),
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
                                  msg,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: isDark
                                        ? AppColors.textSecondary
                                        : AppColors.lightTextSecondary,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                ElevatedButton.icon(
                                  onPressed: _reloadStations,
                                  icon: const Icon(Icons.refresh, size: 18),
                                  label: const Text('Tentar novamente'),
                                ),
                              ],
                            ),
                          ),
                        );
                      }

                      final stations = snapshot.data ?? [];

                      return IndexedStack(
                        index: _currentTabIndex,
                        children: [
                          StationGrid(
                            stations: stations,
                            onRefresh: _reloadStations,
                          ),
                          StationMap(stations: stations),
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
