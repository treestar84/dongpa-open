import 'package:flutter/material.dart';

// Router branch IDs stay stable for notifications and existing deep links.
const appTabLabels = ['오늘', '기록', '시세', '시장', '전략', '계좌', '설정'];
const primaryBranchIndices = [0, 3, 4, 1, 5];

class AppBottomNav extends StatelessWidget {
  const AppBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTap,
  });
  final int currentIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final branch = switch (currentIndex) {
      2 => 3,
      6 => 5,
      _ => currentIndex,
    };
    return NavigationBar(
      selectedIndex: primaryBranchIndices.indexOf(branch),
      onDestinationSelected: (index) => onTap(primaryBranchIndices[index]),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.today_outlined),
          selectedIcon: Icon(Icons.today),
          label: '오늘',
        ),
        NavigationDestination(
          icon: Icon(Icons.explore_outlined),
          selectedIcon: Icon(Icons.explore),
          label: '시장',
        ),
        NavigationDestination(
          icon: Icon(Icons.account_tree_outlined),
          selectedIcon: Icon(Icons.account_tree),
          label: '전략',
        ),
        NavigationDestination(
          icon: Icon(Icons.history_outlined),
          selectedIcon: Icon(Icons.history),
          label: '기록',
        ),
        NavigationDestination(
          icon: Icon(Icons.account_balance_wallet_outlined),
          selectedIcon: Icon(Icons.account_balance_wallet),
          label: '계좌',
        ),
      ],
    );
  }
}
