import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ishower/core/theme/app_theme.dart';
import 'package:ishower/core/utils/map_launcher.dart';
import 'package:ishower/features/auth/services/auth_service.dart';
import 'package:ishower/features/orders/services/order_service.dart';
import 'package:ishower/features/stations/services/api_service.dart';
import 'package:ishower/main.dart';

MockClient _createMockBackendClient() {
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

  return MockClient((request) async {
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
      final auth = request.headers['Authorization'] ?? '';
      if (auth.contains('jwt-operador') || auth.contains('jwt-gerente')) {
        return http.Response(jsonEncode([stations.first]), 200);
      }
      return http.Response(jsonEncode(stations), 200);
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
      return http.Response(jsonEncode(vouchers), 200);
    }

    if (path.endsWith('/vouchers') && request.method == 'POST') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final st = stations.first;
      final voucher = {
        'id': 'v-${vouchers.length + 1}',
        'station_id': st['id'],
        'station': st,
        'text_code': '749281',
        'qr_code_data': 'ISHOWER:V1:v-1:749281',
        'status': 'PENDING',
        'total_amount_cents': 1500,
        'scheduled_time': body['scheduled_time'] ?? 'Entrada Imediata',
        'generated_at': DateTime.now().toIso8601String(),
        'items': <Map<String, dynamic>>[],
      };
      if ((body['payment_method'] ?? 'wallet') == 'wallet' && activeDriver != null) {
        activeDriver!['balance_cents'] =
            (activeDriver!['balance_cents'] as int) - 1500;
      }
      vouchers.insert(0, voucher);
      return http.Response(jsonEncode(voucher), 201);
    }

    return http.Response(jsonEncode({'error': 'not found'}), 404);
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    MapLauncher.testUrlLauncher = null;
    ApiService.resetHttpClient();
    ApiService.backendStatusNotifier.value = BackendConnectionStatus.online;
    ApiService.wakingSecondsNotifier.value = 0;
    OrderService().clearLocalOrders();
    AuthService().logout();
  });

  testWidgets(
    'No demo shortcuts, waking backend alert, driver signup, PIX test-phase alert, checkout and logout',
    (WidgetTester tester) async {
      ApiService.setHttpClient(_createMockBackendClient());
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
      // Dismiss SnackBar before navigating to Checkout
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

      // Dismiss purchase SnackBar before tapping AppBar icons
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
    'Role-based access via real credential login: Operador, Gerente, Admin',
    (WidgetTester tester) async {
      ApiService.setHttpClient(_createMockBackendClient());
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
