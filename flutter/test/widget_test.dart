import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:zekra/main.dart';

void main() {
  testWidgets('Home screen shows four navigation tabs', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: ZekraApp()));

    expect(find.text('Identify'), findsWidgets);
    expect(find.text('Chat'), findsWidgets);
    expect(find.text('Today'), findsWidgets);
    expect(find.text('Manage'), findsWidgets);
  });
}
