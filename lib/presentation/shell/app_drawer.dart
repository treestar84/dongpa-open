import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/broker/broker_types.dart';
import '../../domain/config/kis_config.dart';
import '../../domain/config/kiwoom_config.dart';
import '../../providers/broker_provider.dart';
import '../../providers/kis_provider.dart';
import '../../providers/kiwoom_provider.dart';
import '../indicators/market_signals_tab.dart';
import '../theme/colors.dart';
import '../widgets/status_chip.dart';
import 'app_bottom_nav.dart';
import 'app_section_labels.dart';
import 'nav_state.dart';

class AppDrawer extends ConsumerWidget {
  const AppDrawer({super.key, required this.currentIndex});

  final int currentIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Drawer(
      backgroundColor: AppColors.surface,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, 10),
              child: _BrokerSwitcher(),
            ),
            const Divider(height: 1, color: AppColors.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
              child: Text(
                appTabLabels[currentIndex],
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            const SizedBox(height: 4),
            ..._buildItems(context, ref),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildItems(BuildContext context, WidgetRef ref) {
    void close() => Navigator.of(context).pop();

    switch (currentIndex) {
      case 3:
        final current = ref.watch(marketSignalsSectionProvider);
        return MarketSignalsSection.values
            .map(
              (section) => _DrawerItem(
                label: marketSignalsLabel(section),
                selected: section == current,
                onTap: () {
                  ref.read(marketSignalsSectionProvider.notifier).state =
                      section;
                  close();
                },
              ),
            )
            .toList();
      case 4:
        final current = ref.watch(strategyWorkspaceProvider);
        return StrategyWorkspace.values
            .map(
              (section) => _DrawerItem(
                label: section == StrategyWorkspace.loops
                    ? '작은루프 · 운용'
                    : '큰루프 · 배분',
                selected: section == current,
                onTap: () {
                  ref.read(strategyWorkspaceProvider.notifier).state = section;
                  close();
                },
              ),
            )
            .toList();
      case 5:
        final current = ref.watch(accountSectionProvider);
        return AccountSection.values
            .map(
              (section) => _DrawerItem(
                label: accountLabel(section),
                selected: section == current,
                onTap: () {
                  ref.read(accountSectionProvider.notifier).state = section;
                  close();
                },
              ),
            )
            .toList();
      default:
        return const [];
    }
  }
}

class _DrawerItem extends StatelessWidget {
  const _DrawerItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(
        label,
        style: TextStyle(
          color: selected ? AppColors.accentLight : AppColors.textSecondary,
          fontSize: 14,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      selected: selected,
      selectedTileColor: AppColors.accent.withValues(alpha: 0.12),
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      dense: true,
    );
  }
}

// ── 브로커(증권사) 스위처 ─────────────────────────────────────────────────────
//
// 드로어 최상단에 위치해 브로커 전환이 앱 전역에 영향을 주는 상위 카테고리
// 변경임을 시각적으로 드러낸다. 미설정 브로커로도 전환은 허용하되(계좌 화면은
// 이미 null 스냅샷을 처리한다) 안내 문구로 설정이 필요함을 알린다.
class _BrokerSwitcher extends ConsumerWidget {
  const _BrokerSwitcher();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedBrokerProvider);
    final kisConfig = ref.watch(kisConfigProvider);
    final kiwoomConfig = ref.watch(kiwoomConfigProvider);

    final statuses = {
      for (final id in BrokerId.values)
        id: _statusFor(id, kisConfig: kisConfig, kiwoomConfig: kiwoomConfig),
    };
    final ready = ref.watch(confirmedBrokerProvider);
    final selectedConfigured = statuses[selected]?.configured ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '증권사',
          style: TextStyle(
            color: AppColors.textMuted,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final id in BrokerId.values) ...[
              if (id != BrokerId.values.first) const SizedBox(width: 8),
              Expanded(
                child: _BrokerCard(
                  brokerId: id,
                  selected: ready.asData?.value == id,
                  status: statuses[id]!,
                  onTap: () async {
                    try {
                      await ref
                          .read(selectedBrokerProvider.notifier)
                          .select(id);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('증권사 선택을 저장하지 못했습니다. 다시 선택하세요.'),
                          ),
                        );
                      }
                    }
                  },
                ),
              ),
            ],
          ],
        ),
        if (ready.isLoading) const Text('저장한 증권사 확인 중…'),
        if (ready.hasError) const Text('증권사를 확인하지 못했습니다. 사용할 증권사를 선택하세요.'),
        if (ready.hasValue && !selectedConfigured) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(
                Icons.info_outline,
                size: 14,
                color: AppColors.warning,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${selected.displayName}: 설정 탭에서 API 키를 등록하세요.',
                  style: const TextStyle(
                    color: AppColors.warning,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  _BrokerStatus _statusFor(
    BrokerId id, {
    required AsyncValue<KisConfig?> kisConfig,
    required AsyncValue<KiwoomConfig?> kiwoomConfig,
  }) {
    switch (id) {
      case BrokerId.kis:
        return kisConfig.when(
          data: (c) => c == null
              ? const _BrokerStatus(configured: false, isMock: null)
              : _BrokerStatus(configured: c.isConfigured, isMock: c.isMock),
          loading: () => const _BrokerStatus(configured: false, isMock: null),
          error: (_, _) => const _BrokerStatus(configured: false, isMock: null),
        );
      case BrokerId.kiwoom:
        return kiwoomConfig.when(
          data: (c) => c == null
              ? const _BrokerStatus(configured: false, isMock: null)
              : _BrokerStatus(configured: c.isConfigured, isMock: c.isMock),
          loading: () => const _BrokerStatus(configured: false, isMock: null),
          error: (_, _) => const _BrokerStatus(configured: false, isMock: null),
        );
    }
  }
}

class _BrokerStatus {
  const _BrokerStatus({required this.configured, required this.isMock});

  final bool configured;
  final bool? isMock;
}

class _BrokerCard extends StatelessWidget {
  const _BrokerCard({
    required this.brokerId,
    required this.selected,
    required this.status,
    required this.onTap,
  });

  final BrokerId brokerId;
  final bool selected;
  final _BrokerStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final chip = !status.configured
        ? const StatusChip(label: '미설정', status: ChipStatus.neutral)
        : StatusChip(
            label: status.isMock == true ? '모의' : '실전',
            status: status.isMock == true ? ChipStatus.warn : ChipStatus.ok,
          );

    return Material(
      color: selected
          ? AppColors.accent.withValues(alpha: 0.14)
          : AppColors.surfaceVariant,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: selected ? null : onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? AppColors.accent : AppColors.border,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                brokerId.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected
                      ? AppColors.accentLight
                      : AppColors.textPrimary,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              chip,
            ],
          ),
        ),
      ),
    );
  }
}
