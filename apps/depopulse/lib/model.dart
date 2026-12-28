import 'dart:convert';

String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String monthKey(DateTime d) => dayKey(d).substring(0, 7);
DateTime wall(String s) {
  final d = DateTime.parse(s);
  return DateTime.utc(d.year, d.month, d.day, d.hour, d.minute);
}

DateTime accountingNow(int offset) =>
    DateTime.now().toUtc().add(Duration(hours: offset));
String clock(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
String durationLabel(int m) =>
    '${m ~/ 60} ч ${(m.abs() % 60).toString().padLeft(2, '0')} мин';
String money(int cents) =>
    '${(cents / 100).toStringAsFixed(2).replaceAll('.', ',')} ₽';
int fixed(String value, {int max = 100000000000, int min = 0}) {
  final s = value.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(s)) {
    throw const FormatException(
      'Введите число, максимум два знака после запятой.',
    );
  }
  final parts = s.split('.');
  final n =
      int.parse(parts[0]) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts[1].padRight(2, '0')));
  if (n < min || n > max) {
    throw const FormatException('Число вне допустимого диапазона.');
  }
  return n;
}

int roundDiv(int n, int d) => (n * 2 + d) ~/ (2 * d);

class Profile {
  final Map<String, dynamic> values;
  Profile([Map<String, dynamic>? value])
    : values = {
        'depot': '',
        'role': 'Помощник машиниста',
        'rate': '0',
        'norm': '0',
        'class_pct': '0',
        'zone_pct': '0',
        'night_pct': '40',
        'holiday_pct': '100',
        'adjustment': '0',
        'ytd': null,
        'min_rest': '0',
        'max_shift': '0',
        'extra_holidays': <String>[],
        'excluded_holidays': <String>[],
        ...?(value),
      };
  int number(String key) => fixed('${values[key] ?? 0}');
  bool holiday(DateTime d) {
    final key = dayKey(d);
    if ((values['excluded_holidays'] as List).contains(key)) return false;
    return (values['extra_holidays'] as List).contains(key) ||
        (d.month == 1 && d.day <= 8) ||
        {
          '2-23',
          '3-8',
          '5-1',
          '5-9',
          '6-12',
          '11-4',
        }.contains('${d.month}-${d.day}');
  }

  void validate(String month) {
    for (final item in {
      'rate': 10000000,
      'norm': 74400,
      'class_pct': 30000,
      'zone_pct': 30000,
      'night_pct': 30000,
      'holiday_pct': 30000,
      'adjustment': 1000000000,
      'min_rest': 16800,
      'max_shift': 2400,
    }.entries) {
      fixed(
        '${values[item.key]}',
        max: item.value,
        min: item.key == 'rate' ? 1 : 0,
      );
    }
    if (values['ytd'] != null) fixed('${values['ytd']}', max: 100000000000);
    if ('${values['depot']}'.length > 100 || '${values['role']}'.length > 100) {
      throw const FormatException('Депо и должность — до 100 символов.');
    }
    for (final k in ['extra_holidays', 'excluded_holidays']) {
      for (final v in values[k] as List) {
        final d = wall(v as String);
        if (dayKey(d) != v || monthKey(d) != month) {
          throw const FormatException(
            'Даты праздников должны относиться к выбранному месяцу.',
          );
        }
      }
    }
  }
}

class Entry {
  final String id, kind, note;
  final DateTime start, end;
  final List<(DateTime, DateTime)> breaks;
  final bool planned;
  final int color;
  Entry({
    required this.id,
    required this.start,
    required this.end,
    this.kind = 'Поездная работа',
    this.breaks = const [],
    this.planned = false,
    this.color = 0,
    this.note = '',
  });
  factory Entry.fromJson(Map<String, dynamic> j) => Entry(
    id: '${j['id']}',
    start: wall(j['start'] as String),
    end: wall(j['end'] as String),
    kind: j['kind'] as String,
    breaks: [
      for (final b in j['breaks'] as List)
        (wall(b[0] as String), wall(b[1] as String)),
    ],
    planned: j['planned'] as bool,
    color: (j['color'] as int?) ?? 0,
    note: (j['note'] as String?) ?? '',
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'start': start.toIso8601String().replaceAll('Z', ''),
    'end': end.toIso8601String().replaceAll('Z', ''),
    'kind': kind,
    'breaks': [
      for (final b in breaks)
        [
          b.$1.toIso8601String().replaceAll('Z', ''),
          b.$2.toIso8601String().replaceAll('Z', ''),
        ],
    ],
    'planned': planned,
    'color': color,
    'note': note,
  };
  void validate({DateTime? now}) {
    final minutes = end.difference(start).inMinutes;
    if (start.year < 2025 ||
        start.year > 2098 ||
        minutes <= 0 ||
        minutes > 1440) {
      throw const FormatException(
        'Смена: от 1 минуты до 24 часов, годы 2025–2098.',
      );
    }
    if (kind.trim().isEmpty ||
        kind.length > 80 ||
        note.length > 1000 ||
        color < 0 ||
        color > 5) {
      throw const FormatException('Проверьте название, заметку и цвет.');
    }
    var last = start;
    var unpaid = 0;
    for (final b in breaks) {
      if (b.$1.isBefore(last) || !b.$2.isAfter(b.$1) || b.$2.isAfter(end)) {
        throw const FormatException(
          'Перерывы — внутри смены, по порядку, без пересечений.',
        );
      }
      last = b.$2;
      unpaid += b.$2.difference(b.$1).inMinutes;
    }
    if (unpaid >= minutes) {
      throw const FormatException('Перерывы занимают всю смену.');
    }
    if (!planned && now != null && end.isAfter(now)) {
      throw const FormatException('Смена ещё не завершена. Выберите «План».');
    }
  }

  Iterable<(DateTime, DateTime)> get paid sync* {
    var cursor = start;
    for (final b in breaks) {
      if (b.$1.isAfter(cursor)) yield (cursor, b.$1);
      cursor = b.$2;
    }
    if (end.isAfter(cursor)) yield (cursor, end);
  }
}

class Totals {
  int minutes = 0, night = 0, holiday = 0, shifts = 0;
}

Totals count(
  Iterable<Entry> entries,
  String month,
  Profile p, {
  bool includePlan = false,
}) {
  final begin = wall('$month-01');
  final end = DateTime.utc(begin.year, begin.month + 1);
  final t = Totals();
  for (final s in entries) {
    if (s.planned && !includePlan) continue;
    if (s.start.isBefore(end) && s.end.isAfter(begin)) t.shifts++;
    for (final b in s.paid) {
      var d = b.$1.isBefore(begin) ? begin : b.$1;
      final r = b.$2.isAfter(end) ? end : b.$2;
      while (d.isBefore(r)) {
        t.minutes++;
        if (d.hour >= 22 || d.hour < 6) t.night++;
        if (p.holiday(d)) t.holiday++;
        d = d.add(const Duration(minutes: 1));
      }
    }
  }
  return t;
}

int annualTax(int base) {
  var result = 0, previous = 0;
  for (final (ceiling, percent) in [
    (240000000, 13),
    (500000000, 15),
    (2000000000, 18),
    (5000000000, 20),
    (100000000000000, 22),
  ]) {
    final amount = (base.clamp(previous, ceiling) - previous);
    result += amount * percent;
    previous = ceiling;
    if (base <= ceiling) break;
  }
  return roundDiv(result, 10000) *
      100; // cumulative NDFL rounded to whole rubles
}

Map<String, int> payroll(Totals t, Profile p) {
  final rate = p.number('rate');
  final parts = {
    'base': roundDiv(t.minutes * rate, 60),
    'night': roundDiv(t.night * rate * p.number('night_pct'), 600000),
    'holiday': roundDiv(t.holiday * rate * p.number('holiday_pct'), 600000),
    'class': roundDiv(t.minutes * rate * p.number('class_pct'), 600000),
    'zone': roundDiv(t.minutes * rate * p.number('zone_pct'), 600000),
    'adjustment': p.number('adjustment'),
  };
  final gross = parts.values.fold(0, (a, b) => a + b), ytd = p.number('ytd');
  final tax = annualTax(ytd + gross) - annualTax(ytd);
  return {...parts, 'gross': gross, 'tax': tax, 'net': gross - tax};
}

void conflict(Iterable<Entry> entries, Entry next) {
  if (entries.any(
    (e) =>
        e.id != next.id &&
        e.start.isBefore(next.end) &&
        e.end.isAfter(next.start),
  )) {
    throw const FormatException(
      'Часы пересекаются с другой записью, включая план.',
    );
  }
}

class Archive {
  final int offset;
  final List<Entry> entries;
  final Map<String, Profile> profiles;
  final Map<String, String> marks;
  Archive({
    this.offset = 3,
    List<Entry>? entries,
    Map<String, Profile>? profiles,
    Map<String, String>? marks,
  }) : entries = entries ?? [],
       profiles = profiles ?? {},
       marks = marks ?? {};
  String encode() => jsonEncode({
    'format': 'depopulse',
    'version': 2,
    'offset': offset,
    'profiles': profiles.map((k, v) => MapEntry(k, v.values)),
    'entries': entries.map((e) => e.toJson()).toList(),
    'marks': marks,
  });
  factory Archive.decode(String text) {
    if (utf8.encode(text).length > 4 * 1024 * 1024) {
      throw const FormatException('Файл больше 4 МБ.');
    }
    final j = jsonDecode(text) as Map<String, dynamic>;
    if (j['format'] != 'depopulse' || j['version'] != 2) {
      throw const FormatException('Нужен JSON DepoPulse версии 2.');
    }
    final offset = j['offset'] as int;
    if (offset < 2 || offset > 12) {
      throw const FormatException('UTC-сдвиг: 2–12.');
    }
    final entries = [
      for (final e in j['entries'] as List)
        Entry.fromJson(e as Map<String, dynamic>),
    ];
    if (entries.length > 20000 ||
        entries.map((e) => e.id).toSet().length != entries.length) {
      throw const FormatException('Слишком много записей или повторяются ID.');
    }
    for (final e in entries) {
      e.validate();
    }
    final sorted = [...entries]..sort((a, b) => a.start.compareTo(b.start));
    for (var i = 1; i < sorted.length; i++) {
      if (sorted[i].start.isBefore(sorted[i - 1].end)) {
        throw const FormatException('В файле есть пересекающиеся смены.');
      }
    }
    final profiles = (j['profiles'] as Map<String, dynamic>).map(
      (k, v) => MapEntry(k, Profile(v as Map<String, dynamic>)),
    );
    for (final p in profiles.entries) {
      if (!RegExp(r'^20\d{2}-(0[1-9]|1[0-2])$').hasMatch(p.key)) {
        throw const FormatException('Неверный месяц профиля.');
      }
      p.value.validate(p.key);
    }
    final marks = Map<String, String>.from(j['marks'] as Map? ?? {});
    for (final m in marks.entries) {
      if (dayKey(wall(m.key)) != m.key ||
          !['Выходной', 'Отпуск', 'Больничный'].contains(m.value)) {
        throw const FormatException('Неверная отметка дня.');
      }
    }
    return Archive(
      offset: offset,
      entries: entries,
      profiles: profiles,
      marks: marks,
    );
  }
}

List<String> restWarnings(
  Iterable<Entry> entries,
  String month,
  Profile p, {
  bool includePlan = false,
}) {
  final sorted = entries.where((e) => includePlan || !e.planned).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  final begin = wall('$month-01'),
      end = DateTime.utc(begin.year, begin.month + 1);
  final warnings = <String>[];
  for (var i = 0; i < sorted.length; i++) {
    final e = sorted[i];
    if (!e.start.isBefore(end) || !e.end.isAfter(begin)) continue;
    if (p.number('max_shift') > 0 &&
        e.end.difference(e.start).inMinutes * 100 >
            p.number('max_shift') * 60) {
      warnings.add(
        '${dayKey(e.start)}: явка–сдача дольше личного порога ${p.values['max_shift']} ч.',
      );
    }
    if (i > 0 &&
        p.number('min_rest') > 0 &&
        e.start.difference(sorted[i - 1].end).inMinutes * 100 <
            p.number('min_rest') * 60) {
      warnings.add(
        '${dayKey(e.start)}: межсменный интервал меньше личного порога ${p.values['min_rest']} ч.',
      );
    }
  }
  return warnings;
}
