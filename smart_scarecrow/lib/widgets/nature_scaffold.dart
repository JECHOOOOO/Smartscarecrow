import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class NatureScaffold extends StatelessWidget {
  const NatureScaffold({
    required this.title,
    required this.body,
    this.actions = const [],
    super.key,
  });
  final String title;
  final Widget body;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(
      toolbarHeight: 80,
      foregroundColor: Colors.white,
      backgroundColor: const Color(0xFF096449),
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      leadingWidth: 76,
      leading: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFF064B39),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFDCBC54)),
          ),
          child: Image.asset('assets/images/app-logo.png', fit: BoxFit.contain),
        ),
      ),
      title: Text(
        title,
        maxLines: 2,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          height: 1.15,
        ),
      ),
      actions: actions,
      flexibleSpace: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF075B3F), Color(0xFF138B72)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
        ),
        child: const CustomPaint(painter: BotanicalPainter(header: true)),
      ),
    ),
    body: Stack(
      children: [
        Positioned.fill(
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xFF72C698),
                  Color(0xFFA4DFC0),
                  Color(0xFF53B9A4),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: const CustomPaint(painter: BotanicalPainter()),
          ),
        ),
        body,
      ],
    ),
  );
}

class BotanicalPainter extends CustomPainter {
  const BotanicalPainter({this.header = false});
  final bool header;
  @override
  void paint(Canvas canvas, Size size) {
    final wash = Paint()
      ..color = (header ? Colors.white : const Color(0xFF58B995)).withValues(
        alpha: header ? .07 : .06,
      );
    canvas.drawCircle(
      Offset(size.width * .95, size.height * .2),
      size.width * .44,
      wash,
    );
    canvas.drawCircle(
      Offset(-size.width * .15, size.height * .8),
      size.width * .6,
      wash,
    );
    final leaf = Paint()
      ..color = (header ? Colors.white : const Color(0xFF228C70)).withValues(
        alpha: .06,
      );
    for (var side = 0; side < 2; side++) {
      canvas.save();
      canvas.translate(
        side == 0 ? size.width - 12 : 20,
        side == 0 ? size.height * .48 : size.height * .92,
      );
      canvas.rotate(side == 0 ? -.4 : .3);
      canvas.drawLine(
        Offset.zero,
        const Offset(0, -180),
        Paint()
          ..color = leaf.color
          ..strokeWidth = 2,
      );
      for (var i = 0; i < 5; i++) {
        final y = -30.0 - i * 30;
        final path = Path()
          ..moveTo(0, y)
          ..quadraticBezierTo(48, y - 40, 50, y - 65)
          ..quadraticBezierTo(5, y - 60, 0, y);
        canvas.drawPath(path, leaf);
        canvas.save();
        canvas.scale(-1, 1);
        canvas.drawPath(path, leaf);
        canvas.restore();
      }
      canvas.restore();
    }
    for (var i = 0; i < 9; i++) {
      canvas.drawCircle(
        Offset(
          size.width * ((i * 37 % 89) / 100),
          size.height * ((i * 23 % 91) / 100),
        ),
        3 + (i % 3).toDouble(),
        wash,
      );
    }
  }

  @override
  bool shouldRepaint(BotanicalPainter oldDelegate) =>
      header != oldDelegate.header;
}
