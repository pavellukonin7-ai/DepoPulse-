
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'model.dart';

class Schedule extends ChangeNotifier {
  static const key = 'depopulse.archive.v2';
  final SharedPreferences preferences;
  Archive data;
  String? loadError;
  Schedule._(this.preferences, this.data, this.loadError);
  static Future<Schedule> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(key);
    if (raw == null) return Schedule._(p, Archive(), null);
    try {
      return Schedule._(p, Archive.decode(raw), null);
    } catch (_) {
      return Schedule._(
        p,
        Archive(),
        'Не удалось прочитать сохранённый график. Исходная копия сохранена; экспортируйте её для восстановления. Запись отключена.',
      );
    }
  }

  Future<void> persist(Archive next) async {
    if (loadError != null) {
      throw const FormatException(
        'Сначала сохраните повреждённую копию и восстановите корректный файл.',
      );
    }
    final encoded = next.encode();
    // Validate the full candidate before replacing the one persisted snapshot.
    Archive.decode(encoded);
    if (!await preferences.setString(key, encoded)) {
      throw const FormatException(
        'Не удалось сохранить график. Проверьте свободное место.',
      );
    }
    data = next;
    notifyListeners();
  }

  Archive copy({
    List<Entry>? entries,
    Map<String, Profile>? profiles,
    Map<String, String>? marks,
    int? offset,
  }) => Archive(
    offset: offset ?? data.offset,
    entries: entries ?? [...data.entries],
    profiles: profiles ?? {...data.profiles},
    marks: marks ?? {...data.marks},
  );
  Future<void> save(Entry entry) async {
    entry.validate(now: accountingNow(data.offset));
    conflict(data.entries, entry);
    await persist(
      copy(entries: [...data.entries.where((e) => e.id != entry.id), entry]),
    );
  }

  Future<void> remove(String id) =>
      persist(copy(entries: data.entries.where((e) => e.id != id).toList()));
  Future<void> mark(DateTime day, String? label) {
    final marks = {...data.marks};
    if (label == null) {
      marks.remove(dayKey(day));
    } else {
      marks[dayKey(day)] = label;
    }
    return persist(copy(marks: marks));
  }

  Future<void> profile(String month, Profile profile, int offset) async {
    profile.validate(month);
    if (data.entries.isNotEmpty && offset != data.offset) {
      throw const FormatException(
        'Время учёта закреплено сменами. Оставьте прежний UTC-сдвиг.',
      );
    }
    await persist(
      copy(profiles: {...data.profiles, month: profile}, offset: offset),
    );
  }

  String backup() =>
      loadError == null ? data.encode() : preferences.getString(key) ?? '';
  Future<void> restore(String text) async {
    final next = Archive.decode(text);
    // Keep the previous bytes even if the current archive cannot be decoded.
    if (!await preferences.setString('$key.before-import', backup())) {
      throw const FormatException(
        'Не удалось сохранить прежнюю копию. Импорт отменён.',
      );
    }
    if (!await preferences.setString(key, next.encode())) {
      throw const FormatException(
        'Не удалось сохранить импорт. Прежний график оставлен.',
      );
    }
    data = next;
    loadError = null;
    notifyListeners();
  }

  Future<void> undoImport() async {
    final old = preferences.getString('$key.before-import');
    if (old == null) throw const FormatException('Нет предыдущей копии.');
    final next = Archive.decode(old);
    if (!await preferences.setString(key, next.encode())) {
      throw const FormatException('Не удалось восстановить копию.');
    }
    data = next;
    loadError = null;
    notifyListeners();
  }

  String csv(String month) {
    String cell(String s) =>
        '"${(RegExp(r'^\s*[=+@\-]').hasMatch(s) ? "'" : "") + s.replaceAll('"', '""')}"';
    final rows = [
      ['Дата явки', 'Явка', 'Сдача', 'Тип работы', 'Статус', 'Заметка'],
    ];
    final begin = wall('$month-01'),
        end = DateTime.utc(
          int.parse(month.substring(0, 4)),
          int.parse(month.substring(5)) + 1,
        );
    for (final e in data.entries.where(
      (e) => e.start.isBefore(end) && e.end.isAfter(begin),
    )) {
      rows.add([
        dayKey(e.start),
        clock(e.start),
        '${dayKey(e.end)} ${clock(e.end)}',
        e.kind,
        e.planned ? 'План' : 'Факт',
        e.note,
      ]);
    }
    return '\uFEFF${rows.map((r) => r.map(cell).join(';')).join('\r\n')}';
  }

  Future<void> seedDemo(DateTime month) async {
    if (data.entries.isNotEmpty || data.marks.isNotEmpty) {
      throw const FormatException('Пример доступен только в пустом графике.');
    }
    final entries = <Entry>[];
    for (final day in [2, 6, 10, 14, 18, 22, 26]) {
      final d = DateTime.utc(month.year, month.month, day, day.isEven ? 20 : 8);
      entries.add(
        Entry(
          id: 'demo-$day',
          start: d,
          end: d.add(const Duration(hours: 12)),
          kind: 'Пример · Ночная',
          color: 1,
          planned: true,
        ),
      );
    }
    await persist(copy(entries: entries));
  }
}
