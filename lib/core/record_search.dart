/// Local search. Every term must occur, but it can occur in a different
/// field. No query, identifier or search index is persisted.
class RecordSearch {
  RecordSearch(String query)
    : _terms = query
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((s) => s.isNotEmpty)
          .toSet();
  final Set<String> _terms;
  bool get isEmpty => _terms.isEmpty;

  bool matches(Iterable<String?> values) {
    if (isEmpty) return true;
    final fields = values
        .whereType<String>()
        .map((s) => s.toLowerCase())
        .toList();
    return _terms.every((word) => fields.any((s) => s.contains(word)));
  }
}
