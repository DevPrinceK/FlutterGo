import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const CounterApp());

class CounterApp extends StatefulWidget {
  const CounterApp({super.key});

  @override
  State<CounterApp> createState() => _CounterAppState();
}

class _CounterAppState extends State<CounterApp> {
  int count = 0;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FlutterGo Counter',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      home: Scaffold(
        appBar: AppBar(title: const Text('FlutterGo Counter Reloaded')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FutureBuilder<String>(
                future: rootBundle.loadString('assets/message.txt'),
                builder: (context, snapshot) =>
                    Text(snapshot.data ?? 'Loading project asset...'),
              ),
              const SizedBox(height: 24),
              Text('$count', style: Theme.of(context).textTheme.displayLarge),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => setState(() => count++),
                icon: const Icon(Icons.add),
                label: const Text('Increment'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
