import 'package:timezone/timezone.dart' as tz;

const _etZoneId = 'America/New_York';

tz.Location get etZone => tz.getLocation(_etZoneId);

DateTime nowEt() => tz.TZDateTime.now(etZone);

DateTime toEt(DateTime utc) => tz.TZDateTime.from(utc, etZone);

DateTime etToday() {
  final now = nowEt();
  return DateTime(now.year, now.month, now.day);
}

bool isSameEtDay(DateTime a, DateTime b) {
  final etA = toEt(a);
  final etB = toEt(b);
  return etA.year == etB.year && etA.month == etB.month && etA.day == etB.day;
}
