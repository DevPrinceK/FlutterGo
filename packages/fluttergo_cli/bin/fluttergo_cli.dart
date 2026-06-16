import 'package:args/command_runner.dart';
import 'package:fluttergo_cli/fluttergo_cli.dart';

Future<void> main(List<String> arguments) async {
  try {
    await runFlutterGo(arguments);
  } on UsageException catch (error) {
    print(error);
  } catch (error, stackTrace) {
    print('FlutterGo failed: $error');
    print(stackTrace);
  }
}
