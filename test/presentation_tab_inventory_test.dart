import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('current bottom tabs match lib/presentation tab widgets', () {
    final presentation = Directory('lib/presentation');
    final bottomNav = File('lib/presentation/shell/app_bottom_nav.dart');

    expect(
      presentation.existsSync(),
      isTrue,
      reason: 'Current tab widgets must live under lib/presentation.',
    );
    expect(
      bottomNav.existsSync(),
      isTrue,
      reason: 'Current bottom-tab labels must be defined in AppBottomNav.',
    );

    final tabs = _readPresentationTabs(presentation);
    expect(
      tabs
          .where((tab) => !_embeddedTabWidgets.contains(tab.widget))
          .map((tab) => tab.widget),
      [
        'TodayTab',
        'MarketTab',
        'MarketSignalsTab',
        'OperationsTab',
        'ReviewTab',
        'AccountTab',
        'SettingsTab',
      ],
      reason:
          'This is the complete current tab widget inventory from lib/presentation.',
    );

    final labels = _readBottomNavigationLabels(bottomNav);
    expect(labels, ['오늘', '시장', '전략', '기록', '계좌']);
    expect(
      labels,
      hasLength(5),
      reason: 'Five purposes group legacy routes and embedded workspaces.',
    );
    expect(
      tabs.map((tab) => tab.widget),
      contains('HistoryAuditTab'),
      reason: 'Audit remains embedded under the strategy tab.',
    );
  });
}

List<_PresentationTab> _readPresentationTabs(Directory presentation) {
  final tabs = <_PresentationTab>[];

  final files =
      presentation
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('_tab.dart'))
          .toList()
        ..sort((left, right) => left.path.compareTo(right.path));

  for (final file in files) {
    final source = file.readAsStringSync();
    final classMatch = RegExp(
      r'class\s+(\w+Tab)\s+extends\s+',
    ).firstMatch(source);
    if (classMatch == null) continue;

    tabs.add(_PresentationTab(widget: classMatch.group(1)!, path: file.path));
  }

  tabs.sort((left, right) {
    final leftIndex = _expectedTabOrder.indexOf(left.widget);
    final rightIndex = _expectedTabOrder.indexOf(right.widget);
    return leftIndex.compareTo(rightIndex);
  });

  return tabs;
}

List<String> _readBottomNavigationLabels(File shell) {
  final source = shell.readAsStringSync();
  return RegExp(
    r"NavigationDestination\([\s\S]*?label:\s*'([^']+)'",
  ).allMatches(source).map((match) => match.group(1)!).toList();
}

const _expectedTabOrder = [
  'TodayTab',
  'DashboardTab',
  'MarketTab',
  'MarketSignalsTab',
  'IndicatorsTab',
  'MacroTab',
  'OperationsTab',
  'ReviewTab',
  'MarketReadingTab',
  'HistoryAuditTab',
  'AccountTab',
  'SettingsTab',
];

const _embeddedTabWidgets = {
  'HistoryAuditTab',
  'DashboardTab',
  'MarketReadingTab',
  'IndicatorsTab',
  'MacroTab',
};

class _PresentationTab {
  const _PresentationTab({required this.widget, required this.path});

  final String widget;
  final String path;
}
