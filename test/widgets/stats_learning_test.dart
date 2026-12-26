import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/data/models/model_status_response.dart';
import 'package:navivibe/screens/stats/widgets/model_status.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required int pending,
    int target = 50,
    int processed = 51000,
    int pairs = 0,
    double width = 600,
    double scale = 1,
  }) async {
    final model = ModelStatusResponse.fromJson({
      'total_plays_processed': processed,
      'songs_in_library': 4900,
      'context_buckets': 72,
      'unprocessed_events': pending,
      'rebuild_threshold': target,
      'songs_with_pairings': pairs,
    });
    await tester.pumpWidget(
      ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SingleChildScrollView(
              child: Center(
                child: SizedBox(width: width, child: ModelStatusCard(status: model)),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  }

  testWidgets('progress is for the next mix, separate from lifetime totals', (tester) async {
    await pump(tester, pending: 47, pairs: 1300);
    expect(find.text('Learning'), findsOneWidget);
    expect(find.text('3 more plays until your mixes update'), findsOneWidget);
    expect(find.text('47 of 50 new plays'), findsOneWidget);
    expect(find.text('94%'), findsOneWidget);
    expect(find.text('51k'), findsOneWidget);
    expect(find.text('4.9k'), findsOneWidget);
    expect(find.text('72'), findsOneWidget);
    expect(find.textContaining('1.3k songs'), findsOneWidget);
    expect(find.bySemanticsLabel('Next Smart Shuffle update'), findsOneWidget);
  });

  testWidgets('supports narrow and enlarged text with a large target', (tester) async {
    await pump(tester, pending: 998, target: 999, width: 285, scale: 2);
    expect(find.text('1 more play until your mixes update'), findsOneWidget);
    expect(find.text('99%'), findsOneWidget);
    expect(find.text('listening moments'), findsOneWidget);
  });

  testWidgets('handles a missing threshold and an overdue refresh', (tester) async {
    await pump(tester, pending: 18, target: 0);
    expect(find.text('Learning'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    await pump(tester, pending: 55);
    expect(find.text('Update ready'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.textContaining('more plays'), findsNothing);
  });

  testWidgets('a first listen differs from a completed refresh', (tester) async {
    await pump(tester, pending: 0, processed: 0);
    expect(find.text('Getting started'), findsOneWidget);
    await pump(tester, pending: 0);
    expect(find.text('Up to date'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.textContaining('what you play next'), findsNothing);
  });
}
