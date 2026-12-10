import 'package:flutter/material.dart';

/// Visual teardrop marker rendered cleanly on the street map.
class StreetMapPinMarker extends StatelessWidget {
  final int number;
  final Color color;
  final bool selected;

  const StreetMapPinMarker({
    super.key,
    required this.number,
    required this.color,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _TeardropMarkerPainter(
        color: color,
        selected: selected,
      ),
      child: Align(
        alignment: const Alignment(0, -0.25),
        child: Text(
          '$number',
          style: TextStyle(
            color: Colors.white,
            fontSize: selected ? 12 : 10.5,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

class _TeardropMarkerPainter extends CustomPainter {
  final Color color;
  final bool selected;

  const _TeardropMarkerPainter({
    required this.color,
    required this.selected,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final tip = Offset(size.width / 2, size.height);
    final radius = size.width * (selected ? 0.42 : 0.38);
    final headCenter = Offset(size.width / 2, radius + 3);

    if (selected) {
      canvas.drawCircle(
        headCenter,
        radius + 5,
        Paint()..color = color.withValues(alpha: 0.28),
      );
    }

    canvas.drawOval(
      Rect.fromCenter(center: tip.translate(0, -1), width: 12, height: 4),
      Paint()..color = Colors.black.withValues(alpha: 0.25),
    );

    final pinPath = Path()
      ..moveTo(tip.dx, tip.dy - 1)
      ..quadraticBezierTo(
        headCenter.dx - radius,
        headCenter.dy + radius * 0.6,
        headCenter.dx - radius,
        headCenter.dy,
      )
      ..arcToPoint(
        Offset(headCenter.dx + radius, headCenter.dy),
        radius: Radius.circular(radius),
        clockwise: true,
      )
      ..quadraticBezierTo(
        headCenter.dx + radius,
        headCenter.dy + radius * 0.6,
        tip.dx,
        tip.dy - 1,
      )
      ..close();

    canvas.drawPath(pinPath, Paint()..color = color);
    canvas.drawPath(
      pinPath,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _TeardropMarkerPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.selected != selected;
  }
}

class MapHudPill extends StatelessWidget {
  final bool isDark;
  final IconData icon;
  final Color iconColor;
  final String label;

  const MapHudPill({
    super.key,
    required this.isDark,
    required this.icon,
    required this.iconColor,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: (isDark ? const Color(0xFF0F172A) : Colors.white)
            .withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 6,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: iconColor),
          const SizedBox(width: 5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 165),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class MapRoundIconBtn extends StatelessWidget {
  final bool isDark;
  final bool highlighted;
  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  const MapRoundIconBtn({
    super.key,
    required this.isDark,
    this.highlighted = false,
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: highlighted
          ? scheme.primary
          : (isDark ? const Color(0xE60F172A) : const Color(0xEBFFFFFF)),
      shape: const CircleBorder(),
      elevation: 2,
      child: IconButton(
        tooltip: tooltip,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        padding: EdgeInsets.zero,
        iconSize: 18,
        color: highlighted ? scheme.onPrimary : scheme.onSurface,
        icon: Icon(icon),
        onPressed: onTap,
      ),
    );
  }
}

class PlaceMiniTag extends StatelessWidget {
  final String label;
  final Color color;

  const PlaceMiniTag({
    super.key,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
