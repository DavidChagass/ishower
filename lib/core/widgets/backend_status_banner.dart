import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../../features/orders/services/order_service.dart';
import '../../features/stations/services/api_service.dart';

/// Displays feedback when the backend is waking up from inactivity, offline using cache, or syncing queued reservations.
class BackendStatusBanner extends StatelessWidget {
  final VoidCallback? onRetry;

  const BackendStatusBanner({super.key, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BackendConnectionStatus>(
      valueListenable: ApiService.backendStatusNotifier,
      builder: (context, status, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: ApiService.isUsingOfflineCacheNotifier,
          builder: (context, usingCache, _) {
            return ValueListenableBuilder<int>(
              valueListenable: OrderService().ordersVersion,
              builder: (context, _, _) {
                final pendingCount = OrderService().pendingSyncCount;

                if (status == BackendConnectionStatus.online &&
                    pendingCount == 0 &&
                    !usingCache) {
                  return const SizedBox.shrink();
                }
                if (status == BackendConnectionStatus.checking &&
                    pendingCount == 0 &&
                    !usingCache) {
                  return const SizedBox.shrink();
                }

                final isWaking = status == BackendConnectionStatus.waking;
                final isOnlineWithPending =
                    status == BackendConnectionStatus.online && pendingCount > 0;
                final accentColor = (isWaking || usingCache || isOnlineWithPending)
                    ? AppColors.accentGold
                    : AppColors.statusBusy;
                final bgColor = (isWaking || usingCache || isOnlineWithPending)
                    ? AppColors.accentGold.withValues(alpha: 0.14)
                    : AppColors.statusBusyBackground;

                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: bgColor,
                    border: Border(
                      bottom: BorderSide(
                        color: accentColor.withValues(alpha: 0.35),
                      ),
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
                            valueColor: AlwaysStoppedAnimation<Color>(
                              accentColor,
                            ),
                          ),
                        )
                      else
                        Icon(
                          isOnlineWithPending
                              ? Icons.sync
                              : usingCache
                                  ? Icons.offline_pin_outlined
                                  : Icons.cloud_off_outlined,
                          size: 18,
                          color: accentColor,
                        ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ValueListenableBuilder<int>(
                          valueListenable: ApiService.wakingSecondsNotifier,
                          builder: (context, elapsed, _) {
                            final String headline;
                            final String subtext;
                            if (isWaking) {
                              headline =
                                  'Back-end inativo — iniciando servidor${elapsed > 0 ? ' (${elapsed}s)' : ''}...';
                              subtext = usingCache
                                  ? 'Enquanto o servidor inicia, exibindo dados salvos no aparelho.'
                                  : 'O servidor gratuito pode levar até ~50s após inatividade. Aguarde um pouco...';
                            } else if (isOnlineWithPending) {
                              headline =
                                  '$pendingCount reserva(s) offline aguardando sincronização';
                              subtext =
                                  'Conexão restabelecida. Toque em Sincronizar para enviar ao servidor.';
                            } else if (usingCache) {
                              headline =
                                  'Modo offline ativo — exibindo cache local';
                              subtext = pendingCount > 0
                                  ? '$pendingCount reserva(s) na fila para sincronizar automaticamente ao reconectar.'
                                  : 'Você pode consultar postos salvos, QR Codes e criar reservas na fila offline.';
                            } else {
                              headline = 'Back-end indisponível no momento';
                              subtext =
                                  'Verifique sua conexão ou aguarde o servidor responder.';
                            }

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
                            : () async {
                                if (isOnlineWithPending) {
                                  await OrderService().syncPendingOrders();
                                  onRetry?.call();
                                  return;
                                }
                                ApiService.checkHealth(force: true);
                                onRetry?.call();
                              },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 30),
                        ),
                        child: Text(
                          isWaking
                              ? 'Aguarde'
                              : isOnlineWithPending
                                  ? 'Sincronizar'
                                  : 'Reconectar',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}
