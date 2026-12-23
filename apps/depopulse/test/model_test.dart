import 'package:flutter_test/flutter_test.dart';
import 'package:depopulse/model.dart';

void main() {
  test('overnight shift splits month and excludes both breaks', () {
    final s = Entry(
      id: '1',
      start: wall('2026-01-31T20:00'),
      end: wall('2026-02-01T08:00'),
      breaks: [
        (wall('2026-01-31T23:00'), wall('2026-01-31T23:30')),
        (wall('2026-02-01T04:00'), wall('2026-02-01T04:15')),
      ],
    );
    s.validate();
    final a = count([s], '2026-01', Profile()),
        b = count([s], '2026-02', Profile());
    expect(a.minutes, 210);
    expect(a.night, 90);
    expect(b.minutes, 465);
    expect(b.night, 345);
    expect(a.minutes + b.minutes, 675);
  });
  test('holiday override excludes and adds exact dates', () {
    final p = Profile({
      'extra_holidays': ['2026-01-09'],
      'excluded_holidays': ['2026-01-08'],
    });
    final s = Entry(
      id: '1',
      start: wall('2026-01-08T20:00'),
      end: wall('2026-01-09T08:00'),
    );
    expect(count([s], '2026-01', p).holiday, 480);
  });
  test('estimate matches Decimal reference and progressive tax crossing', () {
    final p = Profile({
      'rate': '350.50',
      'norm': '168',
      'class_pct': '10',
      'zone_pct': '15',
      'ytd': '2399000',
    });
    final t = Totals()
      ..minutes = 450
      ..night = 450;
    final pay = payroll(t, p);
    expect(pay['base'], 262875);
    expect(pay['night'], 105150);
    expect(pay['class'], 26288);
    expect(pay['zone'], 39431);
    expect(pay['gross'], 433744);
    expect(pay['tax'], 63100);
    expect(pay['net'], 370644);
  });
  test('plan excluded and overlap includes plans', () {
    final a = Entry(
      id: 'a',
      start: wall('2026-01-09T20:00'),
      end: wall('2026-01-10T08:00'),
      planned: true,
    );
    expect(count([a], '2026-01', Profile()).minutes, 0);
    expect(count([a], '2026-01', Profile(), includePlan: true).minutes, 720);
    final b = Entry(
      id: 'b',
      start: wall('2026-01-10T07:00'),
      end: wall('2026-01-10T09:00'),
    );
    expect(() => conflict([a], b), throwsFormatException);
    expect(() => a.validate(now: wall('2026-01-01')), returnsNormally);
  });
  test('archive roundtrip preserves monthly settings and pauses', () {
    final a = Archive(
      profiles: {
        '2026-01': Profile({'rate': '350', 'norm': '168'}),
      },
      entries: [
        Entry(
          id: '1',
          start: wall('2026-01-09T20:00'),
          end: wall('2026-01-10T08:00'),
          breaks: [(wall('2026-01-09T23:00'), wall('2026-01-09T23:30'))],
          color: 3,
        ),
      ],
    );
    final b = Archive.decode(a.encode());
    expect(b.entries.single.breaks.length, 1);
    expect(b.profiles['2026-01']!.number('rate'), 35000);
    expect(() => Archive.decode('{"version":99}'), throwsFormatException);
  });
  test('rest reminders use actual shifts and include previous month', () {
    final p = Profile({'min_rest': '16', 'max_shift': '10'});
    final a = Entry(
      id: 'a',
      start: wall('2026-01-31T20:00'),
      end: wall('2026-02-01T08:00'),
    );
    final b = Entry(
      id: 'b',
      start: wall('2026-02-01T16:00'),
      end: wall('2026-02-02T04:00'),
      planned: true,
    );
    expect(restWarnings([a, b], '2026-02', p).length, 1);
    expect(restWarnings([a, b], '2026-02', p, includePlan: true).length, 3);
  });
}
