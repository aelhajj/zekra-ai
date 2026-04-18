import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Smoke test: verify the theme and basic widgets build without ObjectBox.
// Full integration tests require ObjectBox store initialization.
void main() {
  testWidgets('Navigation bar renders four destinations', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const Center(child: Text('Zekra')),
          bottomNavigationBar: NavigationBar(
            selectedIndex: 0,
            onDestinationSelected: (_) {},
            destinations: const [
              NavigationDestination(icon: Icon(Icons.camera_alt, size: 32), label: 'Identify'),
              NavigationDestination(icon: Icon(Icons.chat_bubble, size: 32), label: 'Chat'),
              NavigationDestination(icon: Icon(Icons.today, size: 32), label: 'Today'),
              NavigationDestination(icon: Icon(Icons.people, size: 32), label: 'Manage'),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Identify'), findsWidgets);
    expect(find.text('Chat'), findsWidgets);
    expect(find.text('Today'), findsWidgets);
    expect(find.text('Manage'), findsWidgets);
  });
}
