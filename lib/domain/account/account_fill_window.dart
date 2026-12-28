import '../../core/date_format.dart';
import '../../core/time.dart';

/// Both broker requests and the operating ledger use these inclusive civil
/// dates. A DST transition must not shorten or lengthen the 30-date window.
class AccountFillWindow {
  const AccountFillWindow._(this.first, this.last);

  factory AccountFillWindow.at(DateTime instant) {
    final et = toEt(instant.toUtc());
    final last = DateTime.utc(et.year, et.month, et.day);
    return AccountFillWindow._(last.subtract(const Duration(days: 29)), last);
  }

  final DateTime first;
  final DateTime last;
  String get fromDate => dateCompact(first);
  String get toDate => dateCompact(last);
  bool includes(DateTime day) => !day.isBefore(first) && !day.isAfter(last);
}
