import 'package:flutter/material.dart';

import '../operations/dongpa_rehearsal_card.dart';

/// Keep the rehearsal under the existing branch navigator and app lock.
/// The SQLite controller is constructed only after explicit navigation.
Future<void> openRehearsal(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const RehearsalPage()));

class RehearsalEntry extends StatelessWidget {
  const RehearsalEntry({super.key});

  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('today-rehearsal'),
    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    title: const Text('15거래일 연습'),
    subtitle: const Text('계좌 없이 합성 시세로 접수부터 정산까지 확인'),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => openRehearsal(context),
  );
}

class RehearsalPage extends StatelessWidget {
  const RehearsalPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('거래일 연습')),
    body: const SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.only(bottom: 32),
        child: DongpaRehearsalCard(),
      ),
    ),
  );
}
