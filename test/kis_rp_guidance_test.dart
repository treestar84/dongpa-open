import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/domain/account/kis_rp_guidance.dart';

void main() {
  test(
    'direct redemption availability distinguishes cash inquiry and local evidence from a broker sale',
    () {
      expect(
        kisRpDirectRedemptionAvailability,
        contains('현재 동파 앱에서 실행할 수 없습니다'),
      );
      expect(kisRpDirectRedemptionAvailability, contains('실제 환매가 아닙니다'));
    },
  );
  test('direct RP sale maintenance uses KST and crosses midnight exactly', () {
    // Saturday in Korea, so this also proves weekends are not closed by this rule.
    for (final sample in [
      (DateTime.utc(2026, 10, 10, 14, 29, 59), false),
      (DateTime.utc(2026, 10, 10, 14, 30), true),
      (DateTime.utc(2026, 10, 10, 15), true),
      (DateTime.utc(2026, 10, 10, 15, 9, 59), true),
      (DateTime.utc(2026, 10, 10, 15, 10), false),
    ]) {
      final window = KisRpServiceWindow(sample.$1);
      expect(window.directSaleMaintenance, sample.$2);
      expect(window.timeLabel, endsWith('KST'));
    }
    expect(
      KisRpServiceWindow(DateTime.utc(2026, 10, 10, 15)).timeLabel,
      '2026-10-11 00:00 KST',
    );
  });

  test('funding zero cannot establish RP sale completion or a cause', () {
    expect(
      kisFundingAmountGuidance(0, 0),
      contains('시간 제한이나 가입 요건 부족을 확정할 수 없습니다'),
    );
    expect(kisFundingAmountGuidance(20, 0), contains('1주도 살 수 없습니다'));
    expect(
      kisFundingAmountGuidance(1000, 20),
      contains('RP 전환 완료나 주문 승인이 아닙니다'),
    );
  });

  test('query failures distinguish authentication, network and contract', () {
    expect(
      kisFundingFailureGuidance(const KisAuthError('secret')),
      contains('인증 실패'),
    );
    expect(
      kisFundingFailureGuidance(const NetworkError('secret')),
      contains('통신 실패'),
    );
    expect(
      kisFundingFailureGuidance(const ParseError('secret')),
      contains('응답 확인 실패'),
    );
    expect(
      kisFundingFailureGuidance(const KisApiError('secret')),
      contains('증권사 조회 거절'),
    );
    expect(
      kisFundingFailureGuidance(Exception('secret')),
      isNot(contains('secret')),
    );
  });
}
