import 'package:qr/qr.dart';

String renderQrCode(String data) {
  final code = QrCode.fromData(
    data: data,
    errorCorrectLevel: QrErrorCorrectLevel.L,
  );
  final image = QrImage(code);
  final buffer = StringBuffer();
  const quietZone = 2;

  for (var row = -quietZone; row < image.moduleCount + quietZone; row += 2) {
    for (
      var column = -quietZone;
      column < image.moduleCount + quietZone;
      column++
    ) {
      final top = _isDark(image, row, column);
      final bottom = _isDark(image, row + 1, column);
      buffer.write(switch ((top, bottom)) {
        (true, true) => '█',
        (true, false) => '▀',
        (false, true) => '▄',
        _ => ' ',
      });
    }
    buffer.writeln();
  }
  return buffer.toString();
}

bool _isDark(QrImage image, int row, int column) {
  if (row < 0 ||
      column < 0 ||
      row >= image.moduleCount ||
      column >= image.moduleCount) {
    return false;
  }
  return image.isDark(row, column);
}
