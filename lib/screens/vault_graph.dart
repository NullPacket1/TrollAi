import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/note_links.dart';

/// Notes as glowing nodes on a circle, joined by their [[wikilinks]].
class VaultGraph extends StatelessWidget {
  const VaultGraph({super.key, required this.notes, required this.onOpen});
  final Map<String, String> notes;
  final void Function(String name) onOpen;

  @override
  Widget build(BuildContext context) {
    final names = notes.keys.toList()..sort();
    final color = Theme.of(context).colorScheme.primary;
    return InteractiveViewer(
      maxScale: 4,
      child: LayoutBuilder(builder: (context, box) {
        final center = Offset(box.maxWidth / 2, box.maxHeight / 2);
        final radius = math.max(0.0, math.min(box.maxWidth, box.maxHeight) / 2 - 60);
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeOutBack,
          builder: (context, t, _) {
            final points = <String, Offset>{
              for (var i = 0; i < names.length; i++)
                names[i]: center + Offset.fromDirection(2 * math.pi * i / names.length - math.pi / 2, radius * t),
            };
            return Stack(children: [
              Positioned.fill(child: CustomPaint(painter: _Links(notes, points, color))),
              for (final name in names)
                Positioned(
                  left: points[name]!.dx - 45,
                  top: points[name]!.dy - 10,
                  width: 90,
                  child: GestureDetector(
                    onTap: () => onOpen(name),
                    child: Column(children: [
                      Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          boxShadow: [BoxShadow(color: color.withValues(alpha: .7), blurRadius: 16)],
                        ),
                      ),
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                    ]),
                  ),
                ),
            ]);
          },
        );
      }),
    );
  }
}

class _Links extends CustomPainter {
  _Links(this.notes, this.points, this.color);
  final Map<String, String> notes;
  final Map<String, Offset> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: .35)
      ..strokeWidth = 1.5;
    for (final entry in points.entries) {
      for (final target in wikiLinks(notes[entry.key] ?? '')) {
        final end = points[target];
        if (end != null) canvas.drawLine(entry.value, end, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Links old) => true;
}
