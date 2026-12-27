// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:depopulse/main.dart';
import 'package:depopulse/model.dart';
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
    await tester.pumpWidget(DepoApp(schedule: s));
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsOneWidget);
    await tester.tap(find.descendant(
      of: find.byType(GridView), matching: find.byType(InkWell)).first);
    await tester.pumpAndSettle();
    expect(find.text('На этот день смен нет.'), findsOneWidget);
    expect(find.text('Добавить смену'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('day opens existing shift and edit form immediately', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final s = await Schedule.load();
    final now = accountingNow(s.data.offset);
    final start = DateTime.utc(now.year, now.month, 1, 20);
    await s.save(Entry(id: 'test-night', start: start,
      end: start.add(const Duration(hours: 12)),
      kind: 'Ночная', planned: true));
    await tester.pumpWidget(DepoApp(schedule: s));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
      of: find.byType(GridView), matching: find.byType(InkWell)).first);
    await tester.pumpAndSettle();
    final record = find.descendant(
      of: find.byType(BottomSheet), matching: find.text('Ночная'));
    expect(record, findsOneWidget);
    await tester.tap(record);
    await tester.pumpAndSettle();
    expect(find.byType(EntryEditor), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

