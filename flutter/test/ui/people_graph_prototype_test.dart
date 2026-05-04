// Smoke test for the throwaway Phase 7 prototype. Confirms the seed family
// pumps + every named person renders. Tap dispatch + layout midpoint must be
// verified visually on device — `InteractiveViewer` swallows taps in the
// headless test surface, and the BW layout's true edge anchors are only
// observable in a real render. Discard alongside the prototype file when the
// real PeopleGraphScreen lands.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zekra/ui/caregiver/people_graph_screen.dart';

void main() {
  testWidgets('renders the seed family without overflow', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: PeopleGraphPrototypeScreen()),
    );
    await tester.pump();

    for (final name in [
      'Amina',
      'Omar',
      'Sarah',
      'Mike',
      'Ahmad',
      'Layla',
      'Tariq',
      'Nour',
      'Dr. Samir',
    ]) {
      expect(find.text(name), findsOneWidget, reason: 'missing card: $name');
    }
  });
}
