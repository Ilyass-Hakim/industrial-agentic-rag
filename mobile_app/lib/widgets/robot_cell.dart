import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/app_theme.dart';

/// A 3D industrial robot arm that moves a crate between two stations inside a
/// marked safety cell, drawn face by face on a canvas. Drag to turn around it.
/// Still when the system asks for reduced motion.
class RobotCell extends StatefulWidget {
  const RobotCell({super.key, this.showReadout = true});

  /// Shows the joint angles under the robot, like an operator screen.
  final bool showReadout;

  @override
  State<RobotCell> createState() => _RobotCellState();
}

class _RobotCellState extends State<RobotCell> with SingleTickerProviderStateMixin {
  final _view = _View();
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  bool _dragging = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      if (_ticker.isActive) _ticker.stop();
      _view.time = 2.6;
      _view.changed();
    } else if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _view.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    final seconds = (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    final step = seconds.clamp(0.0, 0.1);
    if (!_dragging) _view.yaw += step * 0.12;
    _view.time += step;
    _view.changed();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      image: true,
      label: 'Bras robotisé industriel en 3D, qui déplace une caisse entre deux postes',
      child: MouseRegion(
        cursor: _dragging ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
        child: GestureDetector(
          onPanStart: (_) => setState(() => _dragging = true),
          onPanUpdate: (details) {
            _view.yaw -= details.delta.dx * 0.01;
            _view.pitch = (_view.pitch + details.delta.dy * 0.004).clamp(0.12, 0.75);
            _view.changed();
          },
          onPanEnd: (_) => setState(() => _dragging = false),
          onPanCancel: () => setState(() => _dragging = false),
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size.infinite,
              painter: _CellPainter(_view, _CellColors.of(c), showReadout: widget.showReadout),
            ),
          ),
        ),
      ),
    );
  }
}

class _View extends ChangeNotifier {
  double time = 0;
  double yaw = 0.6;
  double pitch = 0.36;

  void changed() => notifyListeners();
}

class _CellColors {
  const _CellColors({
    required this.grid,
    required this.shadow,
    required this.crate,
    required this.readout,
  });

  factory _CellColors.of(AppPalette c) => _CellColors(
        grid: c.isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE2E2E2),
        shadow: c.isDark ? Colors.white.withValues(alpha: 0.07) : Colors.black.withValues(alpha: 0.12),
        crate: AppPalette.yellow,
        readout: c.muted,
      );

  final Color grid;
  final Color shadow;
  final Color crate;
  final Color readout;

  static const orange = Color(0xFFEE6A1F);
  static const graphite = Color(0xFF343A40);
  static const steel = Color(0xFFA0A8B0);
  static const station = Color(0xFF586068);
  static const stripe = Color(0xFFF5B301);
  static const stripeDark = Color(0xFF191919);

  @override
  bool operator ==(Object other) =>
      other is _CellColors &&
      other.grid == grid &&
      other.shadow == shadow &&
      other.crate == crate &&
      other.readout == readout;

  @override
  int get hashCode => Object.hash(grid, shadow, crate, readout);
}

class _V {
  const _V(this.x, this.y, this.z);

  final double x, y, z;

  _V operator +(_V o) => _V(x + o.x, y + o.y, z + o.z);
  _V operator -(_V o) => _V(x - o.x, y - o.y, z - o.z);
  _V operator *(double s) => _V(x * s, y * s, z * s);

  double dot(_V o) => x * o.x + y * o.y + z * o.z;
  _V cross(_V o) => _V(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);

  _V normalized() {
    final length = math.sqrt(dot(this));
    return length == 0 ? this : this * (1 / length);
  }
}

/// An origin and three unit axes, moved joint by joint along the arm.
class _Frame {
  const _Frame(this.origin, this.x, this.y, this.z);

  static const world = _Frame(_V(0, 0, 0), _V(1, 0, 0), _V(0, 1, 0), _V(0, 0, 1));

  final _V origin, x, y, z;

  _V vec(double a, double b, double c) => x * a + y * b + z * c;
  _V point(double a, double b, double c) => origin + vec(a, b, c);

  _Frame translate(double a, double b, double c) => _Frame(point(a, b, c), x, y, z);

  _Frame rotateY(double angle) {
    final cos = math.cos(angle), sin = math.sin(angle);
    return _Frame(origin, vec(cos, 0, -sin), y, vec(sin, 0, cos));
  }

  _Frame rotateZ(double angle) {
    final cos = math.cos(angle), sin = math.sin(angle);
    return _Frame(origin, vec(cos, sin, 0), vec(-sin, cos, 0), z);
  }

  _Frame aligned() => _Frame(origin, _Frame.world.x, _Frame.world.y, _Frame.world.z);
}

class _Face {
  const _Face(this.points, this.color);

  final List<_V> points;
  final Color color;
}

class _Key {
  const _Key(this.yaw, this.reach, this.height, this.grip, this.seconds);

  final double yaw, reach, height, grip, seconds;
}

class _Pose {
  const _Pose(this.yaw, this.reach, this.height, this.grip, this.cycle, this.step);

  final double yaw, reach, height, grip;
  final int cycle, step;
}

/// The robot, its two stations and the crate at a given time.
class _Scene {
  static const shoulderHeight = 0.95;
  static const upperArm = 1.05;
  static const forearm = 0.95;
  static const tool = 0.42;
  static const offset = 0.16;
  static const stationTop = 0.42;
  static const reach = 1.3;
  static const pickYaw = -55 * math.pi / 180;
  static const placeYaw = 55 * math.pi / 180;
  static const high = 0.95;
  static const low = stationTop + 0.22;

  static const keys = [
    _Key(pickYaw, reach, high, 0, 0.9),
    _Key(pickYaw, reach, low, 0, 0.35),
    _Key(pickYaw, reach, low, 1, 0.6),
    _Key(pickYaw, reach, high, 1, 1.5),
    _Key(placeYaw, reach, high, 1, 0.9),
    _Key(placeYaw, reach, low, 1, 0.35),
    _Key(placeYaw, reach, low, 0, 0.6),
    _Key(placeYaw, reach, high, 0, 0),
  ];

  static double _ease(double t) => t * t * (3 - 2 * t);

  /// Where the gripper should be; every other cycle the crate goes back.
  static _Pose pose(double time) {
    final total = keys.fold<double>(0, (sum, key) => sum + key.seconds);
    final cycle = (time / total).floor();
    final local = time - cycle * total;
    final flip = cycle.isOdd ? -1.0 : 1.0;
    var start = 0.0;
    for (var i = 0; i < keys.length; i++) {
      final key = keys[i];
      if (local < start + key.seconds || i == keys.length - 1) {
        final next = i + 1 < keys.length ? keys[i + 1] : key;
        final s = key.seconds > 0 ? _ease(((local - start) / key.seconds).clamp(0.0, 1.0)) : 1.0;
        double mix(double a, double b) => a + (b - a) * s;
        return _Pose(
          flip * mix(key.yaw, next.yaw),
          mix(key.reach, next.reach),
          mix(key.height, next.height),
          mix(key.grip, next.grip),
          cycle,
          i,
        );
      }
      start += key.seconds;
    }
    final last = keys.last;
    return _Pose(flip * last.yaw, last.reach, last.height, last.grip, cycle, keys.length - 1);
  }

  /// Shoulder angle from vertical and elbow angle, for the wrist above a point.
  static (double, double) solve(double reach, double height) {
    final wx = reach, wy = height + tool - shoulderHeight;
    final distance = math.min(math.sqrt(wx * wx + wy * wy), upperArm + forearm - 0.001);
    final cosine = (distance * distance - upperArm * upperArm - forearm * forearm) / (2 * upperArm * forearm);
    final elbow = math.acos(cosine.clamp(-1.0, 1.0));
    final toWrist = math.atan2(wx, wy);
    final bend = math.atan2(forearm * math.sin(elbow), upperArm + forearm * math.cos(elbow));
    return (toWrist - bend, elbow);
  }

  static void box(_Frame f, _V center, _V size, Color color, List<_Face> faces) {
    final hx = size.x / 2, hy = size.y / 2, hz = size.z / 2;
    _V corner(int sx, int sy, int sz) => f.point(center.x + sx * hx, center.y + sy * hy, center.z + sz * hz);
    void quad(_V a, _V b, _V c, _V d) => faces.add(_Face([a, b, c, d], color));
    quad(corner(1, -1, -1), corner(1, 1, -1), corner(1, 1, 1), corner(1, -1, 1));
    quad(corner(-1, -1, 1), corner(-1, 1, 1), corner(-1, 1, -1), corner(-1, -1, -1));
    quad(corner(-1, 1, -1), corner(-1, 1, 1), corner(1, 1, 1), corner(1, 1, -1));
    quad(corner(-1, -1, 1), corner(-1, -1, -1), corner(1, -1, -1), corner(1, -1, 1));
    quad(corner(-1, -1, 1), corner(1, -1, 1), corner(1, 1, 1), corner(-1, 1, 1));
    quad(corner(1, -1, -1), corner(-1, -1, -1), corner(-1, 1, -1), corner(1, 1, -1));
  }

  /// A cylinder along the local y axis, or along the local z axis.
  static void cylinder(
    _Frame f,
    _V center,
    double radius,
    double length,
    Color color,
    List<_Face> faces, {
    bool alongZ = false,
    int sides = 18,
  }) {
    _V at(double u, double w, double h) => alongZ
        ? f.point(center.x + u, center.y + w, center.z + h)
        : f.point(center.x + u, center.y + h, center.z + w);
    final ring = [
      for (var k = 0; k < sides; k++)
        (math.cos(2 * math.pi * k / sides) * radius, math.sin(2 * math.pi * k / sides) * radius),
    ];
    final h0 = -length / 2, h1 = length / 2;
    for (var k = 0; k < sides; k++) {
      final (u0, w0) = ring[k];
      final (u1, w1) = ring[(k + 1) % sides];
      final side = [at(u0, w0, h0), at(u1, w1, h0), at(u1, w1, h1), at(u0, w0, h1)];
      faces.add(_Face(alongZ ? side : side.reversed.toList(), color));
    }
    final top = [for (final (u, w) in ring) at(u, w, h1)];
    final bottom = [for (final (u, w) in ring) at(u, w, h0)].reversed.toList();
    faces.add(_Face(alongZ ? top : top.reversed.toList(), color));
    faces.add(_Face(alongZ ? bottom : bottom.reversed.toList(), color));
  }

  /// All the faces, and the joint angles in degrees.
  static (List<_Face>, List<double>) build(double time, Color crate) {
    final now = pose(time);
    final faces = <_Face>[];
    const world = _Frame.world;
    cylinder(world, const _V(0, 0.06, 0), 0.62, 0.12, _CellColors.graphite, faces);
    cylinder(world, const _V(0, 0.3, 0), 0.4, 0.36, _CellColors.graphite, faces);

    final base = world.translate(0, 0.48, 0).rotateY(now.yaw);
    cylinder(base, const _V(0, 0.08, 0), 0.42, 0.16, _CellColors.orange, faces);
    box(base, const _V(0, 0.32, 0), const _V(0.56, 0.34, 0.6), _CellColors.orange, faces);

    final (shoulderAngle, elbowAngle) = solve(now.reach, now.height);
    final shoulder = base.translate(0, shoulderHeight - 0.48, 0);
    cylinder(shoulder, const _V(0, 0, 0.36), 0.2, 0.14, _CellColors.graphite, faces, alongZ: true);
    final arm = shoulder.rotateZ(-shoulderAngle);
    box(arm, const _V(0, upperArm / 2, offset), const _V(0.24, upperArm + 0.2, 0.22), _CellColors.orange, faces);
    final elbow = arm.translate(0, upperArm, 0);
    cylinder(elbow, const _V(0, 0, offset), 0.17, 0.42, _CellColors.graphite, faces, alongZ: true);
    final fore = elbow.rotateZ(-elbowAngle);
    box(fore, const _V(0, forearm / 2, offset), const _V(0.18, forearm + 0.12, 0.2), _CellColors.orange, faces);
    final wrist = fore.translate(0, forearm, offset);
    cylinder(wrist, const _V(0, 0, 0), 0.12, 0.26, _CellColors.graphite, faces, alongZ: true);

    final hand = wrist.aligned().rotateY(now.yaw);
    cylinder(hand, const _V(0, -0.12, 0), 0.09, 0.2, _CellColors.steel, faces);
    box(hand, const _V(0, -0.25, 0), const _V(0.12, 0.05, 0.32), _CellColors.steel, faces);
    final gap = 0.16 - 0.05 * now.grip;
    for (final side in const [-1.0, 1.0]) {
      box(hand, _V(0, -0.36, side * gap), const _V(0.08, 0.2, 0.04), _CellColors.steel, faces);
    }

    for (final yaw in const [pickYaw, placeYaw]) {
      final station = world.rotateY(yaw).translate(reach, 0, offset);
      box(station, const _V(0, stationTop / 2, 0), const _V(0.42, stationTop, 0.42), _CellColors.station, faces);
    }

    final holding = now.grip > 0.5 && now.step >= 2 && now.step <= 5;
    final _Frame crateFrame;
    if (holding) {
      crateFrame = hand.translate(0, -0.44, 0);
    } else {
      final from = now.cycle.isEven ? pickYaw : placeYaw;
      final to = now.cycle.isEven ? placeYaw : pickYaw;
      final yaw = now.step >= 6 ? to : from;
      crateFrame = world.rotateY(yaw).translate(reach, stationTop + 0.11, offset);
    }
    box(crateFrame, const _V(0, 0, 0), const _V(0.24, 0.22, 0.24), crate, faces);

    const degrees = 180 / math.pi;
    return (faces, [now.yaw * degrees, shoulderAngle * degrees, elbowAngle * degrees]);
  }
}

class _CellPainter extends CustomPainter {
  _CellPainter(this.view, this.colors, {required this.showReadout}) : super(repaint: view);

  final _View view;
  final _CellColors colors;
  final bool showReadout;

  static final _light = const _V(-0.5, 0.9, 0.6).normalized();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const target = _V(0, 0.95, 0);
    const distance = 6.2;
    final eye = target +
        _V(
          distance * math.cos(view.pitch) * math.sin(view.yaw),
          distance * math.sin(view.pitch),
          distance * math.cos(view.pitch) * math.cos(view.yaw),
        );
    final forward = (target - eye).normalized();
    final right = forward.cross(const _V(0, 1, 0)).normalized();
    final up = right.cross(forward);
    canvas.clipRect(Offset.zero & size);
    var minX = double.infinity, maxX = -double.infinity, minY = double.infinity, maxY = -double.infinity;
    for (final (spread, height) in const [(1.75, 0.0), (1.75, 0.45), (1.0, 2.15)]) {
      for (final (sx, sz) in const [(-1.0, -1.0), (-1.0, 1.0), (1.0, -1.0), (1.0, 1.0)]) {
        final relative = _V(sx * spread, height, sz * spread) - eye;
        final depth = math.max(relative.dot(forward), 0.01);
        final x = relative.dot(right) / depth, y = -relative.dot(up) / depth;
        minX = math.min(minX, x);
        maxX = math.max(maxX, x);
        minY = math.min(minY, y);
        maxY = math.max(maxY, y);
      }
    }
    const margin = 14.0;
    final reserved = showReadout ? 20.0 : 0.0;
    final availableWidth = math.max(size.width - 2 * margin, 1.0);
    final availableHeight = math.max(size.height - 2 * margin - reserved, 1.0);
    final focal = math.min(availableWidth / (maxX - minX), availableHeight / (maxY - minY));
    final cx = size.width / 2 - focal * (minX + maxX) / 2;
    final cy = margin + availableHeight / 2 - focal * (minY + maxY) / 2;

    Offset project(_V p) {
      final relative = p - eye;
      final depth = math.max(relative.dot(forward), 0.01);
      return Offset(cx + relative.dot(right) * focal / depth, cy - relative.dot(up) * focal / depth);
    }

    Path polygon(Iterable<_V> points) {
      final path = Path();
      var first = true;
      for (final point in points) {
        final o = project(point);
        if (first) {
          path.moveTo(o.dx, o.dy);
          first = false;
        } else {
          path.lineTo(o.dx, o.dy);
        }
      }
      return path..close();
    }

    final grid = Paint()
      ..color = colors.grid
      ..strokeWidth = 1;
    for (var k = -8; k <= 8; k++) {
      canvas.drawLine(project(_V(k * 0.25, 0, -2)), project(_V(k * 0.25, 0, 2)), grid);
      canvas.drawLine(project(_V(-2, 0, k * 0.25)), project(_V(2, 0, k * 0.25)), grid);
    }

    const half = 1.75, band = 0.1, count = 28;
    final stripe = Paint()..isAntiAlias = true;
    for (var side = 0; side < 4; side++) {
      _V corner(double t, double r) => switch (side) {
            0 => _V(t, 0.001, r),
            1 => _V(r, 0.001, -t),
            2 => _V(-t, 0.001, -r),
            _ => _V(-r, 0.001, t),
          };
      for (var k = 0; k < count; k++) {
        final t0 = -half + 2 * half * k / count, t1 = -half + 2 * half * (k + 1) / count;
        stripe.color = k.isEven ? _CellColors.stripe : _CellColors.stripeDark;
        canvas.drawPath(
          polygon([corner(t0, half - band), corner(t1, half - band), corner(t1, half), corner(t0, half)]),
          stripe,
        );
      }
    }

    canvas.drawPath(
      polygon([for (var i = 0; i < 40; i++) _V(math.cos(i * math.pi / 20) * 0.9, 0, math.sin(i * math.pi / 20) * 0.9)]),
      Paint()..color = colors.shadow,
    );

    final (faces, joints) = _Scene.build(view.time, colors.crate);
    final visible = <(double, Path, Color)>[];
    for (final face in faces) {
      final p = face.points;
      final normal = (p[1] - p[0]).cross(p[2] - p[0]).normalized();
      final center = (p[0] + p[1] + p[2]) * (1 / 3);
      if (normal.dot(eye - center) <= 0) continue;
      var depth = 0.0;
      for (final point in p) {
        depth += (point - eye).dot(forward);
      }
      final light = 0.42 + 0.62 * math.max(0.0, normal.dot(_light));
      final color = Color.from(
        alpha: 1,
        red: (face.color.r * light).clamp(0.0, 1.0),
        green: (face.color.g * light).clamp(0.0, 1.0),
        blue: (face.color.b * light).clamp(0.0, 1.0),
      );
      visible.add((depth / p.length, polygon(p), color));
    }
    visible.sort((a, b) => b.$1.compareTo(a.$1));
    final fill = Paint();
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..strokeJoin = StrokeJoin.round;
    for (final (_, path, color) in visible) {
      canvas.drawPath(path, fill..color = color);
      canvas.drawPath(path, edge..color = color);
    }

    if (showReadout) {
      final text = TextPainter(
        text: TextSpan(
          text: 'J1 ${_angle(joints[0])}   J2 ${_angle(joints[1])}   J3 ${_angle(joints[2])}',
          style: TextStyle(fontFamily: AppFonts.mono, fontSize: 11, color: colors.readout),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);
      text.paint(canvas, Offset((size.width - text.width) / 2, size.height - text.height - 4));
      text.dispose();
    }
  }

  static String _angle(double value) {
    final rounded = value.round();
    return '${rounded >= 0 ? '+' : '−'}${rounded.abs().toString().padLeft(2, '0')}°';
  }

  @override
  bool shouldRepaint(_CellPainter oldDelegate) =>
      oldDelegate.view != view || oldDelegate.colors != colors || oldDelegate.showReadout != showReadout;
}
