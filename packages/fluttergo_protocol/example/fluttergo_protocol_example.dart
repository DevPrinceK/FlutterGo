import 'package:fluttergo_protocol/fluttergo_protocol.dart';

void main() {
  const session = FlutterGoSession(
    server: '192.168.1.10',
    port: 8080,
    wsPort: 8081,
    sessionId: 'example',
    token: 'secret',
  );
  print(session.encode());
}
