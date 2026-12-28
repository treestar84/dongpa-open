import 'package:flutter/material.dart';

class AccountSearchField extends StatelessWidget {
  const AccountSearchField({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.hint,
    required this.onChange,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String label, hint;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) => TextField(
    key: fieldKey,
    controller: controller,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    textInputAction: TextInputAction.search,
    onChanged: (_) => onChange(),
    decoration: InputDecoration(
      labelText: label,
      helperText: hint,
      helperMaxLines: 4,
      prefixIcon: const Icon(Icons.search),
      suffixIcon: controller.text.isEmpty
          ? null
          : IconButton(
              tooltip: '$label 지우기',
              icon: const Icon(Icons.close),
              onPressed: () {
                controller.clear();
                onChange();
              },
            ),
    ),
  );
}
