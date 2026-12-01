import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ishower/core/theme/app_theme.dart';
import 'package:ishower/core/utils/map_launcher.dart';
import 'package:ishower/features/auth/services/auth_service.dart';
import 'package:ishower/features/orders/services/order_service.dart';
import 'package:ishower/features/stations/services/api_service.dart';
import 'package:ishower/features/stations/services/location_service.dart';
import 'package:ishower/main.dart';

Position _fakePosition(double lat, double lng) {
  return Position(
    longitude: lng,
    latitude: lat,
    timestamp: DateTime(2026, 12, 1),
    accuracy: 10,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
}

class _RecordedMockBackend {
  final MockClient client;
  final List<Uri> stationRequests;
  final List<Uri> voucherGetRequests;
  final List<Map<String, dynamic>> postedVoucherBodies;
  bool simulateOffline = false;

  _RecordedMockBackend({
    required this.client,
    required this.stationRequests,
    required this.voucherGetRequests,
    required this.postedVoucherBodies,
  });
}

_RecordedMockBackend _createMockBackend() {
  final stations = [
    {
      'id': '11111111-1111-4111-8111-111111111111',
      'trade_name': 'Posto Graal - BR 381',
      'address': 'Rodovia Fernão Dias, Km 45 - Betim/MG',
      'distance': 2.5,
      'price_cents': 1500,
      'operating_hours': '24 Horas',
      'max_shower_minutes': 25,
      'cleaning_duration': '25 - 40 min',
      'time_slots': ['08:00', '10:00', '14:00'],
      'lat': -19.9554,
      'lng': -44.0445,
      'active': true,
      'services': [
        {
          'id': 's1',
          'name': 'Toalha',
          'description': 'Toalha limpa',
          'price_cents': 500,
          'active': true,
        },
      ],
    },
    {
      'id': '22222222-2222-4222-8222-222222222222',
      'trade_name': 'Posto Ipiranga Rota 26',
      'address': 'Av. Amazonas, 4500 - Contagem/MG',
      'distance': 5.0,
      'price_cents': 1250,
      'operating_hours': '05:00 - 23:00',
      'max_shower_minutes': 25,
      'cleaning_duration': '25 - 40 min',
      'time_slots': ['09:00', '13:00'],
      'lat': -19.9333,
      'lng': -43.9711,
      'active': true,
      'services': <Map<String, dynamic>>[],
    },
    {
      'id': '33333333-3333-4333-8333-333333333333',
      'trade_name': 'Posto Petrobras - Parada Certa',
      'address': 'Anel Rodoviário, Km 12 - Belo Horizonte/MG',
      'distance': 8.2,
      'price_cents': 2000,
      'operating_hours': '06:00 - 22:00',
      'max_shower_minutes': 25,
      'cleaning_duration': '25 - 40 min',
      'time_slots': ['10:00', '15:00'],
      'lat': -19.8967,
      'lng': -43.9482,
      'active': false,
      'services': <Map<String, dynamic>>[],
    },
    {
      'id': '44444444-4444-4444-8444-444444444444',
      'trade_name': 'Posto Sete Lagoas Sul',
      'address': 'BR-040 Km 470 - Sete Lagoas/MG',
      'distance': 59.0,
      'price_cents': 1400,
      'operating_hours': '24 Horas',
      'max_shower_minutes': 25,
      'cleaning_duration': '25 - 40 min',
      'time_slots': ['08:00', '12:00'],
      'lat': -19.4658,
      'lng': -44.2467,
      'active': true,
      'services': <Map<String, dynamic>>[],
    },
  ];

  final users = <String, Map<String, dynamic>>{
    'operador@teste.com': {
      'user_id': 'u-op',
      'name': 'Operador Teste',
      'email': 'operador@teste.com',
      'role': 'PARTNER_OPERATOR',
      'station_id': '11111111-1111-4111-8111-111111111111',
      'station_name': 'Posto Graal - BR 381',
      'balance_cents': 0,
      'token': 'jwt-operador',
    },
    'gerente@teste.com': {
      'user_id': 'u-mgr',
      'name': 'Gerente Teste',
      'email': 'gerente@teste.com',
      'role': 'PARTNER_MANAGER',
      'station_id': '11111111-1111-4111-8111-111111111111',
      'station_name': 'Posto Graal - BR 381',
      'balance_cents': 0,
      'token': 'jwt-gerente',
    },
    'admin@teste.com': {
      'user_id': 'u-adm',
      'name': 'Admin Teste',
      'email': 'admin@teste.com',
      'role': 'SUPER_ADMIN',
      'balance_cents': 0,
      'token': 'jwt-admin',
    },
  };

  final vouchers = <Map<String, dynamic>>[];
  final transactions = <Map<String, dynamic>>[];
  Map<String, dynamic>? activeDriver;

  final stationRequests = <Uri>[];
  final voucherGetRequests = <Uri>[];
  final postedVoucherBodies = <Map<String, dynamic>>[];

  late final _RecordedMockBackend backend;

  final client = MockClient((request) async {
    if (backend.simulateOffline) {
      throw const SocketException('Simulated offline network');
    }

    final path = request.url.path;

    if (path.endsWith('/health')) {
      return http.Response(jsonEncode({'status': 'ok'}), 200);
    }

    if (path.endsWith('/auth/register')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final email = body['email'].toString();
      final user = <String, dynamic>{
        'user_id': 'u-drv-1',
        'name': body['name'].toString(),
        'email': email,
        'role': 'DRIVER',
        'balance_cents': 15000,
        'token': 'jwt-driver-1',
      };
      users[email] = user;
      activeDriver = user;
      transactions.add({
        'id': 'tx-welcome',
        'amount_cents': 15000,
        'type': 'DEPOSIT_PIX',
        'reference_id': 'BONUS_BOAS_VINDAS',
        'created_at': DateTime.now().toIso8601String(),
      });
      return http.Response(jsonEncode(user), 201);
    }

    if (path.endsWith('/auth/login')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final email = body['email'].toString();
      final user = users[email];
      if (user == null || body['password'] != '123456') {
        return http.Response(jsonEncode({'error': 'invalid credentials'}), 401);
      }
      if (user['role'] == 'DRIVER') {
        activeDriver = user;
      }
      return http.Response(jsonEncode(user), 200);
    }

    if (path.endsWith('/auth/me')) {
      final auth = request.headers['Authorization'] ?? '';
      final match = users.values.where((u) => 'Bearer ${u['token']}' == auth);
      if (match.isEmpty) {
        return http.Response(jsonEncode({'error': 'unauthorized'}), 401);
      }
      return http.Response(jsonEncode(match.first), 200);
    }

    if (path.endsWith('/stations')) {
      stationRequests.add(request.url);
      final auth = request.headers['Authorization'] ?? '';
      if (auth.contains('jwt-operador') || auth.contains('jwt-gerente')) {
        return http.Response(jsonEncode([stations.first]), 200);
      }

      final params = request.url.queryParameters;
      final double? lat = double.tryParse(params['lat'] ?? '');
      final double? lng = double.tryParse(params['lng'] ?? '');
      final double? radiusKm = double.tryParse(params['radius_km'] ?? '');
      final String q = (params['q'] ?? '').trim().toLowerCase();
      final String active = (params['active'] ?? '').trim().toLowerCase();
      final int limit = int.tryParse(params['limit'] ?? '') ?? 20;

      var result = stations.map((s) {
        final copy = Map<String, dynamic>.from(s);
        if (lat != null && lng != null) {
          final km = distanceKmBetween(
            lat,
            lng,
            (s['lat'] as num).toDouble(),
            (s['lng'] as num).toDouble(),
          );
          copy['distance'] = (km * 10).roundToDouble() / 10.0;
        }
        return copy;
      }).where((s) {
        if (active == 'true' && s['active'] != true) return false;
        if (lat != null &&
            lng != null &&
            radiusKm != null &&
            radiusKm > 0 &&
            (s['distance'] as num).toDouble() > radiusKm) {
          return false;
        }
        if (q.isNotEmpty) {
          final name = s['trade_name'].toString().toLowerCase();
          final addr = s['address'].toString().toLowerCase();
          if (!name.contains(q) && !addr.contains(q)) return false;
        }
        return true;
      }).toList();

      if (lat != null && lng != null) {
        result.sort(
          (a, b) => (a['distance'] as num).compareTo(b['distance'] as num),
        );
      }
      if (result.length > limit) {
        result = result.sublist(0, limit);
      }
      return http.Response(jsonEncode(result), 200);
    }

    if (path.endsWith('/wallet/deposit')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final amount = (body['amount_cents'] as num).toInt();
      if (activeDriver != null) {
        activeDriver!['balance_cents'] =
            (activeDriver!['balance_cents'] as int) + amount;
      }
      transactions.insert(0, {
        'id': 'tx-${transactions.length + 1}',
        'amount_cents': amount,
        'type': 'DEPOSIT_PIX',
        'reference_id': 'PIX_APP_RECARGA',
        'created_at': DateTime.now().toIso8601String(),
      });
      return http.Response(
        jsonEncode({'balance_cents': activeDriver?['balance_cents'] ?? amount}),
        200,
      );
    }

    if (path.endsWith('/drivers/transactions')) {
      return http.Response(jsonEncode(transactions), 200);
    }

    if (path.endsWith('/vouchers') && request.method == 'GET') {
      voucherGetRequests.add(request.url);
      final status = (request.url.queryParameters['status'] ?? '').toUpperCase();
      final q = (request.url.queryParameters['q'] ?? '').trim().toLowerCase();
      final filtered = vouchers.where((v) {
        if (status.isNotEmpty && v['status'].toString().toUpperCase() != status) {
          return false;
        }
        if (q.isNotEmpty) {
          final code = v['text_code'].toString().toLowerCase();
          final stName =
              (v['station'] as Map<String, dynamic>)['trade_name']
                  .toString()
                  .toLowerCase();
          if (!code.contains(q) && !stName.contains(q)) return false;
        }
        return true;
      }).toList();
      return http.Response(jsonEncode(filtered), 200);
    }

    if (path.endsWith('/vouchers') && request.method == 'POST') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      postedVoucherBodies.add(body);

      final clientVoucherId = (body['client_voucher_id'] ?? '').toString();
      if (clientVoucherId.isNotEmpty) {
        final dup = vouchers.where((v) => v['id'] == clientVoucherId);
        if (dup.isNotEmpty) {
          return http.Response(jsonEncode(dup.first), 200);
        }
      }

      final stationId = (body['station_id'] ?? '').toString();
      final st = stations.firstWhere(
        (s) => s['id'] == stationId,
        orElse: () => stations.first,
      );
      final priceCents = (st['price_cents'] as num).toInt();
      final textCode = (body['text_code'] ?? '749281').toString();
      final vid =
          clientVoucherId.isNotEmpty ? clientVoucherId : 'v-${vouchers.length + 1}';

      final voucher = {
        'id': vid,
        'station_id': st['id'],
        'station': st,
        'text_code': textCode,
        'qr_code_data': 'ISHOWER:V1:$vid:$textCode',
        'status': 'PENDING',
        'total_amount_cents': priceCents,
        'scheduled_time': body['scheduled_time'] ?? 'Entrada Imediata',
        'generated_at': DateTime.now().toIso8601String(),
        'items': <Map<String, dynamic>>[],
      };
      if ((body['payment_method'] ?? 'wallet') == 'wallet' &&
          activeDriver != null) {
        activeDriver!['balance_cents'] =
            (activeDriver!['balance_cents'] as int) - priceCents;
      }
      vouchers.insert(0, voucher);
      return http.Response(jsonEncode(voucher), 201);
    }

    return http.Response(jsonEncode({'error': 'not found'}), 404);
  });

  backend = _RecordedMockBackend(
    client: client,
    stationRequests: stationRequests,
    voucherGetRequests: voucherGetRequests,
    postedVoucherBodies: postedVoucherBodies,
  );
  return backend;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocationService.testPositionProvider = () async => null;
    ApiService.isUsingOfflineCacheNotifier.value = false;
    ApiService.lastSyncAtNotifier.value = null;
    OrderService().lastSyncErrorNotifier.value = null;
  });

  tearDown(() {
    LocationService.resetTestOverrides();
    MapLauncher.testUrlLauncher = null;
    ApiService.resetHttpClient();
    ApiService.backendStatusNotifier.value = BackendConnectionStatus.online;
    ApiService.wakingSecondsNotifier.value = 0;
    ApiService.isUsingOfflineCacheNotifier.value = false;
    OrderService().clearLocalOrders();
    AuthService().logout();
  });

  testWidgets(
    'No demo shortcuts, waking backend alert, driver signup, PIX test-phase alert, checkout and logout',
    (WidgetTester tester) async {
      final mock = _createMockBackend();
      ApiService.setHttpClient(mock.client);
      AppTheme.themeModeNotifier.value = ThemeMode.dark;

      await tester.pumpWidget(const IShowerApp());
      await tester.pumpAndSettle();

      // Demo quick login shortcuts must NOT exist
      expect(find.textContaining('Acesso rápido para demonstração'), findsNothing);
      expect(find.text('Operador Graal'), findsNothing);
      expect(find.text('Gerente Graal'), findsNothing);
      expect(find.text('Admin Geral'), findsNothing);

      // Waking backend banner appears when backend is hibernating
      ApiService.wakingSecondsNotifier.value = 8;
      ApiService.backendStatusNotifier.value = BackendConnectionStatus.waking;
      await tester.pump();
      expect(find.textContaining('Back-end inativo — iniciando servidor'), findsOneWidget);

      ApiService.backendStatusNotifier.value = BackendConnectionStatus.online;
      await tester.pump();
      expect(find.textContaining('Back-end inativo — iniciando servidor'), findsNothing);

      // Sign up as a new Driver right away
      await tester.tap(find.text('Criar Conta'));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byKey(const Key('auth_name_field')), 'João Motorista');
      await tester.enterText(
          find.byKey(const Key('auth_email_field')), 'joao.teste@ishower.com');
      await tester.enterText(
          find.byKey(const Key('auth_password_field')), '123456');
      await tester.tap(find.text('Criar Conta e Entrar'));
      await tester.pumpAndSettle();

      // Immediate access to Driver HomeView with 5 tabs
      expect(find.text('Chuveiros Próximos'), findsOneWidget);
      expect(find.text('Chuveiros'), findsOneWidget);
      expect(find.text('Mapa'), findsOneWidget);
      expect(find.text('Horários'), findsOneWidget);
      expect(find.text('QR Code'), findsOneWidget);
      expect(find.text('Carteira'), findsOneWidget);

      // Without GPS permission, missing-location alert MUST appear
      expect(find.textContaining('Permissão de localização não concedida'), findsOneWidget);
      expect(find.text('Ativar GPS'), findsOneWidget);

      // Theme toggle works cleanly
      await tester.tap(find.byIcon(Icons.light_mode_outlined));
      await tester.pumpAndSettle();
      expect(AppTheme.themeModeNotifier.value, ThemeMode.light);
      await tester.tap(find.byIcon(Icons.dark_mode_outlined));
      await tester.pumpAndSettle();
      expect(AppTheme.themeModeNotifier.value, ThemeMode.dark);

      // Wallet PIX mockup has test-phase alert and credits balance
      await tester.tap(find.byIcon(Icons.account_balance_wallet_outlined));
      await tester.pumpAndSettle();
      expect(find.textContaining('validada'), findsWidgets);
      await tester.tap(find.text('+ R\$ 50'));
      await tester.pumpAndSettle();
      expect(AuthService().currentSession?.balance, greaterThanOrEqualTo(200.0));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Tap station card -> open details sheet -> launch native Maps route
      final launchedUris = <Uri>[];
      MapLauncher.testUrlLauncher = (uri) async {
        launchedUris.add(uri);
        return true;
      };

      await tester.tap(find.byIcon(Icons.shower_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Posto Graal - BR 381').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Abrir no Mapa / Traçar Rota'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir no Mapa / Traçar Rota'));
      await tester.pumpAndSettle();
      expect(launchedUris, hasLength(1));
      expect(launchedUris.first.toString(), contains('-19.9554'));

      // Checkout from sheet -> verify test-phase payment alert -> QR code sheet + maps link
      await tester.tap(find.text('Reservar').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('validados em fase de testes'), findsOneWidget);
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -350));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Confirmar e Gerar Código'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar e Gerar Código'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pagamento validado em fase de testes'), findsWidgets);

      await tester.ensureVisible(find.text('Como chegar ao posto (Mapas)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Como chegar ao posto (Mapas)'));
      await tester.pumpAndSettle();
      expect(launchedUris, hasLength(2));

      await tester.ensureVisible(find.text('Fechar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Logout returns cleanly to AuthView
      await tester.tap(find.byIcon(Icons.logout_outlined));
      await tester.pumpAndSettle();
      expect(AuthService().currentSession, isNull);
      expect(find.text('Entrar'), findsWidgets);
    },
  );

  testWidgets(
    'GPS proximity sorting, server-side radius/search filters, and offline-first cache + reconnect sync',
    (WidgetTester tester) async {
      // Position user directly in Contagem right next to Posto Ipiranga Rota 26
      LocationService.testPositionProvider =
          () async => _fakePosition(-19.9333, -43.9711);

      final mock = _createMockBackend();
      ApiService.setHttpClient(mock.client);
      AppTheme.themeModeNotifier.value = ThemeMode.dark;

      await tester.pumpWidget(const IShowerApp());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Criar Conta'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('auth_name_field')), 'Carlos Estrada');
      await tester.enterText(
          find.byKey(const Key('auth_email_field')), 'carlos.gps@ishower.com');
      await tester.enterText(
          find.byKey(const Key('auth_password_field')), '123456');
      await tester.tap(find.text('Criar Conta e Entrar'));
      await tester.pumpAndSettle();

      // Active GPS banner must stay hidden when location access is granted
      expect(find.textContaining('Localização GPS ativa'), findsNothing);
      expect(find.text('Ativar GPS'), findsNothing);

      // Top-right refresh button triggers a fresh location + station query
      final reqCountBeforeRefresh = mock.stationRequests.length;
      await tester.tap(find.byTooltip('Atualizar localização e postos'));
      await tester.pumpAndSettle();
      expect(mock.stationRequests.length, greaterThan(reqCountBeforeRefresh));

      // Verify GPS request sent lat, lng, radius_km=50, limit=20 to backend
      final gpsRequest = mock.stationRequests.lastWhere(
        (u) => u.queryParameters.containsKey('lat'),
      );
      expect(gpsRequest.queryParameters['lat'], isNotNull);
      expect(gpsRequest.queryParameters['lng'], isNotNull);
      expect(gpsRequest.queryParameters['radius_km'], '50.0');
      expect(gpsRequest.queryParameters['limit'], '20');

      // 3 nearby stations within 50 km should load, excluding Sete Lagoas (59 km)
      expect(find.text('Posto Ipiranga Rota 26'), findsOneWidget);
      expect(find.text('Posto Graal - BR 381'), findsOneWidget);
      expect(find.text('Posto Sete Lagoas Sul'), findsNothing);

      // Tap "Todos km" to unbind radius while keeping server GPS sorting
      await tester.tap(find.text('Todos km'));
      await tester.pumpAndSettle();
      final unboundedReq = mock.stationRequests.last;
      expect(unboundedReq.queryParameters.containsKey('radius_km'), isFalse);
      expect(unboundedReq.queryParameters['lat'], isNotNull);
      await tester.drag(find.byType(GridView), const Offset(0, -250));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sete Lagoas'), findsOneWidget);

      // Debounced server-side search
      await tester.enterText(
        find.widgetWithText(TextField, 'Buscar posto, rodovia, cidade ou serviço...'),
        'Betim',
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(mock.stationRequests.last.queryParameters['q'], 'Betim');
      expect(find.text('Posto Graal - BR 381'), findsOneWidget);
      expect(find.text('Posto Ipiranga Rota 26'), findsNothing);

      // Clear search to repopulate full station cache before going offline
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      // Go OFFLINE: stations remain usable via persisted cache + local GPS sorting
      mock.simulateOffline = true;
      await tester.tap(find.text('Até 15 km'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Modo offline ativo'), findsOneWidget);
      expect(find.text('Posto Ipiranga Rota 26'), findsOneWidget);
      expect(find.text('Posto Sete Lagoas Sul'), findsNothing);

      // Book a shower completely offline -> enters pending sync queue
      await tester.ensureVisible(find.text('Reservar').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reservar').first);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -350));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Confirmar e Gerar Código'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar e Gerar Código'));
      await tester.pumpAndSettle();

      expect(find.textContaining('OFFLINE (AGUARDANDO SYNC)'), findsOneWidget);
      expect(OrderService().pendingSyncCount, 1);

      await tester.ensureVisible(find.text('Fechar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Verify OrdersView shows pending badge offline
      await tester.tap(find.byIcon(Icons.qr_code_outlined));
      await tester.pumpAndSettle();
      expect(find.text('AGUARDANDO SYNC'), findsOneWidget);

      // Regain internet connection and sync pending offline voucher to server
      mock.simulateOffline = false;
      await tester.ensureVisible(find.text('Sincronizar').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sincronizar').last);
      await tester.pumpAndSettle();

      expect(OrderService().pendingSyncCount, 0);
      expect(find.text('AGUARDANDO SYNC'), findsNothing);
      expect(mock.postedVoucherBodies, hasLength(1));
      expect(mock.postedVoucherBodies.first['client_voucher_id'], isNotEmpty);
      expect(mock.postedVoucherBodies.first['text_code'], hasLength(6));
    },
  );

  testWidgets(
    'Role-based access via real credential login: Operador, Gerente, Admin',
    (WidgetTester tester) async {
      final mock = _createMockBackend();
      ApiService.setHttpClient(mock.client);
      AppTheme.themeModeNotifier.value = ThemeMode.dark;

      await tester.pumpWidget(const IShowerApp());
      await tester.pumpAndSettle();

      // 1. Operador login
      await tester.enterText(
          find.byKey(const Key('auth_email_field')), 'operador@teste.com');
      await tester.enterText(
          find.byKey(const Key('auth_password_field')), '123456');
      await tester.tap(find.text('Entrar').last);
      await tester.pumpAndSettle();

      expect(find.text('Leitor QR'), findsOneWidget);
      expect(find.text('Reservas'), findsOneWidget);
      expect(find.text('Postos Admin'), findsNothing);

      // Logout -> Gerente login
      await tester.tap(find.byIcon(Icons.logout_outlined));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byKey(const Key('auth_email_field')), 'gerente@teste.com');
      await tester.enterText(
          find.byKey(const Key('auth_password_field')), '123456');
      await tester.tap(find.text('Entrar').last);
      await tester.pumpAndSettle();

      expect(find.text('Postos Admin'), findsOneWidget);
      await tester.tap(find.text('Postos Admin'));
      await tester.pumpAndSettle();
      expect(find.text('Posto Graal - BR 381'), findsOneWidget);
      expect(find.text('Posto Ipiranga Rota 26'), findsNothing);

      // Logout -> Admin login
      await tester.tap(find.byIcon(Icons.logout_outlined));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byKey(const Key('auth_email_field')), 'admin@teste.com');
      await tester.enterText(
          find.byKey(const Key('auth_password_field')), '123456');
      await tester.tap(find.text('Entrar').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Postos Admin'));
      await tester.pumpAndSettle();
      expect(find.text('Posto Graal - BR 381'), findsOneWidget);
      expect(find.text('Posto Ipiranga Rota 26'), findsOneWidget);
    },
  );

  test('MapLauncher builds Android geo, iOS Apple Maps, and Web/fallback URIs', () {
    final androidUris = MapLauncher.buildMapUris(
      name: 'Posto Graal',
      address: 'BR-381 Km 45',
      lat: -19.9554,
      lng: -44.0445,
      platformOverride: TargetPlatform.android,
      isWebOverride: false,
    );
    expect(androidUris.first.scheme, 'geo');
    expect(androidUris.first.path, '-19.9554,-44.0445');
    expect(androidUris.last.host, 'www.google.com');

    final iosUris = MapLauncher.buildMapUris(
      name: 'Posto Graal',
      address: 'BR-381 Km 45',
      lat: -19.9554,
      lng: -44.0445,
      platformOverride: TargetPlatform.iOS,
      isWebOverride: false,
    );
    expect(iosUris.first.host, 'maps.apple.com');
    expect(iosUris.last.host, 'www.google.com');

    final webUris = MapLauncher.buildMapUris(
      name: 'Posto Sem Coord',
      address: 'Av. Amazonas, 4500',
      lat: 0,
      lng: 0,
      isWebOverride: true,
    );
    expect(webUris.single.host, 'www.google.com');
    expect(webUris.single.queryParameters['destination'], contains('Av. Amazonas'));
  });
}
