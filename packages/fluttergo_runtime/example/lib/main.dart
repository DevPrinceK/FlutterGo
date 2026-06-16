import 'package:flutter/material.dart';
import 'package:fluttergo_runtime/fluttergo_runtime.dart';

void main() => runApp(const RuntimeExample());

class RuntimeExample extends StatelessWidget {
  const RuntimeExample({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('FlutterGo runtime')),
        body: const FlutterGoRuntimeView(),
      ),
    );
  }
}
