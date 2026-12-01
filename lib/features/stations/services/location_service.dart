import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum LocationPermissionState {
  checking,
  granted,
  cachedOnly,
  serviceDisabled,
  denied,
  deniedForever,
  unavailable,
}

class UserLocationSnapshot {
  final double? lat;
  final double? lng;
  final bool fromCache;
  final LocationPermissionState state;
  final String statusMessage;

  const UserLocationSnapshot({
    this.lat,
    this.lng,
    this.fromCache = false,
    required this.state,
    required this.statusMessage,
  });

  bool get hasCoordinates => lat != null && lng != null;
}

/// Computes the great-circle distance in kilometers between two coordinates.
double distanceKmBetween(double lat1, double lng1, double lat2, double lng2) {
  const double earthRadiusKm = 6371.0;
  final double dLat = (lat2 - lat1) * math.pi / 180.0;
  final double dLng = (lng2 - lng1) * math.pi / 180.0;
  final double rad1 = lat1 * math.pi / 180.0;
  final double rad2 = lat2 * math.pi / 180.0;

  final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rad1) * math.cos(rad2) * math.sin(dLng / 2) * math.sin(dLng / 2);
  final double c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusKm * c;
}

/// Formats distance in kilometers into a concise user-facing Portuguese label.
String formatDistanceLabel(double? distanceKm) {
  if (distanceKm == null || distanceKm.isNaN || distanceKm.isInfinite) {
    return 'Distância indisponível';
  }
  if (distanceKm < 1.0) {
    final int meters = math.max(10, (distanceKm * 1000).round());
    return '$meters m';
  }
  if (distanceKm < 10.0) {
    return '${distanceKm.toStringAsFixed(1)} km';
  }
  return '${distanceKm.round()} km';
}

class LocationService {
  static const String _lastLatKey = 'ishower_last_lat_v1';
  static const String _lastLngKey = 'ishower_last_lng_v1';

  /// Optional test hook to avoid calling native platform channels in widget tests.
  @visibleForTesting
  static Future<Position?> Function()? testPositionProvider;

  @visibleForTesting
  static LocationPermissionState? testPermissionState;

  @visibleForTesting
  static void resetTestOverrides() {
    testPositionProvider = null;
    testPermissionState = null;
  }

  static Future<({double? lat, double? lng})> loadCachedCoordinates() async {
    final prefs = await SharedPreferences.getInstance();
    final double? lat = prefs.getDouble(_lastLatKey);
    final double? lng = prefs.getDouble(_lastLngKey);
    if (lat == null || lng == null) {
      return (lat: null, lng: null);
    }
    return (lat: lat, lng: lng);
  }

  static Future<void> _saveCoordinates(double lat, double lng) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_lastLatKey, lat);
    await prefs.setDouble(_lastLngKey, lng);
  }

  Future<UserLocationSnapshot> getActiveLocation({
    bool requestPermission = true,
  }) async {
    final cached = await loadCachedCoordinates();

    if (testPositionProvider != null) {
      try {
        final pos = await testPositionProvider!();
        if (pos != null) {
          await _saveCoordinates(pos.latitude, pos.longitude);
          return UserLocationSnapshot(
            lat: pos.latitude,
            lng: pos.longitude,
            fromCache: false,
            state: LocationPermissionState.granted,
            statusMessage: 'Localização GPS ativa',
          );
        }
      } catch (_) {}

      final state = testPermissionState ??
          (cached.lat != null
              ? LocationPermissionState.cachedOnly
              : LocationPermissionState.denied);
      return UserLocationSnapshot(
        lat: cached.lat,
        lng: cached.lng,
        fromCache: cached.lat != null,
        state: state,
        statusMessage: cached.lat != null
            ? 'Usando última localização salva'
            : 'Permissão de localização não concedida',
      );
    }

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return UserLocationSnapshot(
          lat: cached.lat,
          lng: cached.lng,
          fromCache: cached.lat != null,
          state: LocationPermissionState.serviceDisabled,
          statusMessage: cached.lat != null
              ? 'GPS desligado • usando última posição salva'
              : 'GPS do aparelho desligado',
        );
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied && requestPermission) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied) {
        return UserLocationSnapshot(
          lat: cached.lat,
          lng: cached.lng,
          fromCache: cached.lat != null,
          state: LocationPermissionState.denied,
          statusMessage: cached.lat != null
              ? 'GPS sem permissão • usando última posição'
              : 'Ative o GPS para ordenar por proximidade',
        );
      }

      if (permission == LocationPermission.deniedForever) {
        return UserLocationSnapshot(
          lat: cached.lat,
          lng: cached.lng,
          fromCache: cached.lat != null,
          state: LocationPermissionState.deniedForever,
          statusMessage: 'Permissão de localização bloqueada nos ajustes',
        );
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 10),
          ),
        );
      } catch (_) {
        pos = await Geolocator.getLastKnownPosition();
      }

      if (pos != null) {
        await _saveCoordinates(pos.latitude, pos.longitude);
        return UserLocationSnapshot(
          lat: pos.latitude,
          lng: pos.longitude,
          fromCache: false,
          state: LocationPermissionState.granted,
          statusMessage: 'Localização GPS ativa',
        );
      }
    } catch (_) {
      // Platform channel or timeout fallback below.
    }

    if (cached.lat != null && cached.lng != null) {
      return UserLocationSnapshot(
        lat: cached.lat,
        lng: cached.lng,
        fromCache: true,
        state: LocationPermissionState.cachedOnly,
        statusMessage: 'Usando última localização salva (modo offline)',
      );
    }

    return const UserLocationSnapshot(
      state: LocationPermissionState.unavailable,
      statusMessage: 'Não foi possível obter sua localização agora',
    );
  }

  Future<void> openSettingsForPermission(LocationPermissionState state) async {
    if (testPositionProvider != null) return;
    if (state == LocationPermissionState.serviceDisabled) {
      await Geolocator.openLocationSettings();
      return;
    }
    await Geolocator.openAppSettings();
  }
}
