import 'package:fluttergo_protocol/fluttergo_protocol.dart';
import 'package:test/test.dart';

void main() {
  test('round trips a runtime-ready message', () {
    const message = RuntimeReadyMessage(
      revision: 4,
      runtimeUrl: 'http://192.168.1.4:8080/runtime',
      sha256: 'abc',
      signature: 'signature',
      artifactType: RuntimeArtifactType.kernelPatch,
      baseRevision: 3,
      sizeBytes: 1024,
    );

    final decoded = FlutterGoMessage.decode(message.encode());
    expect(decoded, isA<RuntimeReadyMessage>());
    expect(
      (decoded as RuntimeReadyMessage).artifactType,
      RuntimeArtifactType.kernelPatch,
    );
    expect(decoded.baseRevision, 3);
  });

  test('round trips a QR session', () {
    const session = FlutterGoSession(
      server: '192.168.1.4',
      port: 8080,
      wsPort: 8081,
      sessionId: 'session',
      token: 'secret',
    );

    final decoded = FlutterGoSession.decode(session.encode());
    expect(decoded.httpBaseUri.toString(), 'http://192.168.1.4:8080');
    expect(decoded.webSocketUri.toString(), 'ws://192.168.1.4:8081');
  });
}
