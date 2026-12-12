import 'package:flutter/material.dart';

import 'ui/app.dart';
import 'ui/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AndroBoxApp());
}

class AndroBoxApp extends StatelessWidget {
  const AndroBoxApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'AndroBox',
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        scrollBehavior: const AppScrollBehavior(),
        home: const AppShell(),
      );
}
