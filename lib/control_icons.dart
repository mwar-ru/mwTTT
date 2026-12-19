import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'controls.dart';

/// Палитра кнопок Xbox — цвета соответствуют фирменным.
const Color kXboxAColor = Color(0xFF3DBE2B);
const Color kXboxBColor = Color(0xFFE74C3C);
const Color kXboxXColor = Color(0xFF0EA5E9);
const Color kXboxYColor = Color(0xFFF5C026);

/// Палитра кнопок PlayStation — приглушённые пастельные тона,
/// как на реальных контроллерах DualShock.
const Color kPsCrossColor = Color(0xFF7B96C7);
const Color kPsCircleColor = Color(0xFFF05A6E);
const Color kPsSquareColor = Color(0xFFE88BC7);
const Color kPsTriangleColor = Color(0xFF4CAF9D);

/// Нейтральный цвет клавиатуры и крестовины.
const Color kNeutralKeyColor = Color(0xFF4B5563);
const Color kNeutralKeyFg = Color(0xFFE5E7EB);

/// Цвет обводки и подписи пиктограммы.
const Color kIconStroke = Color(0xFF9CA3AF);

/// Рисует одну кнопку управления в виде пиктограммы.
///
/// Глифы рисуются вектором, а не растровыми картинками: набор
/// асимметричен по форме (круглые кнопки Xbox против контурных
/// символов PlayStation), поэтому каждый случай обрабатывается
/// отдельно.
class ControlIconPainter extends CustomPainter {
  const ControlIconPainter(this.icon, {this.wide = false});

  final ControlIcon icon;

  /// Широкая кнопка (View, Menu, Share, Options) вместо круглой.
  final bool wide;

  @override
  void paint(Canvas canvas, Size size) {
    switch (icon) {
      case ControlIcon.arrows:
        _paintArrows(canvas, size);
      case ControlIcon.dpad:
        _paintDpad(canvas, size);
      case ControlIcon.keyEnter:
        _paintKey(canvas, size, '\u21B5');
      case ControlIcon.keyR:
        _paintKey(canvas, size, 'R');
      case ControlIcon.keyM:
        _paintKey(canvas, size, 'M');
      case ControlIcon.xboxA:
        _paintRoundButton(canvas, size, 'A', kXboxAColor);
      case ControlIcon.xboxB:
        _paintRoundButton(canvas, size, 'B', kXboxBColor);
      case ControlIcon.xboxX:
        _paintRoundButton(canvas, size, 'X', kXboxXColor);
      case ControlIcon.xboxY:
        _paintRoundButton(canvas, size, 'Y', kXboxYColor);
      case ControlIcon.xboxView:
        _paintWideButton(canvas, size, _drawViewGlyph);
      case ControlIcon.xboxMenu:
        _paintWideButton(canvas, size, _drawMenuGlyph);
      case ControlIcon.psCross:
        _paintPsSymbol(canvas, size, kPsCrossColor, _drawCross);
      case ControlIcon.psCircle:
        _paintPsSymbol(canvas, size, kPsCircleColor, _drawCircle);
      case ControlIcon.psSquare:
        _paintPsSymbol(canvas, size, kPsSquareColor, _drawSquare);
      case ControlIcon.psTriangle:
        _paintPsSymbol(canvas, size, kPsTriangleColor, _drawTriangle);
      case ControlIcon.psShare:
        _paintWideButton(canvas, size, _drawShareGlyph);
      case ControlIcon.psOptions:
        _paintWideButton(canvas, size, _drawOptionsGlyph);
    }
  }

  // --- Базовые примитивы рисования ---

  void _paintArrows(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = kNeutralKeyFg
      ..style = PaintingStyle.fill;
    final cx = size.width / 2;
    final cy = size.height / 2;
    final s = size.shortestSide * 0.22;
    _arrow(canvas, cx, cy - s * 1.6, math.pi, paint, s);
    _arrow(canvas, cx, cy + s * 1.6, 0, paint, s);
    _arrow(canvas, cx - s * 1.6, cy, math.pi / 2, paint, s);
    _arrow(canvas, cx + s * 1.6, cy, -math.pi / 2, paint, s);
  }

  void _arrow(Canvas canvas, double x, double y, double angle, Paint paint, double s) {
    canvas.save();
    canvas.translate(x, y);
    canvas.rotate(angle);
    final path = Path()
      ..moveTo(0, -s)
      ..lineTo(s * 0.9, s * 0.5)
      ..lineTo(-s * 0.9, s * 0.5)
      ..close();
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  void _paintDpad(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = kNeutralKeyColor
      ..style = PaintingStyle.fill;
    final cx = size.width / 2;
    final cy = size.height / 2;
    final arm = size.shortestSide * 0.34;
    final thick = size.shortestSide * 0.13;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset(cx, cy), width: thick * 0.9, height: arm * 2),
          Radius.circular(thick * 0.3)))
      ..addRRect(RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset(cx, cy), width: arm * 2, height: thick * 0.9),
          Radius.circular(thick * 0.3)));
    canvas.drawPath(path, paint);
  }

  void _paintKey(Canvas canvas, Size size, String text) {
    final bg = Paint()
      ..color = kNeutralKeyColor
      ..style = PaintingStyle.fill;
    final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width, size.height),
        Radius.circular(size.shortestSide * 0.2));
    canvas.drawRRect(r, bg);
    _paintText(canvas, size, text, kNeutralKeyFg);
  }

  void _paintRoundButton(Canvas canvas, Size size, String text, Color color) {
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawCircle(
        Offset(size.width / 2, size.height / 2), size.shortestSide * 0.46, fill);
    _paintText(canvas, size, text, const Color(0xFFFFFFFF));
  }

  void _paintWideButton(
      Canvas canvas, Size size, void Function(Canvas, Size, Paint) glyph) {
    final bg = Paint()
      ..color = kNeutralKeyColor
      ..style = PaintingStyle.fill;
    final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(0, size.height * 0.2, size.width, size.height * 0.6),
        Radius.circular(size.height * 0.3));
    canvas.drawRRect(r, bg);
    glyph(
        canvas,
        size,
        Paint()
          ..color = kNeutralKeyFg
          ..style = PaintingStyle.fill);
  }

  void _paintPsSymbol(Canvas canvas, Size size, Color color,
      void Function(Canvas, Size, Paint) glyph) {
    glyph(
        canvas,
        size,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.shortestSide * 0.08
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
  }

  void _paintText(Canvas canvas, Size size, String text, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: size.shortestSide * 0.5,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas,
        Offset((size.width - tp.width) / 2, (size.height - tp.height) / 2));
  }

  // --- Глифы кнопок Xbox ---

  void _drawViewGlyph(Canvas canvas, Size size, Paint paint) {
    final s = size.shortestSide * 0.16;
    final cx = size.width / 2;
    final cy = size.height / 2;
    canvas.drawRect(
        Rect.fromCenter(
            center: Offset(cx - s, cy), width: s * 1.4, height: s * 1.4),
        paint);
    canvas.drawRect(
        Rect.fromCenter(
            center: Offset(cx + s, cy), width: s * 1.4, height: s * 1.4),
        paint);
  }

  void _drawMenuGlyph(Canvas canvas, Size size, Paint paint) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final w = size.width * 0.3;
    for (var i = -1; i <= 1; i++) {
      canvas.drawRect(
          Rect.fromCenter(
              center: Offset(cx, cy + i * w * 0.5),
              width: w,
              height: w * 0.16),
          paint);
    }
  }

  // --- Глифы кнопок PlayStation ---

  void _drawShareGlyph(Canvas canvas, Size size, Paint paint) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final s = size.shortestSide * 0.18;
    final path = Path()
      ..moveTo(cx, cy - s)
      ..lineTo(cx, cy + s * 0.6)
      ..moveTo(cx - s * 0.6, cy - s * 0.4)
      ..lineTo(cx, cy - s)
      ..lineTo(cx + s * 0.6, cy - s * 0.4);
    canvas.drawPath(path, paint);
  }

  void _drawOptionsGlyph(Canvas canvas, Size size, Paint paint) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final w = size.width * 0.3;
    for (var i = -1; i <= 1; i++) {
      final len = i == 0 ? w * 0.6 : w;
      canvas.drawRect(
          Rect.fromCenter(
              center: Offset(cx + (len - w) / 2, cy + i * w * 0.5),
              width: len,
              height: w * 0.14),
          paint);
    }
  }

  void _drawCross(Canvas canvas, Size size, Paint paint) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final s = size.shortestSide * 0.28;
    final path = Path()
      ..moveTo(cx - s, cy - s)
      ..lineTo(cx + s, cy + s)
      ..moveTo(cx + s, cy - s)
      ..lineTo(cx - s, cy + s);
    canvas.drawPath(path, paint);
  }

  void _drawCircle(Canvas canvas, Size size, Paint paint) {
    canvas.drawCircle(
        Offset(size.width / 2, size.height / 2), size.shortestSide * 0.28, paint);
  }

  void _drawSquare(Canvas canvas, Size size, Paint paint) {
    final s = size.shortestSide * 0.28;
    canvas.drawRect(
        Rect.fromCenter(
            center: Offset(size.width / 2, size.height / 2),
            width: s * 1.7,
            height: s * 1.7),
        paint);
  }

  void _drawTriangle(Canvas canvas, Size size, Paint paint) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final s = size.shortestSide * 0.3;
    final path = Path()
      ..moveTo(cx, cy - s)
      ..lineTo(cx + s, cy + s * 0.8)
      ..lineTo(cx - s, cy + s * 0.8)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(ControlIconPainter oldDelegate) =>
      oldDelegate.icon != icon || oldDelegate.wide != wide;
}
