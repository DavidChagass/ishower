import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/custom_primary_button.dart';
import '../models/order_model.dart';
import '../services/order_service.dart';
import 'widgets/order_list_tile.dart';

class OrdersView extends StatefulWidget {
  final VoidCallback? onExploreStations;
  final bool embedded;

  const OrdersView({
    super.key,
    this.onExploreStations,
    this.embedded = false,
  });

  @override
  State<OrdersView> createState() => _OrdersViewState();
}

class _OrdersViewState extends State<OrdersView> {
  final OrderService _orderService = OrderService();
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  String _statusFilter = 'todos'; // 'todos' | 'ativo' | 'usado' | 'cancelado'
  String _searchQuery = '';
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _orderService.ordersVersion.addListener(_onOrdersUpdated);
    unawaited(_initLoad());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _orderService.ordersVersion.removeListener(_onOrdersUpdated);
    super.dispose();
  }

  Future<void> _initLoad() async {
    await _orderService.loadCachedOrders();
    if (mounted) {
      await _refreshOrders();
    }
  }

  void _onOrdersUpdated() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshOrders() async {
    if (mounted) setState(() => _loading = true);
    await _orderService.fetchOrders(
      status: _statusFilter == 'todos' ? null : _statusFilter,
      query: _searchQuery,
    );
    if (mounted) {
      setState(() => _loading = false);
    }
  }

  void _onStatusChanged(String status) {
    setState(() => _statusFilter = status);
    unawaited(_refreshOrders());
  }

  void _onSearchInput(String value) {
    setState(() {});
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) {
        _searchQuery = value.trim();
        unawaited(_refreshOrders());
      }
    });
  }

  Future<void> _confirmCancel(OrderModel order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cancelar reserva #${order.textCode}?'),
        content: Text(
          order.pendingSync
              ? 'Esta reserva offline será removida da fila local antes de ir ao servidor.'
              : 'A reserva no ${order.station.name} será cancelada e o valor será estornado para sua carteira iShower.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Manter'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.statusBusy,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar cancelamento'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await _orderService.cancelOrder(order);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Reserva cancelada e valor estornado na carteira!'),
          backgroundColor: AppColors.statusAvailable,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.statusBusy,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleOrders = _orderService.orders;
    final pendingCount = _orderService.pendingSyncCount;
    final canPop = Navigator.canPop(context);
    final hasFilters = _statusFilter != 'todos' || _searchQuery.isNotEmpty;

    final content = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Column(
            children: [
              TextField(
                controller: _searchController,
                onChanged: _onSearchInput,
                onSubmitted: (v) {
                  _searchDebounce?.cancel();
                  _searchQuery = v.trim();
                  unawaited(_refreshOrders());
                },
                decoration: InputDecoration(
                  hintText: 'Buscar por código (6 dígitos) ou posto...',
                  prefixIcon: const Icon(Icons.search, size: 19),
                  isDense: true,
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _searchDebounce?.cancel();
                            _searchController.clear();
                            _searchQuery = '';
                            unawaited(_refreshOrders());
                          },
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('Todos'),
                            selected: _statusFilter == 'todos',
                            onSelected: (_) => _onStatusChanged('todos'),
                          ),
                          const SizedBox(width: 6),
                          ChoiceChip(
                            label: const Text('Ativos'),
                            selected: _statusFilter == 'ativo',
                            onSelected: (_) => _onStatusChanged('ativo'),
                          ),
                          const SizedBox(width: 6),
                          ChoiceChip(
                            label: const Text('Usados'),
                            selected: _statusFilter == 'usado',
                            onSelected: (_) => _onStatusChanged('usado'),
                          ),
                          const SizedBox(width: 6),
                          ChoiceChip(
                            label: const Text('Cancelados'),
                            selected: _statusFilter == 'cancelado',
                            onSelected: (_) => _onStatusChanged('cancelado'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    tooltip: 'Atualizar pedidos',
                    onPressed: _refreshOrders,
                  ),
                ],
              ),
              if (pendingCount > 0) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.accentGold.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.accentGold.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.sync_problem_outlined,
                        size: 16,
                        color: AppColors.accentGold,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '$pendingCount reserva(s) na fila offline aguardando sincronização.',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.accentGold,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          final synced = await _orderService.syncPendingOrders();
                          if (synced > 0) {
                            await _refreshOrders();
                          }
                        },
                        child: const Text('Sincronizar'),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (_loading && visibleOrders.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _loading && visibleOrders.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : visibleOrders.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.qr_code_2_rounded,
                              size: 56,
                              color: Colors.grey,
                            ),
                            const SizedBox(height: 14),
                            Text(
                              hasFilters
                                  ? 'Nenhuma reserva encontrada neste filtro.'
                                  : 'Nenhum pedido realizado ainda.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.grey,
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 18),
                            if (widget.onExploreStations != null && !hasFilters)
                              CustomPrimaryButton(
                                height: 44,
                                text: 'Ver Chuveiros Próximos',
                                icon: Icons.shower,
                                onPressed: widget.onExploreStations,
                              ),
                          ],
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _refreshOrders,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                        itemCount: visibleOrders.length,
                        itemBuilder: (context, index) {
                          final order = visibleOrders[index];
                          return OrderListTile(
                            order: order,
                            onCancel:
                                order.isActive ? () => _confirmCancel(order) : null,
                          );
                        },
                      ),
                    ),
        ),
      ],
    );

    if (widget.embedded) {
      return content;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Meus Pedidos & QR Code'),
        leading: canPop
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.pop(context),
              )
            : null,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Atualizar pedidos',
            onPressed: _refreshOrders,
          ),
        ],
      ),
      body: content,
    );
  }
}
