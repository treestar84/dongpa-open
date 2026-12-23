// 장기 실행(백테스트·스윕)용 determinate 원형 진행링 + 외삽 ETA 텍스트.
// 순수 위젯 — progress/elapsed를 인자로 받을 뿐 자체 타이머나 실행 상태를
// 갖지 않는다(호출부가 Stopwatch/Timer로 값을 갱신해 매 프레임 새로 넘긴다).
// 설계도 §3.7(원본 ToolProgressIndicator) 참조.
import 'package:flutter/material.dart';

import '../theme/colors.dart';

/// [progress]는 0.0~1.0(1.0=완료) 또는 실제 완료율을 알 수 없을 때 `null`
/// (indeterminate 스피너로만 표시). [elapsed]는 실행 시작 이후 경과 시간.
///
/// ETA는 `elapsed / progress * (1 - progress)`로 외삽한다. 다음 경우에는
/// ETA 텍스트를 숨기고 링만 보여준다(부정확한 추정을 사용자에게 보이지
/// 않기 위함):
/// - [progress]가 `null`(진행률 신호 자체가 없음)
/// - [progress] < 0.05(표본이 너무 적어 외삽이 신뢰 불가)
/// - 직전에 관측한 progress보다 감소(역행 — 추정 기준이 바뀌었다는 뜻)
/// - [progress] >= 1.0(이미 종료 직전/종료)
class EtaProgressRing extends StatefulWidget {
  const EtaProgressRing({
    super.key,
    required this.progress,
    required this.elapsed,
    this.size = 40,
    this.strokeWidth = 3.5,
  });

  final double? progress;
  final Duration elapsed;
  final double size;
  final double strokeWidth;

  @override
  State<EtaProgressRing> createState() => _EtaProgressRingState();
}

class _EtaProgressRingState extends State<EtaProgressRing> {
  double? _lastProgress;

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress;
    final regressed =
        progress != null &&
        _lastProgress != null &&
        progress < _lastProgress!;
    if (progress != null && !regressed) {
      _lastProgress = progress;
    }

    final showEta =
        progress != null && !regressed && progress >= 0.05 && progress < 1.0;
    final etaText = showEta ? _etaText(widget.elapsed, progress) : null;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: widget.size,
          height: widget.size,
          child: CircularProgressIndicator(
            value: regressed ? null : progress,
            strokeWidth: widget.strokeWidth,
            color: AppColors.accentLight,
            backgroundColor: AppColors.border,
          ),
        ),
        if (etaText != null) ...[
          const SizedBox(width: 8),
          Text(
            etaText,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
        ],
      ],
    );
  }
}

String? _etaText(Duration elapsed, double progress) {
  final remainingMs = elapsed.inMilliseconds / progress * (1 - progress);
  if (remainingMs.isNaN || remainingMs.isInfinite || remainingMs < 0) {
    return null;
  }
  return '~${formatShortDuration(Duration(milliseconds: remainingMs.round()))} 남음';
}

/// 1분 미만은 "28s", 그 이상은 "1m 20s"로 압축 표기.
String formatShortDuration(Duration d) {
  final totalSeconds = d.inSeconds;
  if (totalSeconds < 60) return '${totalSeconds}s';
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  return '${minutes}m ${seconds}s';
}
