/// `YYYY-MM-DD` 형식으로 날짜를 포맷한다. 여러 파일에 복붙되어 있던
/// `_dateStr`/`_formatDate`/`_date`/`_dateKey` 계열 헬퍼를 통합한 것.
String dateDash(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// `YYYYMMDD` 형식으로 날짜를 포맷한다. 여러 파일에 복붙되어 있던
/// `_dateStr`/`_ymd` 계열 헬퍼를 통합한 것.
String dateCompact(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

String hourMinute(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

// TZDateTime.toLocal() uses the timezone package's local location, which can
// differ from the phone. Reconstruct the same instant using the device clock.
DateTime deviceLocalTime(DateTime time) =>
    DateTime.fromMicrosecondsSinceEpoch(time.microsecondsSinceEpoch);

String localMinuteStamp(DateTime time) {
  final local = deviceLocalTime(time);
  return '${dateDash(local)} ${hourMinute(local)}';
}

String displayTradingDate(String? raw) {
  if (raw == null || raw.isEmpty) return '미확인';
  if (RegExp(r'^\d{8}$').hasMatch(raw)) {
    return '${raw.substring(0, 4)}-${raw.substring(4, 6)}-${raw.substring(6)}';
  }
  return raw;
}
