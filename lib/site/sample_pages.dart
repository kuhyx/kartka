/// The sample comic of the public build: wordless pages drawn here, so the
/// build ships nobody's art. A child's kite, a hill, a night.
library;

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:kartka/platform/file_picker.dart';

/// Series title of the sample.
const sampleTitle = 'Paper Kite';

const _width = 800.0;
const _height = 1200.0;

const _ink = Color(0xFF1B1A19);
const _paper = Color(0xFFF7F3EA);
const _sky = Color(0xFFCFE3EA);
const _dusk = Color(0xFFF0C9A0);
const _night = Color(0xFF2E3A5C);
const _grass = Color(0xFF9DB87F);
const _red = Color(0xFFD1533B);
const _sun = Color(0xFFF2B63D);

/// One panel: where the hero stands, where the kite flies and the time of day.
typedef _Panel = ({Offset kid, Offset kite, Color sky, bool string});

_Panel _p(
  double kidX,
  double kiteX,
  double kiteY, [
  Color sky = _sky,
  bool string = true,
]) => (
  kid: Offset(kidX, 0.78),
  kite: Offset(kiteX, kiteY),
  sky: sky,
  string: string,
);

/// Chapters, each a list of pages, each a list of panels (top to bottom).
final List<List<List<_Panel>>> _story = [
  [
    [_p(0.3, 0.42, 0.62, _sky, false)],
    [_p(0.2, 0.55, 0.45), _p(0.35, 0.7, 0.25)],
    [_p(0.25, 0.75, 0.2), _p(0.45, 0.6, 0.3), _p(0.6, 0.35, 0.22)],
    [_p(0.5, 0.72, 0.14)],
  ],
  [
    [_p(0.4, 0.65, 0.2, _dusk), _p(0.4, 0.85, 0.12, _dusk, false)],
    [_p(0.55, 0.9, 0.3, _dusk, false), _p(0.7, 0.8, 0.55, _dusk, false)],
    [_p(0.3, 0.68, 0.6, _night, false)],
    [_p(0.45, 0.6, 0.2, _night), _p(0.5, 0.5, 0.15, _night)],
  ],
];

/// The sample as picked image files, ready for the local import.
Future<List<PickedFile>> samplePages() async => [
  for (var c = 0; c < _story.length; c++)
    for (var p = 0; p < _story[c].length; p++)
      _file(c, p, await _draw(_story[c][p], c * 10 + p)),
];

PickedFile _file(int chapter, int page, Uint8List bytes) {
  final name = '${page + 1}'.padLeft(2, '0');
  return PickedFile(
    name: '$name.png',
    relativePath: '$sampleTitle/Chapter ${chapter + 1}/$name.png',
    read: () async => bytes,
  );
}

Future<Uint8List> _draw(List<_Panel> panels, int seed) async {
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawRect(
      const Rect.fromLTWH(0, 0, _width, _height),
      Paint()..color = _paper,
    );
  const margin = 36.0;
  const gutter = 24.0;
  final height =
      (_height - 2 * margin - gutter * (panels.length - 1)) / panels.length;
  for (var i = 0; i < panels.length; i++) {
    final rect = Rect.fromLTWH(
      margin,
      margin + i * (height + gutter),
      _width - 2 * margin,
      height,
    );
    canvas
      ..save()
      ..clipRect(rect);
    _panel(canvas, rect, panels[i], Random(seed * 7 + i));
    canvas
      ..restore()
      ..drawRect(rect, _line(9));
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(_width.toInt(), _height.toInt());
  final data = await image.toByteData(format: ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return data!.buffer.asUint8List();
}

Paint _fill(Color color) => Paint()..color = color;

Paint _line(double width) => Paint()
  ..color = _ink
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

void _panel(Canvas canvas, Rect r, _Panel panel, Random random) {
  Offset at(Offset o) =>
      Offset(r.left + o.dx * r.width, r.top + o.dy * r.height);
  final unit = min(r.width, r.height);
  final night = panel.sky == _night;
  canvas.drawRect(r, _fill(panel.sky));
  final light = at(Offset(night ? 0.18 : 0.84, 0.16));
  canvas.drawCircle(light, unit * 0.08, _fill(night ? _paper : _sun));
  if (night) {
    canvas.drawCircle(
      light.translate(unit * 0.035, -unit * 0.02),
      unit * 0.07,
      _fill(_night),
    );
    for (var i = 0; i < 40; i++) {
      canvas.drawCircle(
        at(Offset(random.nextDouble(), random.nextDouble() * 0.6)),
        2 + random.nextDouble() * 3,
        _fill(_paper),
      );
    }
  }
  final hill = Path()
    ..moveTo(r.left, r.top + r.height * 0.86)
    ..quadraticBezierTo(
      r.left + r.width * (0.3 + random.nextDouble() * 0.4),
      r.top + r.height * 0.66,
      r.right,
      r.top + r.height * 0.84,
    )
    ..lineTo(r.right, r.bottom)
    ..lineTo(r.left, r.bottom)
    ..close();
  canvas
    ..drawPath(hill, _fill(night ? const Color(0xFF44604A) : _grass))
    ..drawPath(hill, _line(6));
  _kid(canvas, at(panel.kid), at(panel.kite), unit * 0.16, panel.string);
  _kite(canvas, at(panel.kite), unit * 0.14);
}

void _kid(Canvas canvas, Offset feet, Offset kite, double size, bool string) {
  final hip = feet.translate(0, -size * 0.55);
  final neck = feet.translate(0, -size * 1.15);
  final head = neck.translate(0, -size * 0.3);
  final hand = neck.translate(size * 0.45, size * (string ? -0.05 : 0.4));
  final body = Path()
    ..moveTo(neck.dx, neck.dy)
    ..lineTo(hip.dx + size * 0.3, hip.dy)
    ..lineTo(hip.dx - size * 0.3, hip.dy)
    ..close();
  canvas
    ..drawLine(hip, feet.translate(-size * 0.22, 0), _line(7))
    ..drawLine(hip, feet.translate(size * 0.22, 0), _line(7))
    ..drawPath(body, _fill(_red))
    ..drawPath(body, _line(6))
    ..drawLine(neck.translate(0, size * 0.15), hand, _line(7))
    ..drawCircle(head, size * 0.3, _fill(_paper))
    ..drawCircle(head, size * 0.3, _line(6))
    ..drawCircle(head.translate(size * 0.1, -size * 0.03), 5, _fill(_ink));
  if (string) {
    final sag = Path()
      ..moveTo(hand.dx, hand.dy)
      ..quadraticBezierTo(kite.dx, hand.dy, kite.dx, kite.dy);
    canvas.drawPath(sag, _line(3));
  }
}

void _kite(Canvas canvas, Offset c, double size) {
  final diamond = Path()
    ..moveTo(c.dx, c.dy - size)
    ..lineTo(c.dx + size * 0.7, c.dy)
    ..lineTo(c.dx, c.dy + size)
    ..lineTo(c.dx - size * 0.7, c.dy)
    ..close();
  final tail = Path()
    ..moveTo(c.dx, c.dy + size)
    ..relativeQuadraticBezierTo(-size * 0.6, size * 0.4, -size * 0.2, size)
    ..relativeQuadraticBezierTo(
      size * 0.4,
      size * 0.5,
      -size * 0.3,
      size * 0.9,
    );
  canvas
    ..drawPath(diamond, _fill(_sun))
    ..drawPath(diamond, _line(6))
    ..drawLine(c.translate(0, -size), c.translate(0, size), _line(4))
    ..drawLine(
      c.translate(-size * 0.7, 0),
      c.translate(size * 0.7, 0),
      _line(4),
    )
    ..drawPath(tail, _line(4));
}
