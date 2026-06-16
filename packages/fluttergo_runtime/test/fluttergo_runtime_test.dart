import 'package:flutter_test/flutter_test.dart';
import 'package:fluttergo_runtime/fluttergo_runtime.dart';

void main() {
  test('runtime load result exposes native response values', () {
    const result = RuntimeLoadResult(
      loadedViews: 1,
      archivePath: '/runtime.apk',
    );
    expect(result.loadedViews, 1);
    expect(result.archivePath, '/runtime.apk');
  });
}
