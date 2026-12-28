import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../guide/operating_guide_steps.dart';

enum HistorySection { overview, pnl, execution, record }

enum OperationsSection { config, data, orderPrep, live, audit, advanced }

/// 운용 탭(옛 "전략" 탭)의 표시 모드. simple = 다이얼·전략목록 핵심만,
/// custom = 리스크예산·세부 설정 필드까지 펼침.
enum OperationsMode { simple, custom }

enum StrategyWorkspace { loops, allocation }

// Route presentation only. Security remains above the branch navigator.
final strategyDetailOpenProvider = StateProvider<bool>((ref) => false);

final strategyWorkspaceProvider = StateProvider<StrategyWorkspace>(
  (ref) => StrategyWorkspace.loops,
);

enum MarketSection { watch, current, trades, chart }

final marketSectionProvider = StateProvider<MarketSection>(
  (ref) => MarketSection.watch,
);

enum AccountSection { summary, reconciliation, holdings, orders }

/// One-shot display request for an existing or newly opened settings tab.
/// Never carries a secret, account number, or switch value.
enum SettingsFocus { halt, connection }

final settingsFocusProvider = StateProvider<SettingsFocus?>((_) => null);

final historySectionProvider = StateProvider<HistorySection>(
  (ref) => HistorySection.overview,
);

final operationsSectionProvider = StateProvider<OperationsSection>(
  (ref) => OperationsSection.config,
);

final selectedStrategyProvider = StateProvider<String>((ref) => 'dongpa_soxl');

/// 기본값 simple — 처음 켰을 때 세부 설정에 압도되지 않도록 fail-safe.
final operationsModeProvider = StateProvider<OperationsMode>(
  (ref) => OperationsMode.simple,
);

final accountSectionProvider = StateProvider<AccountSection>(
  (ref) => AccountSection.summary,
);

final operatingGuideProgressProvider = StateProvider<GuideProgress>(
  (ref) => const GuideProgress(),
);

// --- 섹션 선택 지속성 -------------------------------------------------
//
// 위 세 StateProvider는 앱 전역에서 `.notifier.state = x` 형태로 흔히
// 쓰이므로 타입을 StateNotifierProvider 등으로 바꾸지 않는다. 대신
// - 앱 시작 시: SharedPreferences에서 마지막 선택값을 읽어 ProviderScope
//   override로 초기 상태를 주입한다 (`navSectionOverrides`).
// - 변경 시: ProviderObserver(`NavSectionPersistenceObserver`)가 세
//   provider의 변경을 감지해 enum name 문자열로 저장한다(index 아님 —
//   enum에 항목이 추가돼도 기존 저장값이 안전).
//
// 계산/운용 로직과 무관한 UI 상태 저장이며 저장 실패 시에도 앱 동작에는
// 영향이 없다(기본값으로 시작할 뿐).

const _historySectionPrefsKey = 'nav.historySection';
const _operationsSectionPrefsKey = 'nav.operationsSection';
const _accountSectionPrefsKey = 'nav.accountSection';
const _operationsModePrefsKey = 'nav.operationsMode';
const _guidePrefsKey = 'nav.operatingGuide';

T? _enumFromName<T extends Enum>(List<T> values, String? name) {
  if (name == null) return null;
  for (final value in values) {
    if (value.name == name) return value;
  }
  return null;
}

/// 저장된 마지막 섹션 선택값으로 세 provider의 초기 상태를 복원하는
/// override 목록. main.dart의 ProviderScope(overrides:)에 전달한다.
List<Override> navSectionOverrides(SharedPreferences prefs) {
  final overrides = <Override>[];
  final guide = GuideProgress.restore(prefs.get(_guidePrefsKey));
  if (guide.hasPosition) {
    overrides.add(operatingGuideProgressProvider.overrideWith((ref) => guide));
  }

  final history = _enumFromName(
    HistorySection.values,
    prefs.getString(_historySectionPrefsKey),
  );
  if (history != null) {
    overrides.add(historySectionProvider.overrideWith((ref) => history));
  }

  final operations = _enumFromName(
    OperationsSection.values,
    prefs.getString(_operationsSectionPrefsKey),
  );
  if (operations != null) {
    overrides.add(operationsSectionProvider.overrideWith((ref) => operations));
  }

  final account = _enumFromName(
    AccountSection.values,
    prefs.getString(_accountSectionPrefsKey),
  );
  if (account != null) {
    overrides.add(accountSectionProvider.overrideWith((ref) => account));
  }

  final mode = _enumFromName(
    OperationsMode.values,
    prefs.getString(_operationsModePrefsKey),
  );
  if (mode != null) {
    overrides.add(operationsModeProvider.overrideWith((ref) => mode));
  }

  return overrides;
}

/// 세 섹션 provider의 변경을 감지해 SharedPreferences에 enum name으로
/// 저장한다. 저장 실패는 무시한다(UI 상태 지속성일 뿐, 앱 동작에 무영향).
class NavSectionPersistenceObserver extends ProviderObserver {
  NavSectionPersistenceObserver(this._prefs);

  final SharedPreferences _prefs;

  @override
  void didUpdateProvider(
    ProviderBase<Object?> provider,
    Object? previousValue,
    Object? newValue,
    ProviderContainer container,
  ) {
    if (provider == historySectionProvider) {
      if (newValue is HistorySection) {
        unawaited(_prefs.setString(_historySectionPrefsKey, newValue.name));
      }
    } else if (provider == operationsSectionProvider) {
      if (newValue is OperationsSection) {
        unawaited(_prefs.setString(_operationsSectionPrefsKey, newValue.name));
      }
    } else if (provider == accountSectionProvider) {
      if (newValue is AccountSection) {
        unawaited(_prefs.setString(_accountSectionPrefsKey, newValue.name));
      }
    } else if (provider == operationsModeProvider) {
      if (newValue is OperationsMode) {
        unawaited(_prefs.setString(_operationsModePrefsKey, newValue.name));
      }
    } else if (provider == operatingGuideProgressProvider &&
        newValue is GuideProgress) {
      unawaited(_prefs.setString(_guidePrefsKey, newValue.stored));
    }
  }
}
