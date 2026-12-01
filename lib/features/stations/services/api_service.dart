import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../auth/services/auth_service.dart';
import '../models/station_model.dart';
import 'location_service.dart';

enum BackendConnectionStatus { online, checking, waking, offline }

class ApiService {
  static const String _prefApiUrlKey = 'ishower_api_base_url_v1';
  static const String _prefStationsCacheKey = 'ishower_cached_stations_v1';
  static const String _prefStationsSyncAtKey =
      'ishower_cached_stations_sync_at_v1';
  static const String defaultBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://ishower-back.onrender.com/api/v1',
  );

  static String _baseUrl = defaultBaseUrl;
  static String get baseUrl => _baseUrl;

  static http.Client _client = http.Client();
  static void setHttpClient(http.Client client) {
    _client = client;
  }

  static void resetHttpClient() {
    _client = http.Client();
  }

  static final ValueNotifier<BackendConnectionStatus> backendStatusNotifier =
      ValueNotifier<BackendConnectionStatus>(BackendConnectionStatus.checking);
  static final ValueNotifier<int> wakingSecondsNotifier = ValueNotifier<int>(0);
  static final ValueNotifier<bool> isUsingOfflineCacheNotifier =
      ValueNotifier<bool>(false);
  static final ValueNotifier<DateTime?> lastSyncAtNotifier =
      ValueNotifier<DateTime?>(null);

  static final List<VoidCallback> _onlineListeners = [];

  static void addOnlineListener(VoidCallback listener) {
    if (!_onlineListeners.contains(listener)) {
      _onlineListeners.add(listener);
    }
  }

  static int _pendingRequests = 0;
  static Future<bool>? _inFlightHealthCheck;

  static Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefApiUrlKey);
      if (saved != null && saved.trim().isNotEmpty) {
        _baseUrl = _normalizeBaseUrl(saved);
      }
      final rawSyncAt = prefs.getString(_prefStationsSyncAtKey);
      if (rawSyncAt != null && rawSyncAt.isNotEmpty) {
        lastSyncAtNotifier.value = DateTime.tryParse(rawSyncAt);
      }
    } catch (_) {
      // Ignore in test environments without plugin channel
    }
  }

  static String _normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (!trimmed.endsWith('/api/v1')) {
      trimmed = '$trimmed/api/v1';
    }
    return trimmed;
  }

  static Future<void> setCustomBaseUrl(String rawUrl) async {
    final normalized = rawUrl.trim().isEmpty
        ? defaultBaseUrl
        : _normalizeBaseUrl(rawUrl);
    _baseUrl = normalized;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (rawUrl.trim().isEmpty) {
        await prefs.remove(_prefApiUrlKey);
      } else {
        await prefs.setString(_prefApiUrlKey, normalized);
      }
    } catch (_) {
      // Ignore in test environments
    }
  }

  /// Executes an HTTP call while surfacing Render cold-start feedback via [backendStatusNotifier].
  static Future<http.Response> sendRequest(
    Future<http.Response> Function(http.Client client) requestFn, {
    Duration slowAfter = const Duration(milliseconds: 2500),
    Duration timeout = const Duration(seconds: 55),
  }) async {
    _pendingRequests++;
    final startedAt = DateTime.now();
    Timer? slowTimer;
    Timer? tickTimer;

    void markWaking() {
      final elapsed = DateTime.now().difference(startedAt).inSeconds;
      wakingSecondsNotifier.value = elapsed > 0 ? elapsed : 1;
      backendStatusNotifier.value = BackendConnectionStatus.waking;
    }

    slowTimer = Timer(slowAfter, () {
      markWaking();
      tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => markWaking());
    });

    try {
      final response = await requestFn(_client).timeout(timeout);
      final wasNotOnline =
          backendStatusNotifier.value != BackendConnectionStatus.online;
      backendStatusNotifier.value = BackendConnectionStatus.online;
      wakingSecondsNotifier.value = 0;
      if (wasNotOnline && _onlineListeners.isNotEmpty) {
        for (final listener in List<VoidCallback>.from(_onlineListeners)) {
          Future.microtask(listener);
        }
      }
      return response;
    } catch (e) {
      if (_pendingRequests <= 1 || e is TimeoutException) {
        backendStatusNotifier.value = BackendConnectionStatus.offline;
      }
      rethrow;
    } finally {
      _pendingRequests = (_pendingRequests - 1).clamp(0, 999);
      slowTimer.cancel();
      tickTimer?.cancel();
    }
  }

  /// Pings `/health` to wake a hibernating backend and update global connection banners.
  static Future<bool> checkHealth({bool force = false}) async {
    if (!force && _inFlightHealthCheck != null) {
      return _inFlightHealthCheck!;
    }

    if (backendStatusNotifier.value != BackendConnectionStatus.online) {
      backendStatusNotifier.value = BackendConnectionStatus.checking;
    }

    late final Future<bool> checkFuture;
    checkFuture = () async {
      try {
        final response = await sendRequest(
          (client) => client.get(
            Uri.parse('$baseUrl/health'),
            headers: const {'Accept': 'application/json'},
          ),
          slowAfter: const Duration(milliseconds: 2000),
          timeout: const Duration(seconds: 55),
        );
        return response.statusCode >= 200 && response.statusCode < 300;
      } catch (_) {
        return false;
      } finally {
        if (_inFlightHealthCheck == checkFuture) {
          _inFlightHealthCheck = null;
        }
      }
    }();

    _inFlightHealthCheck = checkFuture;
    return checkFuture;
  }

  static Map<String, String> buildAuthHeaders({bool jsonContentType = false}) {
    final headers = <String, String>{};
    if (jsonContentType) {
      headers['Content-Type'] = 'application/json';
    }
    final token = AuthService().currentSession?.token ?? '';
    if (token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  static Future<List<Station>> _loadCachedStations() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefStationsCacheKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(Station.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveCachedStations(
    List<Station> incoming, {
    required bool replaceAll,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      List<Station> toStore;
      if (replaceAll) {
        toStore = incoming;
      } else {
        final existing = await _loadCachedStations();
        final byId = <String, Station>{
          for (final s in existing) s.id: s,
        };
        for (final s in incoming) {
          byId[s.id] = s;
        }
        toStore = byId.values.toList();
      }
      await prefs.setString(
        _prefStationsCacheKey,
        jsonEncode(toStore.map((s) => s.toJson()).toList()),
      );
      final now = DateTime.now();
      lastSyncAtNotifier.value = now;
      await prefs.setString(_prefStationsSyncAtKey, now.toIso8601String());
    } catch (_) {
      // Ignore cache persistence errors
    }
  }

  static List<Station> _filterCachedStations(
    List<Station> cached, {
    String? scopedStationId,
    double? lat,
    double? lng,
    double? radiusKm,
    String? query,
    bool? availableOnly,
    int limit = 20,
  }) {
    final hasCoords = lat != null && lng != null;
    final cleanQuery = query?.trim().toLowerCase() ?? '';

    var items = cached.map((s) {
      if (!hasCoords) return s;
      final km = distanceKmBetween(lat, lng, s.lat, s.lng);
      final roundedKm = (km * 10).roundToDouble() / 10.0;
      return s.copyWith(distance: roundedKm, hasMeasuredDistance: true);
    }).where((s) {
      if (scopedStationId != null &&
          scopedStationId.isNotEmpty &&
          s.id != scopedStationId) {
        return false;
      }
      if (availableOnly == true && !s.isAvailable) {
        return false;
      }
      if (hasCoords && radiusKm != null && radiusKm > 0 && s.distance > radiusKm) {
        return false;
      }
      if (cleanQuery.isNotEmpty) {
        final matchesName = s.name.toLowerCase().contains(cleanQuery);
        final matchesAddr = s.address.toLowerCase().contains(cleanQuery);
        final matchesService = s.services.any(
          (srv) => srv.name.toLowerCase().contains(cleanQuery),
        );
        if (!matchesName && !matchesAddr && !matchesService) {
          return false;
        }
      }
      return true;
    }).toList();

    if (hasCoords) {
      items.sort((a, b) => a.distance.compareTo(b.distance));
    } else {
      items.sort((a, b) => a.name.compareTo(b.name));
    }
    if (limit > 0 && items.length > limit) {
      items = items.sublist(0, limit);
    }
    return items;
  }

  Future<List<Station>> fetchAvailableStations({
    double? lat,
    double? lng,
    double? radiusKm,
    String? query,
    bool? availableOnly,
    int limit = 20,
    int offset = 0,
  }) async {
    final session = AuthService().currentSession;
    final scopedStationId =
        (session != null &&
                (session.role == 'PARTNER_MANAGER' ||
                    session.role == 'PARTNER_OPERATOR'))
            ? session.stationId
            : null;

    final hasCoords = lat != null && lng != null;
    final cleanQuery = query?.trim() ?? '';
    final queryParams = <String, String>{};
    if (hasCoords) {
      queryParams['lat'] = lat.toStringAsFixed(6);
      queryParams['lng'] = lng.toStringAsFixed(6);
      if (radiusKm != null && radiusKm > 0) {
        queryParams['radius_km'] = radiusKm.toString();
      }
    }
    if (cleanQuery.isNotEmpty) {
      queryParams['q'] = cleanQuery;
    }
    if (availableOnly == true) {
      queryParams['active'] = 'true';
    }
    if (limit > 0) {
      queryParams['limit'] = limit.toString();
    }
    if (offset > 0) {
      queryParams['offset'] = offset.toString();
    }

    final uri = Uri.parse('$baseUrl/stations').replace(
      queryParameters: queryParams.isEmpty ? null : queryParams,
    );

    http.Response? response;
    Object? requestError;
    try {
      response = await sendRequest(
        (client) => client.get(uri, headers: buildAuthHeaders()),
      );
    } catch (e) {
      requestError = e;
    }

    if (response != null && response.statusCode == 200) {
      final List<dynamic> data = jsonDecode(response.body);
      var stations = data
          .whereType<Map<String, dynamic>>()
          .map(Station.fromJson)
          .map(
            (s) => hasCoords
                ? s.copyWith(hasMeasuredDistance: true)
                : s,
          )
          .toList();

      if (scopedStationId != null && scopedStationId.isNotEmpty) {
        stations = stations.where((s) => s.id == scopedStationId).toList();
      }

      final isUnfilteredCatalog = cleanQuery.isEmpty &&
          availableOnly != true &&
          (radiusKm == null || radiusKm <= 0) &&
          offset == 0 &&
          (scopedStationId == null || scopedStationId.isEmpty);
      await _saveCachedStations(stations, replaceAll: isUnfilteredCatalog);
      isUsingOfflineCacheNotifier.value = false;
      return stations;
    }

    final cached = await _loadCachedStations();
    if (cached.isNotEmpty) {
      isUsingOfflineCacheNotifier.value = true;
      return _filterCachedStations(
        cached,
        scopedStationId: scopedStationId,
        lat: lat,
        lng: lng,
        radiusKm: radiusKm,
        query: cleanQuery,
        availableOnly: availableOnly,
        limit: limit,
      );
    }

    if (requestError != null) {
      throw Exception(
        'Não foi possível conectar ao servidor e ainda não há postos salvos localmente.',
      );
    }
    throw Exception('Não foi possível carregar os postos no momento.');
  }

  Future<Station> toggleStationAvailability(
      Station station, bool nextAvailable) async {
    return updateStation(station, active: nextAvailable);
  }

  Future<Station> updateStation(
    Station station, {
    bool? active,
    double? price,
  }) async {
    final session = AuthService().currentSession;
    if (session != null && !session.canManageStations) {
      throw Exception('Você não possui permissão para alterar dados de postos.');
    }
    if (session != null &&
        session.isManager &&
        session.stationId != null &&
        session.stationId != station.id) {
      throw Exception(
          'Você só possui permissão para alterar o posto ao qual está vinculado.');
    }

    final payload = <String, dynamic>{};
    if (active != null) payload['active'] = active;
    if (price != null) payload['price_cents'] = (price * 100).round();

    http.Response response;
    try {
      response = await sendRequest(
        (client) => client.put(
          Uri.parse('$baseUrl/stations/${station.id}'),
          headers: buildAuthHeaders(jsonContentType: true),
          body: jsonEncode(payload),
        ),
      );
    } catch (_) {
      throw Exception(
        'Sem conexão com o servidor para salvar o posto. Aguarde alguns segundos e tente novamente.',
      );
    }

    if (response.statusCode == 200) {
      final Map<String, dynamic> data = jsonDecode(response.body);
      final updated = Station.fromJson(data);
      await _saveCachedStations([updated], replaceAll: false);
      return updated;
    } else if (response.statusCode == 401) {
      AuthService().logout();
      throw Exception('Sua sessão expirou. Entre novamente.');
    } else if (response.statusCode == 403) {
      throw Exception('Sem permissão para alterar este posto.');
    } else if (response.statusCode == 400) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      throw Exception((body['error'] ?? 'Dados inválidos.').toString());
    }

    throw Exception('Não foi possível atualizar o posto.');
  }
}
