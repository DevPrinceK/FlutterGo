import 'package:flutter_test/flutter_test.dart';
import 'package:fluttergo_runtime/fluttergo_runtime.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('reports dynamic runtime support', (tester) async {
    expect(await FlutterGoRuntime.isDynamicRuntimeSupported, isA<bool>());
  });
}
