// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:depopulse/main.dart';
import 'package:depopulse/repository.dart';

void main() {
  testWidgets('empty calendar opens template, saves plan', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final s = await Schedule.load();
    await tester.pumpWidget(DepoApp(schedule: s));
    await tester.pumpAndSettle();
    expect(find.text('Добавить'), findsOneWidget);
    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ночная · 20:00–08:00'));
    await tester.pumpAndSettle();
    expect(find.text('Добавить смену'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Сохранить смену'),
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('entry-form')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('Сохранить смену'));
    await tester.pumpAndSettle();
    expect(s.data.entries.length, 1);
    expect(s.data.entries.single.planned, true);
    expect(tester.takeException(), isNull);
  });
  testWidgets('large text and dark calendar remain usable on compact phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    SharedPreferences.setMockInitialValues({});
    final s = await Schedule.load();
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
        child: DepoApp(schedule: s),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
