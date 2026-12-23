import 'package:flutter/widgets.dart';

/// Inserts Unicode Word Joiner (U+2060) between adjacent Hangul syllables so
/// narrow multi-column cards wrap cleanly at spaces or punctuation (`·`, `/`)
/// instead of leaving single-syllable orphans (`강\n도`, `움직\n임`).
String preventKoreanOrphanWrap(String input) {
  if (input.length <= 1) return input;
  return input.replaceAllMapped(
    RegExp(r'([가-힣])(?=[가-힣])'),
    (m) => '${m[1]}\u2060',
  );
}

/// Keep the original string for accessibility and text-to-speech.
class KoreanText extends StatelessWidget {
  const KoreanText(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) =>
      Text(preventKoreanOrphanWrap(text), semanticsLabel: text, style: style);
}
