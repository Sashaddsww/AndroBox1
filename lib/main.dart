import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AndroBox',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo)),
      home: const CounterPage(title: 'AndroBox'),
    );
  }
}

class CounterPage extends StatefulWidget {
  const CounterPage({super.key, required this.title});

  final String title;

  @override
  State<CounterPage> createState() => _CounterPageState();
}

class _CounterPageState extends State<CounterPage> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Taps so far:'),
            Text('$_count', style: Theme.of(context).textTheme.displayMedium),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => setState(() => _count++),
        tooltip: 'Tap',
        child: const Icon(Icons.add),
      ),
    );
  }
}

// Previews: pick "Preview widgets" in the Run menu to see these, updating as you save.
@Preview(name: 'Counter page')
Widget counterPagePreview() => const CounterPage(title: 'Preview');

@Preview(name: 'Counter page, small phone', size: Size(320, 480), textScaleFactor: 1.3)
Widget smallCounterPagePreview() => const CounterPage(title: 'Small');
