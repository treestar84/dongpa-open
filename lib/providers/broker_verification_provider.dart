import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/error.dart';
import '../core/date_format.dart';
import '../core/trading_date.dart';
import '../data/dongpa/dongpa_operating_store.dart';
import '../data/operations/operation_audit_store.dart';
import '../domain/orders/broker_cost_matching.dart';
import 'broker_provider.dart';
import 'dongpa_close_provider.dart';
import 'dongpa_automation_provider.dart';
import 'regime_provider.dart';

/// A fixed ET trading date is deliberately re-observed to detect late postings.
/// No submission repository or policy approval is resolved by this workflow.
final brokerVerificationDateProvider = StateProvider<String?>((_) => null);
final brokerVerificationControllerProvider =
    StateNotifierProvider<DongpaCloseController, DongpaCloseView>((ref) {
      ref.watch(orderAccountScopeProvider);
      ref.watch(dongpaEffectiveConfigProvider);
      final selected = ref.watch(brokerVerificationDateProvider);
      final audit = ref.watch(operationAuditStoreProvider);
      return DongpaCloseController(
        (active) async {
          if (ref.read(dongpaAutomationProvider).running ||
              ref.read(dongpaCloseControllerProvider).running) {
            throw const BusinessError('자동 주문·일말 확정 세션을 중지한 뒤 조회 검증을 시작하세요.');
          }
          final scope = await ref.read(orderAccountScopeProvider.future);
          if (scope == null || scope.environment != 'live') {
            throw const BusinessError(
              '조회 검증은 연결된 실전 계좌가 필요합니다. 주문은 전송하지 않습니다.',
            );
          }
          final now = ref.read(orderClockProvider)();
          final date = selected ?? dateCompact(lastCompletedOperatingDay(now));
          final age = parseTradingDate(
            dateCompact(now),
          ).difference(parseTradingDate(date)).inDays;
          if (age < 0 || age >= 30) {
            throw const BusinessError('최근 30일 이내의 뉴욕 거래일을 선택하세요.');
          }
          void checkActive() {
            if (!active()) throw const BusinessError('조회 검증 세션이 중지되었습니다.');
          }

          final reader = await ref.read(brokerCostReaderProvider.future);
          final store = ref.read(dongpaOperatingStoreProvider);
          checkActive();
          final rows = await auditedOperation(
            audit,
            OperationStage.costs,
            () => reader.fetch(date),
            date: date,
            count: (rows) => rows.length,
          );
          checkActive();
          final outcomes = await auditedOperation(
            audit,
            OperationStage.outcomes,
            () => reader.fetchOutcomes(date),
            date: date,
            count: (rows) => rows.length,
          );
          checkActive();
          final batch = await auditedOperation(
            audit,
            OperationStage.costEvidence,
            () => store.saveCostBatch(
              expectedScope: scope.key,
              date: date,
              rows: rows,
              outcomes: outcomes,
              fetchedAt: ref.read(orderClockProvider)(),
            ),
            date: date,
            evidenceId: (id) => id,
          );
          for (final closed in await store.recentClosedDays()) {
            if (closed.date != date) continue;
            checkActive();
            await auditedOperation(
              audit,
              OperationStage.costRecheck,
              () => store.verifyClosedCosts(
                expectedScope: scope.key,
                rows: rows,
                checkpointId: closed.id,
              ),
              date: date,
            );
          }
          final repo = await ref.read(activeBrokerRepositoryProvider.future);
          if (repo == null || repo.isMock || repo.brokerId != scope.broker) {
            throw const BusinessError('조회 계좌 연결을 확인하세요.');
          }
          final report = await auditedOperation(
            audit,
            OperationStage.reconciliation,
            () async {
              checkActive();
              final result = await ref
                  .read(orderReconciliationServiceProvider)
                  .run(repo, force: true);
              if (result == null || result.queryFailed) {
                throw const BusinessError('현재 계좌 대사가 실패했습니다.');
              }
              return result;
            },
            count: (r) => r.findings.length,
          );
          checkActive();
          // Include the selected historical day even if the reconciliation cursor is newer.
          final fills = await auditedOperation(
            audit,
            OperationStage.fills,
            () async {
              final fills = await repo.getFilledOrders(
                fromDate: date,
                toDate: date,
              );
              if (fills.any((f) => f.tradingDate != date)) {
                throw const BusinessError('조회 범위 밖의 체결입니다.');
              }
              return fills;
            },
            date: date,
            count: (f) => f.length,
          );
          checkActive();
          final observation = await ref
              .read(brokerObservationStoreProvider)
              .latest();
          if (observation == null) {
            throw const BusinessError('현재 계좌 관측 증거가 없습니다.');
          }
          // Preserve normalized historical fills separately: current balance is NOT historical balance.
          await auditedOperation(
            audit,
            OperationStage.verificationEvidence,
            () => store.saveVerificationSample(
              date: date,
              batchId: batch,
              observation: observation,
              fills: fills,
            ),
            date: date,
            evidenceId: (id) => id,
          );
          await auditedOperation(
            audit,
            OperationStage.costMatching,
            () async {
              final soxl = fills.where((f) => f.symbol == 'SOXL').toList();
              matchBrokerCosts(soxl, rows);
              return soxl.length;
            },
            date: date,
            count: (n) => n,
          );
          checkActive();
          ref.invalidate(brokerObservationProvider);
          if (report.requiresHalt || report.findings.isNotEmpty) {
            throw const BusinessError(
              '조회 증거를 저장했습니다. 계좌 대사의 미확인 항목은 사람이 확인해야 합니다. 원장은 확정하지 않았습니다.',
            );
          }
          final config = await ref.read(dongpaEffectiveConfigProvider.future);
          final basis = await store.closeBasis(config);
          if (basis == null || basis.date != date) {
            return '$date 조회 증거 저장 · 비용 ${rows.length}건 / 종료 ${outcomes.length}건 / 체결 ${fills.length}건. 해당 일자의 다음 일말 원장 대조 조건은 미충족입니다. 원장을 확정하지 않았습니다.';
          }
          final preview = await auditedOperation(
            audit,
            OperationStage.settlementPreview,
            () => store.settleFromBroker(
              expectedCheckpointId: basis.checkpointId,
              batchId: batch,
              config: config,
              active: active,
              previewOnly: true,
            ),
            date: date,
          );
          return '${preview.state.asOf} 원장 대조 통과 · 예상 현금 \$${preview.state.cash.toStringAsFixed(2)} · ${preview.state.holdingQty}주. 조회 검증 결과이며 원장 확정·주문은 하지 않았습니다.';
        },
        audit: audit,
        auditStage: OperationStage.verificationSession,
        stopOnError: true,
        failureMessage: '조회 검증 실패. 운용 로그와 계좌 연결을 확인하세요.',
      );
    });
