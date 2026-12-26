import 'package:diet_time/features/plans/presentation/subscription_selection_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final direction in TextDirection.values) {
    testWidgets('scroll cues track options and preserve taps in $direction', (
      tester,
    ) async {
      var count = 3;
      var selected = 0;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Directionality(
              textDirection: direction,
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: 300,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      update = setState;
                      return SubscriptionSelectionRow(
                        swipeHint: 'Swipe to see more prices →',
                        builder: (width) => [
                          for (var i = 0; i < count; i++)
                            SubscriptionSelectionCard(
                              key: ValueKey('card-$i'),
                              title: 'Option $i',
                              width: width,
                              selected: selected == i,
                              onTap: () => setState(() => selected = i),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final hint = find.text('Swipe to see more prices →').hitTestable();
      Finder dot(int i) => find.byKey(ValueKey('scrollIndicator-$i'));
      expect(hint, findsOneWidget);
      expect(tester.getSize(dot(0)).width, 18);
      expect(tester.getSize(dot(2)).width, 5);
      expect(dot(3), findsNothing);
      final row = find.byType(SingleChildScrollView);
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: row, matching: find.byType(Scrollable)),
          )
          .position;
      position.jumpTo(position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      expect(tester.getSize(dot(1)).width, 18);
      expect(hint, findsOneWidget);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
      expect(tester.getSize(dot(2)).width, 18);
      await tester.tap(find.byKey(const ValueKey('card-2')));
      await tester.pumpAndSettle();
      expect(selected, 2);
      position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(hint, findsOneWidget);
      expect(tester.getSize(dot(0)).width, 18);
      update(() => count = 2);
      await tester.pumpAndSettle();
      expect(dot(1), findsOneWidget);
      expect(dot(2), findsNothing);
      update(() => count = 1);
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
      expect(dot(0), findsNothing);
      update(() => count = 0);
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
      expect(dot(0), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
