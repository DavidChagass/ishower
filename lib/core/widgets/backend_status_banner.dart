import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../../features/stations/services/api_service.dart';

/// Displays feedback when the backend is waking up from inactivity or unavailable.
class BackendStatusBanner extends StatelessWidget {
  final VoidCallback? onRetry;

  const BackendStatusBanner({super.key, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BackendConnectionStatus>(
      valueListenable: ApiService.backendStatusNotifier,
      builder: (context, status, _) {
        if (status == BackendConnectionStatus.online ||
            status == BackendConnectionStatus.checking) {
          return const SizedBox.shrink();
        }

        final isWaking = status == BackendConnectionStatus.waking;
        final accentColor =
            isWaking ? AppColors.accentGold : AppColors.statusBusy;
        final bgColor = isWaking
            ? AppColors.accentGold.withValues(alpha: 0.14)
            : AppColors.statusBusyBackground;

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: bgColor,
            border: Border(
              bottom: BorderSide(color: accentColor.withValues(alpha: 0.35)),
            ),
          ),
          child: Row(
            children: [
              if (isWaking)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    valueColor: AlwaysStoppedAnimation<Color>(accentColor),
                  ),
                )
              else
                Icon(Icons.cloud_off_outlined, size: 18, color: accentColor),
              const SizedBox(width: 10),
              Expanded(
                child: ValueListenableBuilder<int>(
                  valueListenable: ApiService.wakingSecondsNotifier,
                  builder: (context, elapsed, _) {
                    final headline = isWaking
                        ? 'Back-end inativo — iniciando servidor${elapsed > 0 ? ' (${elapsed}s)' : ''}...'
                        : 'Back-end indisponível no momento';
                    final subtext = isWaking
                        ? 'O servidor gratuito pode levar até ~50s após inatividade. Aguarde um pouco...'
                        : 'Verifique sua conexão ou aguarde o servidor responder.';
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          headline,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: accentColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtext,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: accentColor.withValues(alpha: 0.9),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              TextButton(
                onPressed: isWaking
                    ? null
                    : () {
                        ApiService.checkHealth(force: true);
                        onRetry?.call();
                      },
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                ),
                child: Text(
                  isWaking ? 'Aguarde' : 'Reconectar',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
