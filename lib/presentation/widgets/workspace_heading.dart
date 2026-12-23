import 'package:flutter/material.dart';

/// A single readable hierarchy for purpose-led workspaces.
class WorkspaceHeading extends StatelessWidget {
  const WorkspaceHeading({
    super.key,
    required this.title,
    this.description,
    this.action,
  });
  final String title;
  final String? description;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final heading = Text(
              title,
              style: Theme.of(context).textTheme.headlineMedium,
            );
            final scale = MediaQuery.textScalerOf(context).scale(24) / 24;
            if (action != null && constraints.maxWidth < 326 * scale) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [heading, ?action],
              );
            }
            return Row(
              children: [
                Expanded(child: heading),
                ?action,
              ],
            );
          },
        ),
        if (description != null) ...[
          const SizedBox(height: 8),
          Text(description!, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ],
    ),
  );
}
