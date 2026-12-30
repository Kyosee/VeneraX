part of 'settings_page.dart';

class _TapGridComicPainter extends CustomPainter {
  const _TapGridComicPainter(this.colors);
  final ColorScheme colors;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    final scale = (size.width / 240).clamp(0.0, size.height / 360);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = colors.surfaceContainerLow,
    );
    canvas.translate(
      (size.width - 240 * scale) / 2,
      (size.height - 360 * scale) / 2,
    );
    canvas.scale(scale);
    final dark = colors.brightness == Brightness.dark;
    final paper = dark ? const Color(0xff282c30) : const Color(0xfff6f4f1);
    final ink = dark ? const Color(0xffaeafb5) : const Color(0xff45474b);
    final gray = dark ? const Color(0xff44494e) : const Color(0xffd8d9d8);
    final air = dark ? const Color(0xff34393f) : const Color(0xffe9e9e6);
    final p = Paint()..isAntiAlias = true;
    void fill(Rect r, Color c) => canvas.drawRect(
      r,
      p
        ..color = c
        ..style = PaintingStyle.fill,
    );
    void border(Rect r, Color c, double w) => canvas.drawRect(
      r,
      p
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = w,
    );
    void line(Offset a, Offset b, Color c, double w) => canvas.drawLine(
      a,
      b,
      p
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = w,
    );
    void circle(Offset c, double radius, Color color) => canvas.drawCircle(
      c,
      radius,
      p
        ..color = color
        ..style = PaintingStyle.fill,
    );
    void path(
      List<Offset> points,
      Color c, {
      bool close = true,
      double width = 1,
    }) {
      final path = Path()..moveTo(points[0].dx, points[0].dy);
      for (final pt in points.skip(1)) {
        path.lineTo(pt.dx, pt.dy);
      }
      if (close) path.close();
      canvas.drawPath(
        path,
        p
          ..color = c
          ..style = close ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = width,
      );
    }

    fill(const Rect.fromLTWH(0, 0, 240, 360), paper);
    // An original, muted manga storyboard: night, a traveler,
    // and a city path. No externally sourced artwork.
    final rect = const Rect.fromLTWH(8, 8, 224, 114);
    fill(rect, air);
    circle(const Offset(178, 39), 18, paper);
    path([
      const Offset(8, 92),
      const Offset(52, 48),
      const Offset(100, 88),
      const Offset(129, 60),
      const Offset(179, 96),
      const Offset(232, 70),
      const Offset(232, 122),
      const Offset(8, 122),
    ], gray);
    path([
      const Offset(8, 109),
      const Offset(57, 81),
      const Offset(100, 104),
      const Offset(144, 87),
      const Offset(186, 112),
      const Offset(232, 98),
      const Offset(232, 122),
      const Offset(8, 122),
    ], ink.withValues(alpha: .64));
    for (var i = 0; i < 8; i++) {
      final x = 15 + i * 30.0;
      line(Offset(x, 106), Offset(x, 119), ink, .8);
    }
    border(rect, ink, 1.5);
    final left = const Rect.fromLTWH(8, 128, 105, 111);
    fill(left, gray);
    for (var i = 0; i < 6; i++) {
      line(
        Offset(12 + i * 16, 132),
        Offset(108, 160 + i * 12),
        ink.withValues(alpha: .25),
        .7,
      );
    }
    circle(const Offset(59, 166), 15, paper);
    path([
      const Offset(43, 166),
      const Offset(53, 146),
      const Offset(70, 151),
      const Offset(77, 169),
      const Offset(69, 157),
      const Offset(61, 165),
      const Offset(53, 158),
    ], ink);
    path([
      const Offset(35, 237),
      const Offset(39, 196),
      const Offset(57, 181),
      const Offset(80, 192),
      const Offset(96, 239),
    ], ink.withValues(alpha: .75));
    path([
      const Offset(51, 186),
      const Offset(60, 205),
      const Offset(71, 183),
    ], paper);
    border(left, ink, 1.5);
    final right = const Rect.fromLTWH(119, 128, 113, 111);
    fill(right, air);
    circle(const Offset(183, 177), 29, gray);
    path([
      const Offset(121, 235),
      const Offset(152, 205),
      const Offset(182, 184),
      const Offset(203, 220),
      const Offset(232, 195),
      const Offset(232, 239),
      const Offset(119, 239),
    ], ink.withValues(alpha: .5));
    final balloon = RRect.fromRectAndRadius(
      const Rect.fromLTWH(129, 134, 88, 27),
      const Radius.circular(14),
    );
    canvas.drawRRect(
      balloon,
      p
        ..color = paper
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      balloon,
      p
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    path([
      const Offset(176, 160),
      const Offset(188, 167),
      const Offset(191, 158),
    ], paper);
    for (var y = 143.0; y <= 149; y += 6) {
      line(Offset(145, y), Offset(201, y), ink.withValues(alpha: .7), .9);
    }
    border(right, ink, 1.5);
    final bottom = const Rect.fromLTWH(8, 245, 224, 107);
    fill(bottom, air);
    for (var i = 0; i < 5; i++) {
      final x = 10 + i * 49.0;
      final h = 30 + (i % 3) * 12.0;
      fill(Rect.fromLTWH(x, 246, 35, h), gray);
      for (var j = 0; j < 3; j++) {
        line(
          Offset(x + 7 + j * 9, 249),
          Offset(x + 7 + j * 9, 246 + h),
          ink.withValues(alpha: .5),
          1,
        );
      }
    }
    path([
      const Offset(8, 352),
      const Offset(91, 277),
      const Offset(123, 277),
      const Offset(232, 352),
    ], paper);
    line(const Offset(8, 352), const Offset(91, 277), ink, 1);
    line(const Offset(232, 352), const Offset(123, 277), ink, 1);
    circle(const Offset(108, 295), 7, ink);
    path([
      const Offset(102, 303),
      const Offset(114, 303),
      const Offset(118, 331),
      const Offset(98, 331),
    ], ink);
    line(const Offset(104, 330), const Offset(101, 348), ink, 3);
    line(const Offset(112, 330), const Offset(115, 348), ink, 3);
    border(bottom, ink, 1.5);
    // Muted illustrative artwork behind actual hit regions, not reader content.
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 240, 360),
      p
        ..color = colors.surface.withValues(alpha: 0.46)
        ..style = PaintingStyle.fill,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TapGridComicPainter old) => old.colors != colors;
}
