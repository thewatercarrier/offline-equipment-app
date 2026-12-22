/// An icon that shows which lab the device is in. The icon is picked from
/// the device NAME in the setup file; there is no hard-coded mapping by
/// device id. Unknown names get a general lab (atom) icon.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

IconData? _iconForName(String name) {
  final n = name.toLowerCase();
  bool has(List<String> words) => words.any(n.contains);
  if (has(['embedded', 'electronics', 'circuit'])) return Icons.memory_rounded;
  if (has(['3d', 'printer'])) return Icons.print_rounded;
  if (has(['basement'])) return Icons.stairs_rounded;
  return null;
}

class LabIcon extends StatelessWidget {
  final String name;
  final double size;
  const LabIcon(this.name, {super.key, this.size = 38});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    final icon = _iconForName(name);
    return Tooltip(
      message: name,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Surfaces.of(context).card,
          borderRadius: BorderRadius.circular(size * 0.32),
        ),
        alignment: Alignment.center,
        child: icon != null
            ? Icon(icon, size: size * 0.58, color: color)
            : CustomPaint(size: Size.square(size * 0.62), painter: _Atom(color)),
      ),
    );
  }
}

/// General lab icon: three orbits and a nucleus.
class _Atom extends CustomPainter {
  final Color color;
  _Atom(this.color);

  @override
  void paint(Canvas c, Size s) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s.width * 0.075;
    final m = s.center(Offset.zero);
    final r = Rect.fromCenter(center: Offset.zero, width: s.width * 0.98, height: s.width * 0.36);
    for (final angle in [0.0, math.pi / 3, 2 * math.pi / 3]) {
      c.save();
      c.translate(m.dx, m.dy);
      c.rotate(angle);
      c.drawOval(r, p);
      c.restore();
    }
    c.drawCircle(m, s.width * 0.08, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Atom old) => old.color != color;
}
