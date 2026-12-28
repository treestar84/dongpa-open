import 'package:flutter/material.dart';

/// Motion communicates a control or disclosure changing state, never a price.
abstract final class DsMotion {
  static const response = Duration(milliseconds: 140);
  static const reveal = Duration(milliseconds: 220);
  static const curve = Curves.easeOutCubic;

  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.accessibleNavigationOf(context);

  static Duration duration(BuildContext context, Duration value) =>
      reduced(context) ? Duration.zero : value;

  static AnimationStyle sheet(BuildContext context) => reduced(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(duration: reveal, reverseDuration: response);
}

/// Read-only details expand in place, preserving the user's scroll context.
class DsReveal extends StatelessWidget {
  const DsReveal({super.key, required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final content = visible ? child : const SizedBox(width: double.infinity);
    // A zero-duration AnimatedSize can invalidate itself during layout when
    // asynchronous details change height. Skip its render object entirely.
    if (DsMotion.reduced(context)) return content;
    return AnimatedSize(
      duration: DsMotion.reveal,
      reverseDuration: DsMotion.response,
      curve: DsMotion.curve,
      alignment: Alignment.topCenter,
      child: content,
    );
  }
}
