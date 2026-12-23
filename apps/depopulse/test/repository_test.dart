import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:depopulse/model.dart';
import 'package:depopulse/repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'save survives restart, conflict leaves both memory and disk intact',
    () async {
      final s = await Schedule.load();
      final e = Entry(
        id: '1',
        start: wall('2026-01-09T20:00'),
        end: wall('2026-01-10T08:00'),
        planned: true,
      );
      await s.save(e);
      await expectLater(
        s.save(
          Entry(
            id: '2',
            start: wall('2026-01-10T07:00'),
            end: wall('2026-01-10T10:00'),
            planned: true,
          ),
        ),
        throwsFormatException,
      );
      expect(s.data.entries.length, 1);
      expect((await Schedule.load()).data.entries.single.id, '1');
    },
  );
  test('failed import preserves graph; import can be undone', () async {
    final s = await Schedule.load();
    await s.mark(wall('2026-01-01'), 'Выходной');
    final original = s.backup();
    await expectLater(s.restore('bad json'), throwsFormatException);
    expect(s.backup(), original);
    await s.restore(Archive().encode());
    expect(s.data.marks, isEmpty);
    await s.undoImport();
    expect(s.data.marks['2026-01-01'], 'Выходной');
  });
  test('corrupt persisted graph is never silently overwritten', () async {
    SharedPreferences.setMockInitialValues({Schedule.key: 'broken'});
    final s = await Schedule.load();
    expect(s.loadError, isNotNull);
    await expectLater(
      s.mark(wall('2026-01-01'), 'Выходной'),
      throwsFormatException,
    );
    expect(s.backup(), 'broken');
  });
}
