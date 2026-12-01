import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/app_colors.dart';

typedef ExternalUrlLauncher = Future<bool> Function(Uri uri);

/// Resolves and launches the device's native maps/GPS app directly to a station.
class MapLauncher {
  static ExternalUrlLauncher? testUrlLauncher;

  static List<Uri> buildMapUris({
    required String name,
    required String address,
    required double lat,
    required double lng,
    TargetPlatform? platformOverride,
    bool? isWebOverride,
  }) {
    final isWeb = isWebOverride ?? kIsWeb;
    final platform = platformOverride ?? defaultTargetPlatform;
    final hasCoords = lat.isFinite && lng.isFinite && (lat != 0 || lng != 0);
    final label = address.trim().isNotEmpty ? '$name - $address' : name;
    final destination = hasCoords ? '$lat,$lng' : label;

    final googleMapsHttps = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': destination,
    });

    if (isWeb) {
      return [googleMapsHttps];
    }

    if (platform == TargetPlatform.android) {
      final geoUri = Uri(
        scheme: 'geo',
        path: hasCoords ? '$lat,$lng' : '0,0',
        queryParameters: {'q': hasCoords ? '$lat,$lng($label)' : label},
      );
      return [geoUri, googleMapsHttps];
    }

    if (platform == TargetPlatform.iOS) {
      final appleMapsUri = Uri.https('maps.apple.com', '/', {
        'daddr': destination,
        'q': label,
      });
      return [appleMapsUri, googleMapsHttps];
    }

    return [googleMapsHttps];
  }

  static Future<bool> openLocation(
    BuildContext context, {
    required String name,
    required String address,
    required double lat,
    required double lng,
  }) async {
    final candidates = buildMapUris(
      name: name,
      address: address,
      lat: lat,
      lng: lng,
    );

    final launcher = testUrlLauncher ??
        (Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

    for (final uri in candidates) {
      try {
        final opened = await launcher(uri);
        if (opened) {
          return true;
        }
      } catch (_) {
        // Try next fallback URI
      }
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Não foi possível abrir o aplicativo de mapas neste dispositivo.',
          ),
          backgroundColor: AppColors.statusBusy,
        ),
      );
    }
    return false;
  }
}
