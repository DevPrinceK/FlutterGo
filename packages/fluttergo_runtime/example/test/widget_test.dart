import 'package:flutter_test/flutter_test.dart';
import 'package:fluttergo_runtime/fluttergo_runtime.dart';
import 'package:fluttergo_runtime_example/main.dart';

void main() {
  testWidgets('shows the runtime preview view', (tester) async {
    await tester.pumpWidget(const RuntimeExample());

    expect(find.text('FlutterGo runtime'), findsOneWidget);
    expect(find.byType(FlutterGoRuntimeView), findsOneWidget);
  });
}
