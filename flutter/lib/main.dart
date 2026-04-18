import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'objectbox.g.dart';
import 'ui/caregiver/manage_tab.dart';
import 'ui/patient/chat_tab.dart';
import 'ui/patient/identify_tab.dart';
import 'ui/patient/today_tab.dart';
import 'ui/shared/theme.dart';

Store? objectboxStore;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    final dir = await getApplicationDocumentsDirectory();
    debugPrint('ObjectBox directory: ${dir.path}/zekra-objectbox');
    objectboxStore = await openStore(directory: '${dir.path}/zekra-objectbox');
    debugPrint('ObjectBox store opened successfully');
  } catch (e) {
    debugPrint('ObjectBox init failed: $e');
  }

  runApp(const ProviderScope(child: ZekraApp()));
}

class ZekraApp extends StatelessWidget {
  const ZekraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Zekra',
      debugShowCheckedModeBanner: false,
      theme: zekraTheme(),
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
          IdentifyTab(),
          ChatTab(),
          TodayTab(),
          ManageTab(),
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
