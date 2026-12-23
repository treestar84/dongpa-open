enum GuidePhase {
  setup('처음 준비'),
  before('장 시작 전'),
  during('장중 점검'),
  after('마감과 다음 날');

  const GuidePhase(this.label);
  final String label;
}

enum GuideTarget {
  rehearsal('전략 › 작은루프 › 동파법 SOXL › 계획·주문', '오프라인 연습 열기'),
  connection('설정 › 계좌 연결', '계좌 연결 열기'),
  balance('계좌 › 잔고', '잔고 열기'),
  allocation('전략 › 작은루프 › 동파법 SOXL › 설정', '배분·실행 상태 열기'),
  ledger('전략 › 작은루프 › 동파법 SOXL › 계획·주문', '실제 회차·잔액 열기'),
  notifications('설정 › 알림·백업 › 알림 설정', '알림 설정 열기'),
  today('오늘 › 가동 상태', '오늘 상태 열기'),
  automation('전략 › 작은루프 › 동파법 SOXL › 계획·주문', '자동 주문 설정 열기'),
  orders('계좌 › 주문/체결', '주문·체결 열기'),
  audit('기록 › 실행 감사', '실행 감사 열기'),
  close('전략 › 작은루프 › 동파법 SOXL › 계획·주문', '마감 정산 열기'),
  backup('설정 › 알림·백업 › 백업', '백업 열기');

  const GuideTarget(this.path, this.action);
  final String path, action;
}

enum EasyGuideStep {
  today('앱을 열 때', '‘오늘’에서 시작해요', '먼저 자동 주문이 켜져 있는지 확인해요.', GuideTarget.today),
  orders(
    '주문한 뒤',
    '몇 주가 거래됐는지 봐요',
    '‘체결’은 주문한 주식이 거래됐다는 뜻이에요.',
    GuideTarget.orders,
  ),
  balance(
    '하루를 마칠 때',
    '남은 현금을 확인해요',
    '‘예수금’은 계좌에 남은 현금이에요.\n직접 사고판 날은 증권사 내역과 맞춰 보세요.',
    GuideTarget.balance,
  );

  const EasyGuideStep(this.when, this.title, this.instruction, this.target);
  final String when, title, instruction;
  final GuideTarget target;
}

enum GuideStep {
  rehearse(
    GuidePhase.setup,
    '주문 없이 하루 연습하기',
    GuideTarget.rehearsal,
    '계좌 연결 전에도 시작할 수 있습니다. ‘정상 연속 운용’을 고르고 ‘새 검증 세션 만들기’와 ‘한 단계 실행’을 눌러 가상 거래일을 진행하세요.',
    '첫날의 계획·체결·잔액을 차례로 읽어 보세요. ‘부분 체결 중단’을 선택하면 다음 주문이 보류되는 상황도 연습할 수 있습니다.',
  ),
  connect(
    GuidePhase.setup,
    '사용할 계좌 연결하기',
    GuideTarget.connection,
    '사용할 증권사 한 곳의 모의·실전 환경을 선택하고 API 키와 계좌를 한 번 등록하세요. ‘입력값 연결 검사’ 후 ‘검사한 계좌 적용’을 누릅니다.',
    '이미 연결했다면 설정 요약에서 증권사·환경·계좌 끝자리만 확인하고 다음으로 이동하세요.',
  ),
  balance(
    GuidePhase.setup,
    '쓸 수 있는 현금과 보유 주식 확인하기',
    GuideTarget.balance,
    '잔고에서 USD 예수금을, ‘보유’에서 SOXL 수량을 증권사 명세와 맞춰 보세요. 이 중 동파에 쓸 현금과 다른 용도로 남길 주식을 정해 두세요.',
    '자산 평가액에는 보유 주식도 포함됩니다. RP가 있다면 주문 가능 금액과 USD 예수금을 따로 확인하세요.',
  ),
  allocation(
    GuidePhase.setup,
    '운용할 전략과 배분 범위 고르기',
    GuideTarget.allocation,
    '‘동파법 SOXL’ 행에서 이 전략에 자금을 배정할 때만 체크하세요. ‘전략 한도’는 총 배정액, ‘주문 한도’는 주문당 상한입니다. 변경했다면 ‘전략 배분 저장’을 누르세요.',
    '‘계획 미리보기’ 또는 ‘가상 지갑 연습’을 고르고 ‘전략 실행 상태 저장’을 누릅니다. KIS 실전 자동 주문은 SOXL V1의 ‘동파법으로 운용중’ 설정과 별도 승인이 필요합니다. V2는 관찰 전용입니다.',
  ),
  opening(
    GuidePhase.setup,
    '실제 운용의 출발 잔액 맞추기',
    GuideTarget.ledger,
    '실제 계좌로 운용할 때 ‘실제 회차·잔액 확인’을 엽니다. 마지막 완료 미국 거래일을 기준으로, 매수일별 남은 수량·비용 포함 원가·목표가·손절일과 배정 현금을 입력하세요.',
    '동파 수량과 다른 용도의 수량을 더하면 증권사 보유와 같아야 합니다. 잔액·근거가 맞을 때 ‘확인 원장 저장’을 누르세요. 가상 연습 중에는 이 단계를 건너뛸 수 있습니다.',
  ),
  alerts(
    GuidePhase.setup,
    '받을 알림 고르기',
    GuideTarget.notifications,
    '‘알림 설정’에서 필요한 항목만 켜세요. 마감 전에 확인하려면 ‘LOC/MOC 마감 임박 알림’, 계좌와 주문의 변화를 보려면 ‘계좌 대사 알림’과 ‘주문 해소 결과 알림’을 살펴보세요.',
    '‘알림 설정 저장’을 누른 뒤 ‘테스트 알림 보내기’로 수신을 확인하세요. 주문 알림을 열면 해당 계좌의 실행 기록을 확인할 수 있습니다.',
  ),
  freshness(
    GuidePhase.before,
    '미국 거래일과 마지막 조회 시각 보기',
    GuideTarget.today,
    '매일 ‘오늘’에서 계좌 끝자리·모의/실전·가동 상태부터 확인하세요. 미국 장 상태와 SOXL 종가의 거래일, 계좌의 마지막 정상 조회와 시세 수신 시각을 함께 봅니다.',
    '조회·수신 시각은 기기 시각입니다. 휴장이나 오래된 데이터가 표시되면 거래일을 확인하고 다시 조회한 뒤 주문표를 판단하세요.',
  ),
  plan(
    GuidePhase.before,
    '오늘 낼 주문표 읽기',
    GuideTarget.ledger,
    '‘다음 거래일’이 오늘의 미국 거래일인지 확인하고 각 줄의 매수·매도, 수량과 가격을 읽으세요. LOC는 종가 지정가, MOC는 종가 시장가 주문입니다. 매도 수량은 해당 회차에 남은 주식과 대조합니다.',
    '주문표가 비어 있으면 화면의 보류 사유와 최근 원장 근거를 먼저 보세요. 수동 운용은 제출하려는 행의 승인 화면에서 한 건씩 검토합니다.',
  ),
  limits(
    GuidePhase.before,
    '자동 운용을 쓸 때만 한도 정하기',
    GuideTarget.automation,
    '수동으로 운용할 날은 다음 단계로 이동하세요. 자동 운용을 원하면 ‘한도 확인·자동 주문 승인’에서 대상 계좌·미국 거래일과 종료일, 일일 매수 원금, 주문당 최대 수량, 일일 주문 건수를 확인하세요.',
    '이미 사용한 금액과 남은 한도를 보고 본인이 동의할 때만 ‘승인하고 시작’을 누릅니다. 앱을 전경에 두면 정규장 마감 20분 전부터 계획을 확인합니다. 백그라운드·종료 후에는 다시 승인해야 합니다.',
  ),
  fills(
    GuidePhase.during,
    '미체결과 부분 체결 따라가기',
    GuideTarget.orders,
    '계좌의 ‘주문/체결’에서 주문번호·방향·주문 수량을 맞춘 뒤 체결 수량과 남은 수량을 보세요. 한 주문이 여러 차례 나뉘어 체결될 수 있습니다.',
    '잔고·미체결·체결 중 ‘확인 필요’인 항목은 다시 조회하세요. 일부만 체결된 주문을 취소할 때에는 최신 잔여 수량과 원주문을 다시 확인합니다.',
  ),
  unknown(
    GuidePhase.during,
    '주문이 없거나 접수가 불분명할 때',
    GuideTarget.audit,
    '‘오늘’의 당일 주문과 미제출 사유를 보고, 전송한 주문은 ‘실행 감사’에서 찾아 ‘주문 근거 보기’를 펼치세요. 어떤 계획에서 나왔고 어디까지 진행됐는지 확인할 수 있습니다.',
    '‘접수 결과 확인 중’이면 같은 주문을 다시 누르지 마세요. 계좌의 미체결·체결 내역을 새로 조회해 접수 여부부터 대조합니다.',
  ),
  stop(
    GuidePhase.during,
    '멈출 때 남은 주문 확인하기',
    GuideTarget.today,
    '가동 중에는 ‘오늘’의 ‘신규 자동 주문 중지’를 누르고 정지 표시를 확인하세요. 모든 신규 실주문을 막아야 하는 경우에는 설정의 ‘운용·안전’에서 HALT 상태를 확인하세요.',
    '중지해도 접수된 미체결 주문과 보유 주식은 남습니다. 계좌에서 잔여 주문을 확인하고, 취소가 필요할 때 해당 원주문을 따로 검토하세요.',
  ),
  settle(
    GuidePhase.after,
    '장 마감 후 체결과 비용 정산하기',
    GuideTarget.close,
    '미국 장이 끝나고 비용이 게시되면 ‘한 번 조회·정산’을 누르세요. 그날의 체결·비용·현금·수량이 계획과 일치하는지 확인합니다.',
    '확정된 거래일을 확인하세요. 비용 미게시·부분 체결·외부 거래로 보류되면 표시된 이유를 읽고, 명세가 준비된 뒤 재조회하거나 실제 회차를 검토하세요.',
  ),
  adjust(
    GuidePhase.after,
    '직접 매매한 날 보유량 조정하기',
    GuideTarget.ledger,
    '계획보다 먼저 팔거나 추가 매수한 날에는 ‘실제 회차·잔액 확인’에서 해당 회차를 고릅니다. ‘실제 보유로 회차 조정’으로 남은 주식의 매입대금과 매수비용을 반영하세요.',
    '‘실제 예수금으로 현금 조정’에서 다른 용도의 현금을 제외하세요. 매도비용이 이미 반영된 예수금을 사용하고, 저장 후 원가·현금·다음 매도 수량을 확인합니다.',
  ),
  nextDay(
    GuidePhase.after,
    '다음 거래일에 이어갈 원장 확인하기',
    GuideTarget.ledger,
    '마감 원장의 기준일과 ‘최근 원장 확인 근거’를 펴서 남은 회차·수량·현금을 확인하세요. 다음 거래일 주문표가 이 잔액으로 계산됐는지 대조합니다.',
    '앱을 닫았거나 운용을 쉬었다면 그 기간의 증권사 내역부터 확인하세요. 실제로 거래가 없던 기간은 ‘미접속일 무거래 확인·복구’에서 검토할 수 있습니다.',
  ),
  maintain(
    GuidePhase.after,
    '변경한 날 설정과 원장 백업하기',
    GuideTarget.backup,
    '배정 금액을 바꾸거나 수동으로 원장을 조정한 날에는 ‘백업 내보내기’로 설정과 운용 기록을 보관하세요. 다음 운용 전에는 변경한 계좌·회차·한도부터 확인합니다.',
    '평소에는 장 전 시세와 주문표, 장중 미체결, 마감 뒤 정산을 반복하세요. 전략 배분과 한도는 운용 범위를 바꿀 때 다시 검토하면 됩니다.',
  );

  const GuideStep(
    this.phase,
    this.title,
    this.target,
    this.instruction,
    this.check,
  );
  final GuidePhase phase;
  final String title, instruction, check;
  final GuideTarget target;
}

/// Reading position on this device. Completing a guide never grants trading authority.
class GuideProgress {
  const GuideProgress({this.step, this.intro, this.finished = false});
  final GuideStep? step;
  final EasyGuideStep? intro;
  final bool finished;

  bool get hasPosition => intro != null || step != null || finished;
  bool get showsIntro => intro != null || (step == null && !finished);

  GuideProgress at(GuideStep step) =>
      GuideProgress(step: step, finished: finished);
  GuideProgress atIntro(EasyGuideStep page) =>
      GuideProgress(step: step, intro: page, finished: finished);
  GuideProgress finishIntro() =>
      GuideProgress(step: step, finished: step == null || finished);

  // The original two fields keep a detailed reader's bookmark during a short tour.
  String get stored => [
    finished ? 'done' : 'read',
    step?.name ?? '',
    if (intro != null) intro!.name,
  ].join('/');

  static GuideProgress restore(Object? value) {
    if (value is! String) return const GuideProgress();
    final parts = value.split('/');
    if (parts.length < 2 ||
        parts.length > 3 ||
        (parts.first != 'read' && parts.first != 'done')) {
      return const GuideProgress();
    }
    final finished = parts.first == 'done';
    final step = GuideStep.values.asNameMap()[parts[1]];
    final intro = parts.length == 3
        ? EasyGuideStep.values.asNameMap()[parts[2]]
        : null;
    return GuideProgress(step: step, intro: intro, finished: finished);
  }
}
