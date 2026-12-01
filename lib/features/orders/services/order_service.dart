import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../auth/services/auth_service.dart';
import '../../stations/models/station_model.dart';
import '../../stations/services/api_service.dart';
import '../../wallet/models/wallet_transaction.dart';
import '../models/order_model.dart';

class OrderValidationResult {
  final OrderModel? order;
  final String? errorMessage;

  const OrderValidationResult({this.order, this.errorMessage});
  bool get isSuccess => order != null;
}

class _PendingOrderPayload {
  final String clientVoucherId;
  final String textCode;
  final String stationId;
  final String scheduledTime;
  final List<String> extras;
  final String paymentMethod;
  final Map<String, dynamic> orderSnapshot;

  const _PendingOrderPayload({
    required this.clientVoucherId,
    required this.textCode,
    required this.stationId,
    required this.scheduledTime,
    required this.extras,
    required this.paymentMethod,
    required this.orderSnapshot,
  });

  Map<String, dynamic> toJson() => {
        'client_voucher_id': clientVoucherId,
        'text_code': textCode,
        'station_id': stationId,
        'scheduled_time': scheduledTime,
        'extras': extras,
        'payment_method': paymentMethod,
        'order_snapshot': orderSnapshot,
      };

  factory _PendingOrderPayload.fromJson(Map<String, dynamic> json) {
    return _PendingOrderPayload(
      clientVoucherId: (json['client_voucher_id'] ?? '').toString(),
      textCode: (json['text_code'] ?? '').toString(),
      stationId: (json['station_id'] ?? '').toString(),
      scheduledTime: (json['scheduled_time'] ?? 'Entrada Imediata').toString(),
      extras: (json['extras'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      paymentMethod: (json['payment_method'] ?? 'wallet').toString(),
      orderSnapshot: (json['order_snapshot'] as Map<String, dynamic>?) ?? {},
    );
  }
}

class OrderService {
  static final OrderService _instance = OrderService._internal();
  static final math.Random _rng = _createRng();

  factory OrderService() => _instance;

  OrderService._internal() {
    ApiService.addOnlineListener(() {
      unawaited(syncPendingOrders());
    });
    AuthService().sessionNotifier.addListener(_onSessionChanged);
  }

  static math.Random _createRng() {
    try {
      return math.Random.secure();
    } catch (_) {
      return math.Random();
    }
  }

  final List<OrderModel> _orders = [];
  final ValueNotifier<int> ordersVersion = ValueNotifier<int>(0);
  final ValueNotifier<bool> isSyncingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<String?> lastSyncErrorNotifier =
      ValueNotifier<String?>(null);

  String? _lastSessionUserId;
  bool _isSyncingPending = false;

  static String _ordersCacheKey(String userId) =>
      'ishower_cached_orders_v1_$userId';
  static String _pendingQueueKey(String userId) =>
      'ishower_pending_orders_v1_$userId';

  int get pendingSyncCount => _orders.where((o) => o.pendingSync).length;
  bool get hasPendingSync => pendingSyncCount > 0;

  void _notifyChanged() {
    ordersVersion.value++;
  }

  void _onSessionChanged() {
    final session = AuthService().currentSession;
    if (session == null) {
      _lastSessionUserId = null;
      clearLocalOrders();
      return;
    }
    if (session.userId != _lastSessionUserId) {
      _lastSessionUserId = session.userId;
      unawaited(loadCachedOrders());
    }
  }

  static String extractLookupCode(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.toUpperCase().startsWith('ISHOWER:')) {
      final parts = trimmed.split(':');
      if (parts.isNotEmpty && parts.last.trim().isNotEmpty) {
        return parts.last.trim();
      }
    }
    return trimmed;
  }

  static String _generateUuidV4() {
    final bytes = List<int>.generate(16, (_) => _rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int v) => v.toRadixString(16).padLeft(2, '0');
    return '${hex(bytes[0])}${hex(bytes[1])}${hex(bytes[2])}${hex(bytes[3])}-'
        '${hex(bytes[4])}${hex(bytes[5])}-'
        '${hex(bytes[6])}${hex(bytes[7])}-'
        '${hex(bytes[8])}${hex(bytes[9])}-'
        '${hex(bytes[10])}${hex(bytes[11])}${hex(bytes[12])}${hex(bytes[13])}${hex(bytes[14])}${hex(bytes[15])}';
  }

  static String _generate6DigitCode() {
    final value = 100000 + _rng.nextInt(900000);
    return value.toString();
  }

  static String? _mapStatusParam(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'ativo':
      case 'pending':
        return 'PENDING';
      case 'usado':
      case 'used':
        return 'USED';
      case 'cancelado':
      case 'cancelled':
      case 'revoked':
        return 'CANCELLED';
      default:
        return null;
    }
  }

  List<OrderModel> get orders {
    final session = AuthService().currentSession;
    if (session != null &&
        (session.role == 'PARTNER_MANAGER' ||
            session.role == 'PARTNER_OPERATOR') &&
        session.stationId != null &&
        session.stationId!.isNotEmpty) {
      return List.unmodifiable(
        _orders.where((o) => o.station.id == session.stationId),
      );
    }
    return List.unmodifiable(_orders);
  }

  Future<List<OrderModel>> _readOrdersCache(String userId) async {
    if (userId.isEmpty) return [];
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_ordersCacheKey(userId));
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(OrderModel.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeOrdersCache(
    String userId,
    List<OrderModel> incoming, {
    required bool replaceServerItems,
  }) async {
    if (userId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      List<OrderModel> merged;
      if (replaceServerItems) {
        final existingPending = (await _readOrdersCache(userId))
            .where((o) => o.pendingSync)
            .toList();
        final fetchedIds = incoming.map((o) => o.id).toSet();
        final fetchedCodes = incoming.map((o) => o.textCode).toSet();
        final remainingPending = existingPending
            .where(
              (p) =>
                  !fetchedIds.contains(p.id) &&
                  !fetchedCodes.contains(p.textCode),
            )
            .toList();
        merged = [...remainingPending, ...incoming];
      } else {
        final existing = await _readOrdersCache(userId);
        final byKey = <String, OrderModel>{
          for (final o in existing) o.id: o,
        };
        for (final o in incoming) {
          byKey[o.id] = o;
        }
        merged = byKey.values.toList()
          ..sort((a, b) => b.date.compareTo(a.date));
      }
      await prefs.setString(
        _ordersCacheKey(userId),
        jsonEncode(merged.map((o) => o.toJson()).toList()),
      );
    } catch (_) {
      // Ignore cache persistence errors
    }
  }

  Future<List<_PendingOrderPayload>> _readPendingQueue(String userId) async {
    if (userId.isEmpty) return [];
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingQueueKey(userId));
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(_PendingOrderPayload.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _writePendingQueue(
    String userId,
    List<_PendingOrderPayload> items,
  ) async {
    if (userId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (items.isEmpty) {
        await prefs.remove(_pendingQueueKey(userId));
      } else {
        await prefs.setString(
          _pendingQueueKey(userId),
          jsonEncode(items.map((e) => e.toJson()).toList()),
        );
      }
    } catch (_) {
      // Ignore cache persistence errors
    }
  }

  List<OrderModel> _mergeCachedAndPending(
    List<OrderModel> cached,
    List<_PendingOrderPayload> pending,
  ) {
    final pendingModels = pending
        .map((p) => OrderModel.fromJson({...p.orderSnapshot, 'pending_sync': true}))
        .toList();
    final pendingIds = pendingModels.map((o) => o.id).toSet();
    final filteredCached = cached.where((c) => !pendingIds.contains(c.id));
    final merged = [...pendingModels, ...filteredCached]
      ..sort((a, b) {
        if (a.pendingSync != b.pendingSync) return a.pendingSync ? -1 : 1;
        return b.date.compareTo(a.date);
      });
    return merged;
  }

  static List<OrderModel> _applyLocalOrderFilters(
    List<OrderModel> source, {
    String? status,
    String? query,
    int limit = 100,
  }) {
    final mappedStatus = _mapStatusParam(status);
    final q = query?.trim().toLowerCase() ?? '';

    var items = source.where((o) {
      if (mappedStatus != null) {
        if (mappedStatus == 'PENDING' && !o.isActive) return false;
        if (mappedStatus == 'CANCELLED' && !o.isCancelled) return false;
        if (mappedStatus == 'USED' && (o.isActive || o.isCancelled)) {
          return false;
        }
      }
      if (q.isNotEmpty) {
        final matchCode = o.textCode.toLowerCase().contains(q);
        final matchStation = o.station.name.toLowerCase().contains(q);
        final matchDriver = (o.driverName ?? '').toLowerCase().contains(q);
        final matchExtra = o.extras.any((e) => e.toLowerCase().contains(q));
        if (!matchCode && !matchStation && !matchDriver && !matchExtra) {
          return false;
        }
      }
      return true;
    }).toList();

    if (limit > 0 && items.length > limit) {
      items = items.sublist(0, limit);
    }
    return items;
  }

  Future<void> loadCachedOrders() async {
    final userId = AuthService().currentSession?.userId ?? '';
    if (userId.isEmpty) return;
    final cached = await _readOrdersCache(userId);
    final pending = await _readPendingQueue(userId);
    final merged = _mergeCachedAndPending(cached, pending);
    if (merged.isEmpty) return;
    _orders
      ..clear()
      ..addAll(merged);
    _notifyChanged();
  }

  Future<List<OrderModel>> fetchOrders({
    String? status,
    String? query,
    int limit = 100,
    int offset = 0,
  }) async {
    final userId = AuthService().currentSession?.userId ?? '';

    if (userId.isNotEmpty) {
      final queue = await _readPendingQueue(userId);
      if (queue.isNotEmpty) {
        await syncPendingOrders();
      }
    }

    final queryParams = <String, String>{};
    final serverStatus = _mapStatusParam(status);
    if (serverStatus != null) queryParams['status'] = serverStatus;
    final cleanQuery = query?.trim() ?? '';
    if (cleanQuery.isNotEmpty) queryParams['q'] = cleanQuery;
    if (limit > 0) queryParams['limit'] = limit.toString();
    if (offset > 0) queryParams['offset'] = offset.toString();

    final uri = Uri.parse('${ApiService.baseUrl}/vouchers').replace(
      queryParameters: queryParams.isEmpty ? null : queryParams,
    );

    http.Response? response;
    try {
      response = await ApiService.sendRequest(
        (client) => client.get(uri, headers: ApiService.buildAuthHeaders()),
      );
    } catch (_) {
      response = null;
    }

    if (response != null && response.statusCode == 200) {
      final List<dynamic> data = jsonDecode(response.body);
      final fetched = data
          .whereType<Map<String, dynamic>>()
          .map(OrderModel.fromJson)
          .toList();

      final pending = userId.isNotEmpty
          ? await _readPendingQueue(userId)
          : <_PendingOrderPayload>[];
      final fetchedIds = fetched.map((o) => o.id).toSet();
      final fetchedCodes = fetched.map((o) => o.textCode).toSet();
      final activePending = pending
          .where(
            (p) =>
                !fetchedIds.contains(p.clientVoucherId) &&
                !fetchedCodes.contains(p.textCode),
          )
          .map(
            (p) => OrderModel.fromJson({
              ...p.orderSnapshot,
              'pending_sync': true,
            }),
          )
          .toList();

      final isUnfiltered = serverStatus == null && cleanQuery.isEmpty && offset == 0;
      if (userId.isNotEmpty) {
        await _writeOrdersCache(
          userId,
          fetched,
          replaceServerItems: isUnfiltered,
        );
      }

      final visiblePending = _applyLocalOrderFilters(
        activePending,
        status: status,
        query: cleanQuery,
      );

      _orders
        ..clear()
        ..addAll(visiblePending)
        ..addAll(fetched);
      ApiService.isUsingOfflineCacheNotifier.value = false;
      _notifyChanged();
      return orders;
    } else if (response != null && response.statusCode == 401) {
      AuthService().logout();
      return orders;
    }

    if (userId.isNotEmpty) {
      final cached = await _readOrdersCache(userId);
      final pending = await _readPendingQueue(userId);
      final merged = _mergeCachedAndPending(cached, pending);
      if (merged.isNotEmpty) {
        ApiService.isUsingOfflineCacheNotifier.value = true;
        _orders
          ..clear()
          ..addAll(
            _applyLocalOrderFilters(
              merged,
              status: status,
              query: cleanQuery,
              limit: limit,
            ),
          );
        _notifyChanged();
      }
    }
    return orders;
  }

  void clearLocalOrders() {
    _orders.clear();
    _notifyChanged();
  }

  Future<OrderModel> createOrder({
    required Station station,
    required List<String> extras,
    required double totalPrice,
    required String scheduledTime,
    String paymentMethod = 'wallet',
  }) async {
    if (!station.isAvailable) {
      throw Exception(
          'Este posto está temporariamente indisponível para reservas.');
    }

    final session = AuthService().currentSession;
    if (paymentMethod == 'wallet' &&
        session != null &&
        session.isDriver &&
        session.balance < totalPrice) {
      throw Exception(
          'Saldo insuficiente na carteira. Faça uma recarga PIX na aba Carteira ou selecione PIX Instantâneo.');
    }

    final clientVoucherId = _generateUuidV4();
    final localTextCode = _generate6DigitCode();

    http.Response? response;
    try {
      final headers = ApiService.buildAuthHeaders(jsonContentType: true)
        ..['Idempotency-Key'] = clientVoucherId;
      response = await ApiService.sendRequest(
        (client) => client.post(
          Uri.parse('${ApiService.baseUrl}/vouchers'),
          headers: headers,
          body: jsonEncode({
            'client_voucher_id': clientVoucherId,
            'text_code': localTextCode,
            'station_id': station.id,
            'scheduled_time': scheduledTime,
            'extras': extras,
            'payment_method': paymentMethod,
          }),
        ),
      );
    } catch (_) {
      response = null;
    }

    if (response != null) {
      if (response.statusCode == 201 || response.statusCode == 200) {
        final Map<String, dynamic> data = jsonDecode(response.body);
        final created = OrderModel.fromJson(data);
        _orders.removeWhere((o) => o.id == created.id);
        _orders.insert(0, created);
        if (session != null) {
          await _writeOrdersCache(
            session.userId,
            [created],
            replaceServerItems: false,
          );
        }
        _notifyChanged();
        await AuthService().refreshSession(notifyWallet: true);
        return created;
      } else if (response.statusCode == 402) {
        throw Exception(
            'Saldo insuficiente na carteira iShower. Faça uma recarga PIX na aba Carteira.');
      } else if (response.statusCode == 409) {
        throw Exception(
            'Este posto está temporariamente indisponível para reservas.');
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        throw Exception('Sessão expirada ou sem permissão para reservar.');
      } else if (response.statusCode >= 400 && response.statusCode < 500) {
        throw Exception('Não foi possível confirmar a reserva no momento.');
      }
    }

    // Offline-first fallback: persist queue item locally and issue immediate voucher for reconnect sync.
    if (session == null) {
      throw Exception(
        'Não foi possível conectar ao servidor para concluir a reserva. Aguarde alguns instantes e tente novamente.',
      );
    }

    final offlineOrder = OrderModel(
      id: clientVoucherId,
      station: station,
      qrCodeData: 'ISHOWER:${station.id}:$localTextCode',
      textCode: localTextCode,
      date: DateTime.now(),
      totalPrice: totalPrice,
      extras: extras,
      status: 'ativo',
      scheduledTime: scheduledTime,
      driverName: session.name,
      pendingSync: true,
      clientVoucherId: clientVoucherId,
    );

    final pendingItem = _PendingOrderPayload(
      clientVoucherId: clientVoucherId,
      textCode: localTextCode,
      stationId: station.id,
      scheduledTime: scheduledTime,
      extras: extras,
      paymentMethod: paymentMethod,
      orderSnapshot: offlineOrder.toJson(),
    );

    final currentQueue = await _readPendingQueue(session.userId);
    currentQueue.insert(0, pendingItem);
    await _writePendingQueue(session.userId, currentQueue);
    await _writeOrdersCache(
      session.userId,
      [offlineOrder],
      replaceServerItems: false,
    );

    if (paymentMethod == 'wallet' && session.isDriver) {
      await AuthService().adjustLocalBalance(-totalPrice);
      await AuthService().recordLocalTransaction(
        WalletTransaction(
          id: clientVoucherId,
          amountCents: (totalPrice * 100).round(),
          type: 'VOUCHER_USAGE',
          referenceId: 'OFFLINE_$localTextCode',
          createdAt: DateTime.now(),
        ),
      );
    }

    ApiService.isUsingOfflineCacheNotifier.value = true;
    _orders.removeWhere((o) => o.id == offlineOrder.id);
    _orders.insert(0, offlineOrder);
    _notifyChanged();
    return offlineOrder;
  }

  Future<int> syncPendingOrders() async {
    final session = AuthService().currentSession;
    if (session == null || _isSyncingPending) return 0;

    final queue = await _readPendingQueue(session.userId);
    if (queue.isEmpty) return 0;

    _isSyncingPending = true;
    isSyncingNotifier.value = true;
    int syncedCount = 0;
    final remaining = <_PendingOrderPayload>[];
    String? syncError;
    bool networkAborted = false;

    try {
      for (int i = 0; i < queue.length; i++) {
        final item = queue[i];
        if (networkAborted) {
          remaining.add(item);
          continue;
        }

        http.Response? response;
        try {
          final headers = ApiService.buildAuthHeaders(jsonContentType: true)
            ..['Idempotency-Key'] = item.clientVoucherId;
          response = await ApiService.sendRequest(
            (client) => client.post(
              Uri.parse('${ApiService.baseUrl}/vouchers'),
              headers: headers,
              body: jsonEncode({
                'client_voucher_id': item.clientVoucherId,
                'text_code': item.textCode,
                'station_id': item.stationId,
                'scheduled_time': item.scheduledTime,
                'extras': item.extras,
                'payment_method': item.paymentMethod,
              }),
            ),
          );
        } catch (_) {
          networkAborted = true;
          remaining.add(item);
          continue;
        }

        if (response.statusCode == 200 || response.statusCode == 201) {
          final Map<String, dynamic> data = jsonDecode(response.body);
          final synced = OrderModel.fromJson(data);
          final idx = _orders.indexWhere(
            (o) =>
                o.id == item.clientVoucherId ||
                o.clientVoucherId == item.clientVoucherId ||
                o.textCode == item.textCode,
          );
          if (idx >= 0) {
            _orders[idx] = synced;
          } else {
            _orders.insert(0, synced);
          }
          await _writeOrdersCache(
            session.userId,
            [synced],
            replaceServerItems: false,
          );
          syncedCount++;
        } else if (response.statusCode == 401) {
          remaining.add(item);
          networkAborted = true;
          AuthService().logout();
        } else if (response.statusCode >= 500) {
          networkAborted = true;
          remaining.add(item);
        } else {
          // 400 / 402 / 403 / 404 / 409: drop from pending queue cleanly and mark cancelled locally
          syncError =
              'Reserva offline #${item.textCode} não pôde ser confirmada pelo servidor.';
          final idx = _orders.indexWhere((o) => o.id == item.clientVoucherId);
          if (idx >= 0) {
            final rejected = OrderModel.fromJson({
              ..._orders[idx].toJson(),
              'status': 'CANCELLED',
              'pending_sync': false,
            });
            _orders[idx] = rejected;
            await _writeOrdersCache(
              session.userId,
              [rejected],
              replaceServerItems: false,
            );
          }
        }
      }

      await _writePendingQueue(session.userId, remaining);
      lastSyncErrorNotifier.value = syncError;
      if (syncedCount > 0) {
        await AuthService().refreshSession(notifyWallet: true);
      }
      _notifyChanged();
      return syncedCount;
    } finally {
      _isSyncingPending = false;
      isSyncingNotifier.value = false;
    }
  }

  Future<OrderModel> cancelOrder(OrderModel target) async {
    final session = AuthService().currentSession;
    if (target.pendingSync && session != null) {
      final queue = await _readPendingQueue(session.userId);
      final match = queue.where(
        (p) => p.clientVoucherId == target.id || p.textCode == target.textCode,
      );
      final wasWallet = match.any((m) => m.paymentMethod == 'wallet');
      final remaining = queue
          .where(
            (p) =>
                p.clientVoucherId != target.id && p.textCode != target.textCode,
          )
          .toList();
      await _writePendingQueue(session.userId, remaining);

      final cancelled = OrderModel.fromJson({
        ...target.toJson(),
        'status': 'CANCELLED',
        'pending_sync': false,
      });
      final idx = _orders.indexWhere((o) => o.id == target.id);
      if (idx >= 0) _orders[idx] = cancelled;
      await _writeOrdersCache(
        session.userId,
        [cancelled],
        replaceServerItems: false,
      );
      if (wasWallet && session.isDriver) {
        await AuthService().adjustLocalBalance(target.totalPrice);
      }
      _notifyChanged();
      return cancelled;
    }

    http.Response response;
    try {
      response = await ApiService.sendRequest(
        (client) => client.post(
          Uri.parse('${ApiService.baseUrl}/vouchers/${target.id}/cancel'),
          headers: ApiService.buildAuthHeaders(jsonContentType: true),
        ),
      );
    } catch (_) {
      throw Exception(
        'Não foi possível conectar ao servidor para cancelar a reserva.',
      );
    }

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final updated = OrderModel.fromJson(data);
      final idx = _orders.indexWhere((o) => o.id == updated.id);
      if (idx >= 0) {
        _orders[idx] = updated;
      }
      if (session != null) {
        await _writeOrdersCache(
          session.userId,
          [updated],
          replaceServerItems: false,
        );
      }
      _notifyChanged();
      await AuthService().refreshSession(notifyWallet: true);
      return updated;
    } else if (response.statusCode == 403) {
      throw Exception('Você não possui permissão para cancelar esta reserva.');
    } else if (response.statusCode == 409) {
      throw Exception('Apenas reservas ativas podem ser canceladas.');
    } else if (response.statusCode == 401) {
      AuthService().logout();
      throw Exception('Sua sessão expirou. Entre novamente.');
    }

    throw Exception('Não foi possível cancelar a reserva no momento.');
  }

  Future<OrderValidationResult> validateOrderDetailed(String code) async {
    final rawTrimmed = code.trim();
    final cleanCode = extractLookupCode(rawTrimmed);
    if (cleanCode.isEmpty) {
      return const OrderValidationResult(
        errorMessage: 'Informe um código de 6 dígitos ou escaneie um QR Code.',
      );
    }

    http.Response response;
    try {
      response = await ApiService.sendRequest(
        (client) => client.post(
          Uri.parse('${ApiService.baseUrl}/scan/voucher'),
          headers: ApiService.buildAuthHeaders(jsonContentType: true),
          body: jsonEncode({'code': rawTrimmed}),
        ),
      );
    } catch (_) {
      return const OrderValidationResult(
        errorMessage:
            'Back-end indisponível para validar o código. Aguarde o servidor iniciar e tente novamente.',
      );
    }

    if (response.statusCode == 200) {
      final Map<String, dynamic> data = jsonDecode(response.body);
      if (data['voucher'] is Map<String, dynamic>) {
        final validated =
            OrderModel.fromJson(data['voucher'] as Map<String, dynamic>);
        final idx = _orders.indexWhere(
          (o) => o.id == validated.id || o.textCode == validated.textCode,
        );
        if (idx >= 0) {
          _orders[idx] = validated;
        } else {
          _orders.insert(0, validated);
        }
        final session = AuthService().currentSession;
        if (session != null) {
          await _writeOrdersCache(
            session.userId,
            [validated],
            replaceServerItems: false,
          );
        }
        _notifyChanged();
        return OrderValidationResult(order: validated);
      }
    } else if (response.statusCode == 403) {
      return const OrderValidationResult(
        errorMessage: 'Acesso negado: este voucher pertence a outro posto.',
      );
    } else if (response.statusCode == 404) {
      return const OrderValidationResult(
        errorMessage: 'Código não encontrado na base de reservas.',
      );
    } else if (response.statusCode == 409) {
      await fetchOrders();
      return const OrderValidationResult(
        errorMessage:
            'Este voucher já foi utilizado ou cancelado anteriormente.',
      );
    } else if (response.statusCode == 401) {
      AuthService().logout();
      return const OrderValidationResult(
        errorMessage: 'Sessão expirada. Faça login novamente.',
      );
    }

    return const OrderValidationResult(
      errorMessage: 'Falha ao validar o código informado.',
    );
  }
}
