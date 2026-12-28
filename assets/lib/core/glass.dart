import 'dart:ui';

import 'package:flutter/material.dart';

/// Frosted panel with a soft top highlight.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius = 20});
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final border = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: border,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: border,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: dark ? .10 : .75),
                Colors.white.withValues(alpha: dark ? .04 : .50),
              ],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: dark ? .12 : .90)),
          ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}

/// Colour wash behind the glass, so the blur has something to show.
class Wallpaper extends StatelessWidget {
  const Wallpaper({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF1B2233), Color(0xFF1E1E1E), Color(0xFF241C30)]
              : const [Color(0xFFDDEBFF), Color(0xFFF5F5F7), Color(0xFFF1E4FA)],
        ),
      ),
      child: child,
    );
  }
}

/// Grows on mouse hover and shrinks on press, with a spring-like overshoot.
class SpringTap extends StatefulWidget {
  const SpringTap({super.key, required this.child});
  final Widget child;

  @override
  State<SpringTap> createState() => _SpringTapState();
}

class _SpringTapState extends State<SpringTap> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Listener(
          onPointerDown: (_) => setState(() => _down = true),
          onPointerUp: (_) => setState(() => _down = false),
          onPointerCancel: (_) => setState(() => _down = false),
          child: AnimatedScale(
            scale: _down ? .96 : _hover ? 1.02 : 1,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            child: widget.child,
          ),
        ),
      );
}

/// Fades and lifts a new item in once. Old items appear without motion.
class Appear extends StatefulWidget {
  const Appear({super.key, required this.createdAt, required this.child});
  final DateTime createdAt;
  final Widget child;

  @override
  State<Appear> createState() => _AppearState();
}

class _AppearState extends State<Appear> {
  late final bool _fresh = DateTime.now().difference(widget.createdAt).inSeconds < 2;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: _fresh ? 0 : 1, end: 1),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) => Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(0, 12 * (1 - t)), child: child),
        ),
        child: widget.child,
      );
}
