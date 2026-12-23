import 'dart:io';

import '../../core/logger.dart';
import '../persistence/paths.dart';

/// 파일 센티널 킬스위치. `<앱 데이터>/HALT` 파일이 **존재하는 것 자체**가
/// 실주문 전량 중단 신호다 — 내용은 진단 참고일 뿐이며, 읽을 수 없게 손상돼도
/// 트립으로 취급한다. 앱 상태·설정·코드 경로와 독립적이라, 다른 안전장치가
/// 어긋나도 이 파일 하나로 실주문을 막을 수 있다.
///
/// 기존 "모든 주문 정지"(전략 모드 강등)와의 차이: 그 스위치는 앱 상태를
/// 거치지만, HALT는 제출 시점마다 파일 존재를 직접 확인하는 최종 차단층이다.
typedef HaltReview = ({int version, String? reason});

class HaltSwitch {
  const HaltSwitch({this.pathResolver});

  /// 테스트용 경로 주입. null이면 [AppPaths.haltFile].
  final Future<String> Function()? pathResolver;

  Future<String> _path() => (pathResolver ?? AppPaths.haltFile)();

  static Future<void> _changes = Future.value();
  static int _version = 0;
  Future<T> _change<T>(Future<T> Function() work) {
    final next = _changes.then((_) => work());
    _changes = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }

  Future<HaltReview> review() =>
      _change(() async => (version: _version, reason: await reason()));

  Future<void> clearReviewed(HaltReview reviewed) => _change(() async {
    if (reviewed.version != _version || reviewed.reason != await reason()) {
      throw StateError('차단 상태가 변경되었습니다.');
    }
    await _delete();
  });

  /// 트립 여부. 존재 판정 자체가 실패하면 fail-closed로 트립으로 취급한다.
  Future<bool> isTripped() async {
    try {
      return await File(await _path()).exists();
    } catch (e) {
      appLogger.e('HALT 존재 판정 실패 — fail-closed로 트립 취급', error: e);
      return true;
    }
  }

  /// 진단용 사유(파일 내용). 없거나 읽기 실패면 null — 트립 판정과 무관하다.
  Future<String?> reason() async {
    try {
      final file = File(await _path());
      if (!await file.exists()) return null;
      final content = await file.readAsString();
      return content.trim().isEmpty ? null : content.trim();
    } catch (_) {
      return null;
    }
  }

  /// HALT 트립. 이미 트립된 상태면 기존 사유를 보존한다(첫 원인이 감사에
  /// 더 중요하다). 파일 쓰기 실패는 무시하지 않고 전파한다 — 호출자가
  /// 차단 실패를 인지해야 한다.
  Future<void> trip(String reason) => _change(() async {
    _version++;
    final file = File(await _path());
    if (await file.exists()) return;
    await file.writeAsString(
      '${DateTime.now().toIso8601String()}\n$reason\n',
      flush: true,
    );
  });

  /// HALT 해제(파일 삭제). 사용자 명시 조작으로만 호출한다.
  Future<void> clear() => _change(_delete);

  Future<void> _delete() async {
    _version++;
    final file = File(await _path());
    if (await file.exists()) await file.delete();
  }
}
