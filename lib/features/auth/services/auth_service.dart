import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../stations/services/api_service.dart';
import '../../wallet/models/wallet_transaction.dart';
import '../models/user_session.dart';

class AuthService {
  static const String _prefSessionKey = 'ishower_mobile_session_v1';
  static String _txCacheKey(String userId) => 'ishower_cached_txs_v1_$userId';
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;

  AuthService._internal();

  final ValueNotifier<UserSession?> sessionNotifier =
      ValueNotifier<UserSession?>(null);
  final ValueNotifier<int> walletVersion = ValueNotifier<int>(0);

  UserSession? get currentSession => sessionNotifier.value;

  Future<void> _persistSession(UserSession? session) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (session == null) {
        await prefs.remove(_prefSessionKey);
      } else {
        await prefs.setString(_prefSessionKey, jsonEncode(session.toJson()));
      }
    } catch (_) {
      // Ignore in headless widget tests
    }
  }

  Future<void> restoreSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefSessionKey);
      if (raw == null || raw.isEmpty) return;
      final parsed = jsonDecode(raw) as Map<String, dynamic>;
      final restored = UserSession.fromJson(parsed);
      if (restored.email.isEmpty ||
          restored.token.isEmpty ||
          restored.token.startsWith('local-') ||
          restored.token.startsWith('offline-')) {
        await prefs.remove(_prefSessionKey);
        return;
      }
      sessionNotifier.value = restored;
      unawaited(refreshSession());
    } catch (_) {
      // Ignore invalid/unavailable storage
    }
  }

  Future<void> refreshSession({bool notifyWallet = false}) async {
    final current = sessionNotifier.value;
    if (current == null || current.token.isEmpty) {
      return;
    }

    final snapshotToken = current.token;
    final snapshotUserId = current.userId;

    try {
      final response = await ApiService.sendRequest(
        (client) => client.get(
          Uri.parse('${ApiService.baseUrl}/auth/me'),
          headers: {'Authorization': 'Bearer $snapshotToken'},
        ),
      );

      final latest = sessionNotifier.value;
      if (latest == null ||
          latest.token != snapshotToken ||
          latest.userId != snapshotUserId) {
        return;
      }

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        data['token'] = snapshotToken;
        final refreshed = UserSession.fromJson(data);
        sessionNotifier.value = refreshed;
        if (notifyWallet) {
          walletVersion.value++;
        }
        await _persistSession(refreshed);
      } else if (response.statusCode == 401) {
        logout();
      }
    } catch (_) {
      // Keep current session in memory if backend is still waking up
    }
  }

  Future<UserSession> login({
    required String identifier,
    required String password,
  }) async {
    final cleanId = identifier.trim().toLowerCase();
    final cleanPass = password.trim();
    if (cleanId.isEmpty || cleanPass.isEmpty) {
      throw Exception('Informe o e-mail/usuário e a senha.');
    }

    http.Response response;
    try {
      response = await ApiService.sendRequest(
        (client) => client.post(
          Uri.parse('${ApiService.baseUrl}/auth/login'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'email': cleanId, 'password': cleanPass}),
        ),
      );
    } catch (_) {
      throw Exception(
        'Não foi possível conectar ao back-end. Se ele estava inativo, aguarde alguns segundos e tente novamente.',
      );
    }

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final session = UserSession.fromJson(data);
      sessionNotifier.value = session;
      await _persistSession(session);
      return session;
    } else if (response.statusCode == 401) {
      throw Exception('E-mail ou senha inválidos.');
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    throw Exception((body['error'] ?? 'Falha ao entrar.').toString());
  }

  Future<UserSession> register({
    required String name,
    required String email,
    required String password,
    String? cpf,
  }) async {
    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();
    final cleanPass = password.trim();

    if (cleanName.isEmpty || cleanEmail.isEmpty || cleanPass.isEmpty) {
      throw Exception('Preencha nome, e-mail e senha.');
    }
    final atIdx = cleanEmail.indexOf('@');
    if (atIdx <= 0 || !cleanEmail.substring(atIdx + 1).contains('.')) {
      throw Exception('Informe um e-mail válido.');
    }
    if (cleanPass.length < 6) {
      throw Exception('A senha deve ter pelo menos 6 caracteres.');
    }

    http.Response response;
    try {
      response = await ApiService.sendRequest(
        (client) => client.post(
          Uri.parse('${ApiService.baseUrl}/auth/register'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'name': cleanName,
            'email': cleanEmail,
            'password': cleanPass,
            if (cpf != null && cpf.trim().isNotEmpty) 'cpf': cpf.trim(),
          }),
        ),
      );
    } catch (_) {
      throw Exception(
        'Não foi possível conectar ao back-end para criar sua conta. Aguarde alguns segundos e tente novamente.',
      );
    }

    if (response.statusCode == 201 || response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final session = UserSession.fromJson(data);
      sessionNotifier.value = session;
      await _persistSession(session);
      return session;
    } else if (response.statusCode == 409) {
      throw Exception('Este e-mail ou CPF já está cadastrado.');
    } else if (response.statusCode == 400) {
      throw Exception(
        'Dados inválidos. Informe nome, e-mail válido e senha com no mínimo 6 caracteres.',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    throw Exception((body['error'] ?? 'Falha ao criar conta.').toString());
  }

  Future<double> depositMockPix(double amount) async {
    final current = sessionNotifier.value;
    if (current == null || current.token.isEmpty) {
      throw Exception('Sessão não encontrada. Faça login novamente.');
    }
    final amountCents = (amount * 100).round();
    if (amountCents <= 0) {
      throw Exception('Valor de recarga inválido.');
    }

    http.Response response;
    try {
      final key = 'pix_${DateTime.now().microsecondsSinceEpoch}';
      response = await ApiService.sendRequest(
        (client) => client.post(
          Uri.parse('${ApiService.baseUrl}/wallet/deposit'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${current.token}',
            'Idempotency-Key': key,
          },
          body: jsonEncode({
            'amount_cents': amountCents,
            'gateway_reference': 'PIX_APP_RECARGA',
          }),
        ),
      );
    } catch (_) {
      throw Exception(
        'Não foi possível conectar ao servidor para processar a recarga PIX. Tente novamente.',
      );
    }

    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final newBalanceCents = (body['balance_cents'] as num?)?.toInt();
      if (newBalanceCents != null) {
        current.balance = newBalanceCents / 100.0;
      } else {
        current.balance += amount;
      }
      walletVersion.value++;
      await _persistSession(current);
      return current.balance;
    } else if (response.statusCode == 401) {
      logout();
      throw Exception('Sua sessão expirou. Entre novamente.');
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    throw Exception((body['error'] ?? 'Falha ao registrar recarga PIX.').toString());
  }

  Future<void> adjustLocalBalance(double deltaReais) async {
    final current = sessionNotifier.value;
    if (current == null) return;
    current.balance = (current.balance + deltaReais).clamp(0.0, 9999999.0);
    walletVersion.value++;
    await _persistSession(current);
  }

  Future<void> recordLocalTransaction(WalletTransaction tx) async {
    final current = sessionNotifier.value;
    if (current == null || current.userId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = await _loadCachedTransactions(current.userId);
      final updated = [tx, ...existing.where((t) => t.id != tx.id)];
      await prefs.setString(
        _txCacheKey(current.userId),
        jsonEncode(updated.map((t) => t.toJson()).toList()),
      );
      walletVersion.value++;
    } catch (_) {
      // Ignore in test environments without storage
    }
  }

  Future<List<WalletTransaction>> _loadCachedTransactions(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_txCacheKey(userId));
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(WalletTransaction.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveCachedTransactions(
    String userId,
    List<WalletTransaction> txs,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _txCacheKey(userId),
        jsonEncode(txs.map((t) => t.toJson()).toList()),
      );
    } catch (_) {
      // Ignore cache persistence errors
    }
  }

  Future<List<WalletTransaction>> fetchTransactions() async {
    final current = sessionNotifier.value;
    if (current == null || current.token.isEmpty) {
      return [];
    }

    http.Response? response;
    try {
      response = await ApiService.sendRequest(
        (client) => client.get(
          Uri.parse('${ApiService.baseUrl}/drivers/transactions'),
          headers: {'Authorization': 'Bearer ${current.token}'},
        ),
      );
    } catch (_) {
      response = null;
    }

    if (response != null && response.statusCode == 200) {
      final List<dynamic> data = jsonDecode(response.body);
      final txs = data
          .whereType<Map<String, dynamic>>()
          .map(WalletTransaction.fromJson)
          .toList();
      await _saveCachedTransactions(current.userId, txs);
      ApiService.isUsingOfflineCacheNotifier.value = false;
      return txs;
    } else if (response != null && response.statusCode == 401) {
      logout();
      throw Exception('Sua sessão expirou. Entre novamente.');
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(_txCacheKey(current.userId))) {
        ApiService.isUsingOfflineCacheNotifier.value = true;
        return await _loadCachedTransactions(current.userId);
      }
    } catch (_) {}

    throw Exception('Não foi possível carregar o extrato no momento.');
  }

  void logout() {
    sessionNotifier.value = null;
    _persistSession(null);
  }
}
