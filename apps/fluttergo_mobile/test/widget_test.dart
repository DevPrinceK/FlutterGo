import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fluttergo_mobile/main.dart';

void main() {
  testWidgets('shows the connection actions', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: FlutterGoApp()));

    expect(find.text('Scan project QR'), findsOneWidget);
    expect(find.text('Paste connection payload'), findsOneWidget);
  });
}
