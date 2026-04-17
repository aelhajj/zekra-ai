import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'objectbox.g.dart';

late final Store objectboxStore;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final dir = await getApplicationDocumentsDirectory();
  objectboxStore = await openStore(directory: '${dir.path}/zekra-objectbox');

  runApp(const ProviderScope(child: ZekraApp()));
}

class ZekraApp extends StatelessWidget {
  const ZekraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Zekra',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1B5E20),
        useMaterial3: true,
        textTheme: const TextTheme(
          bodyLarge: TextStyle(fontSize: 20),
          bodyMedium: TextStyle(fontSize: 18),
          titleLarge: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentTab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentTab,
        children: const [
          _TabPlaceholder(label: 'Identify'),
          _TabPlaceholder(label: 'Chat'),
          _TabPlaceholder(label: 'Today'),
          _TabPlaceholder(label: 'Manage'),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentTab,
        onDestinationSelected: (i) => setState(() => _currentTab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.camera_alt, size: 32), label: 'Identify'),
          NavigationDestination(icon: Icon(Icons.chat_bubble, size: 32), label: 'Chat'),
          NavigationDestination(icon: Icon(Icons.today, size: 32), label: 'Today'),
          NavigationDestination(icon: Icon(Icons.people, size: 32), label: 'Manage'),
        ],
      ),
    );
  }
}

class _TabPlaceholder extends StatelessWidget {
  final String label;
  const _TabPlaceholder({required this.label});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(label, style: Theme.of(context).textTheme.titleLarge),
    );
  }
}
