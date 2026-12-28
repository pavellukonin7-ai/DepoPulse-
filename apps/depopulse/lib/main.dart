import 'dart:convert';
import 'dart:math' as math;

// Material and Cupertino exports retain compatibility with Flutter 3.50.
// ignore_for_file: deprecated_member_use
import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:file_selector/file_selector.dart';
import 'package:share_plus/share_plus.dart';

import 'model.dart';
import 'repository.dart';

const monthNames = [
  'Январь',
  'Февраль',
  'Март',
  'Апрель',
  'Май',
  'Июнь',
  'Июль',
  'Август',
  'Сентябрь',
  'Октябрь',
  'Ноябрь',
  'Декабрь',
];
const colors = [
  Color(0xFFD8EBDD),
  Color(0xFFDCE3F7),
  Color(0xFFF4E4C5),
  Color(0xFFEBDDF1),
  Color(0xFFD5EAF1),
  Color(0xFFEBDDDD),
];
bool get isIOS => defaultTargetPlatform == TargetPlatform.iOS;
String errorText(Object e) => e is FormatException
    ? e.message.toString()
    : 'Не удалось выполнить действие. Повторите попытку.';
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(DepoApp(schedule: await Schedule.load()));
}

class DepoApp extends StatelessWidget {
  final Schedule schedule;
  const DepoApp({super.key, required this.schedule});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'DepoPulse',
    debugShowCheckedModeBanner: false,
    locale: const Locale('ru'),
    supportedLocales: const [Locale('ru')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2457A6)),
      fontFamily: isIOS ? '.SF Pro Text' : null,
    ),
    darkTheme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF8CB5F4),
        brightness: Brightness.dark,
      ),
      fontFamily: isIOS ? '.SF Pro Text' : null,
    ),
    home: Home(schedule: schedule),
  );
}

Future<T?> push<T>(BuildContext c, Widget page) => Navigator.of(c).push<T>(
  isIOS
      ? CupertinoPageRoute<T>(builder: (_) => page)
      : MaterialPageRoute<T>(builder: (_) => page),
);
Future<bool> confirm(
  BuildContext c,
  String title,
  String body, {
  String action = 'Удалить',
}) async {
  if (isIOS) {
    return await showCupertinoDialog<bool>(
          context: c,
          builder: (c) => CupertinoAlertDialog(
            title: Text(title),
            content: Text(body),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Отмена'),
              ),
              CupertinoDialogAction(
                isDestructiveAction: true,
                onPressed: () => Navigator.pop(c, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }
  return await showDialog<bool>(
        context: c,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}

Future<void> showFailure(BuildContext c, Object e) async {
  if (!c.mounted) return;
  if (isIOS) {
    await showCupertinoDialog<void>(
      context: c,
      builder: (c) => CupertinoAlertDialog(
        title: const Text('Проверьте данные'),
        content: Text(errorText(e)),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(c),
            child: const Text('Понятно'),
          ),
        ],
      ),
    );
  } else {
    ScaffoldMessenger.of(
      c,
    ).showSnackBar(SnackBar(content: Text(errorText(e)), showCloseIcon: true));
  }
}

class PageFrame extends StatelessWidget {
  final String title;
  final Widget child;
  final List<Widget> actions;
  final Widget? floating;
  const PageFrame({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.floating,
  });
  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: SafeArea(top: false, child: child),
    floatingActionButton: floating,
  );
}

class Home extends StatefulWidget {
  final Schedule schedule;
  const Home({super.key, required this.schedule});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  late DateTime selected;
  int tab = 0;
  Schedule get s => widget.schedule;
  DateTime get month => DateTime.utc(selected.year, selected.month);
  String get mk => monthKey(month);
  @override
  void initState() {
    super.initState();
    final n = accountingNow(s.data.offset);
    selected = DateTime.utc(n.year, n.month, n.day);
    s.addListener(changed);
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    s.removeListener(changed);
    super.dispose();
  }

  void move(int delta) {
    final d = DateTime.utc(month.year, month.month + delta);
    if (d.year >= 2025 && d.year <= 2098) setState(() => selected = d);
  }

  Future<void> showDay(DateTime date) async {
    setState(() => selected = date);
    final end = date.add(const Duration(days: 1));
    final entries = s.data.entries
        .where((e) => e.start.isBefore(end) && e.end.isAfter(date))
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final mark = s.data.marks[dayKey(date)];
    String detail(Entry e) =>
        '${dayKey(e.start)} ${clock(e.start)} → ${dayKey(e.end)} ${clock(e.end)}\n${e.planned ? 'План' : 'Факт'}';
    final Object? choice;
    if (isIOS) {
      choice = await showCupertinoModalPopup<Object>(
        context: context,
        builder: (c) => CupertinoActionSheet(
          title: Text('Смены · ${dayKey(date)}'),
          message: Text([
            if (mark != null) mark,
            if (entries.isEmpty) 'На этот день смен нет.',
          ].join('\n')),
          actions: [
            for (final e in entries)
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(c, e),
                child: Text('${e.kind}\n${detail(e)}'),
              ),
            if (s.loadError == null)
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(c, 'add'),
                child: const Text('Добавить смену'),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(c),
            child: const Text('Закрыть'),
          ),
        ),
      );
    } else {
      choice = await showModalBottomSheet<Object>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (c) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(c).height * 0.8,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Смены · ${dayKey(date)}',
                      style: Theme.of(c).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  if (mark != null) Text(mark),
                  if (entries.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('На этот день смен нет.'),
                    ),
                  for (final e in entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(e.planned
                          ? Icons.schedule
                          : Icons.check_circle_outline),
                      title: Text(e.kind),
                      subtitle: Text(detail(e)),
                      isThreeLine: true,
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.pop(c, e),
                    ),
                  if (s.loadError == null)
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(c, 'add'),
                      icon: const Icon(Icons.add),
                      label: const Text('Добавить смену'),
                    ),
                  TextButton(
                    onPressed: () => Navigator.pop(c),
                    child: const Text('Закрыть'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (!mounted) return;
    if (choice is Entry) {
      await push(context,
          EntryEditor(schedule: s, day: choice.start, entry: choice));
    } else if (choice == 'add') {
      await add();
    }
  }

  Future<void> add() async {
    final items = [
      'Дневная · 08:00–20:00',
      'Ночная · 20:00–08:00',
      'Окно · 08:00–12:00',
      'Свои часы',
      'Выходной',
      'Отпуск',
      'Больничный',
    ];
    int? choice;
    if (isIOS) {
      choice = await showCupertinoModalPopup<int>(
        context: context,
        builder: (c) => CupertinoActionSheet(
          title: Text(dayKey(selected)),
          actions: [
            for (var i = 0; i < items.length; i++)
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(c, i),
                child: Text(items[i]),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(c),
            child: const Text('Отмена'),
          ),
        ),
      );
    } else {
      choice = await showModalBottomSheet<int>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (c) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Добавить · ${dayKey(selected)}',
                    style: Theme.of(c).textTheme.titleLarge,
                  ),
                ),
                for (var i = 0; i < items.length; i++)
                  ListTile(
                    title: Text(items[i]),
                    onTap: () => Navigator.pop(c, i),
                  ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      );
    }
    if (choice == null || !mounted) return;
    if (choice >= 4) {
      try {
        await s.mark(selected, items[choice]);
      } catch (e) {
        if (mounted) await showFailure(context, e);
      }
      return;
    }
    await push(
      context,
      EntryEditor(schedule: s, day: selected, template: choice),
    );
  }

  @override
  Widget build(BuildContext c) {
    final destinations = [
      const NavigationDestination(
        icon: Icon(Icons.calendar_month_outlined),
        selectedIcon: Icon(Icons.calendar_month),
        label: 'Календарь',
      ),
      const NavigationDestination(
        icon: Icon(Icons.bar_chart_outlined),
        label: 'Итоги',
      ),
      const NavigationDestination(
        icon: Icon(Icons.person_outline),
        label: 'Профиль',
      ),
    ];
    Widget content = tab == 0
        ? calendar(c)
        : tab == 1
        ? Reports(schedule: s, month: mk)
        : SettingsPage(schedule: s, month: mk);
    final expanded = MediaQuery.sizeOf(c).width >= 840;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tab == 0
              ? 'DepoPulse'
              : tab == 1
              ? 'Итоги · $mk'
              : 'Профиль · $mk',
        ),
        actions: tab == 0
            ? [
                IconButton(
                  tooltip: 'Профиль месяца',
                  onPressed: () => setState(() => tab = 2),
                  icon: const Icon(Icons.person_outline),
                ),
              ]
            : [],
      ),
      body: SafeArea(
        top: false,
        child: Row(
          children: [
            if (expanded)
              NavigationRail(
                selectedIndex: tab,
                onDestinationSelected: (i) => setState(() => tab = i),
                labelType: NavigationRailLabelType.all,
                destinations: const [
                  NavigationRailDestination(
                    icon: Icon(Icons.calendar_month),
                    label: Text('Календарь'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.bar_chart),
                    label: Text('Итоги'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.person_outline),
                    label: Text('Профиль'),
                  ),
                ],
              ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: content,
                ),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: tab == 0
          ? FloatingActionButton.extended(
              onPressed: s.loadError == null ? add : null,
              icon: const Icon(Icons.add),
              label: const Text('Добавить'),
            )
          : null,
      bottomNavigationBar: expanded
          ? null
          : isIOS
          ? MediaQuery(
              data: MediaQuery.of(c).copyWith(
                textScaler: MediaQuery.textScalerOf(c).clamp(maxScaleFactor: 1.3),
              ),
              child: CupertinoTabBar(
                height: 64,
                currentIndex: tab,
                onTap: (i) => setState(() => tab = i),
                items: const [
                  BottomNavigationBarItem(
                    icon: Icon(Icons.calendar_month_outlined),
                    label: 'Календарь',
                  ),
                  BottomNavigationBarItem(
                    icon: Icon(Icons.bar_chart_outlined),
                    label: 'Итоги',
                  ),
                  BottomNavigationBarItem(
                    icon: Icon(Icons.person_outline),
                    label: 'Профиль',
                  ),
                ],
              ),
            )
          : NavigationBar(
              selectedIndex: tab,
              onDestinationSelected: (i) => setState(() => tab = i),
              destinations: destinations,
            ),
    );
  }

  Widget calendar(BuildContext c) {
    final profile = s.data.profiles[mk];
    final total = count(s.data.entries, mk, profile ?? Profile());
    final shifts =
        s.data.entries
            .where(
              (e) =>
                  !e.start.isAfter(
                    selected
                        .add(const Duration(days: 1))
                        .subtract(const Duration(minutes: 1)),
                  ) &&
                  e.end.isAfter(selected),
            )
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    final first = DateTime.utc(month.year, month.month);
    final leading = first.weekday - 1;
    final days = DateTime.utc(month.year, month.month + 1, 0).day;
    final cells = ((leading + days + 6) ~/ 7) * 7;
    final scale = MediaQuery.textScalerOf(c).scale(1);
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 110),
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Предыдущий месяц',
              onPressed: mk == '2025-01' ? null : () => move(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                '${monthNames[month.month - 1]} ${month.year}',
                textAlign: TextAlign.center,
                style: Theme.of(c).textTheme.titleLarge,
              ),
            ),
            IconButton(
              tooltip: 'Следующий месяц',
              onPressed: mk == '2098-12' ? null : () => move(1),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () {
              final now = accountingNow(s.data.offset);
              setState(
                () => selected = DateTime.utc(now.year, now.month, now.day),
              );
            },
            child: const Text('Сегодня'),
          ),
        ),
        if (s.loadError != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              s.loadError!,
              style: TextStyle(color: Theme.of(c).colorScheme.error),
            ),
          ),
        LayoutBuilder(
          builder: (c, constraints) {
            final width = math.max(342.0 * math.max(1.0, scale / 1.3), constraints.maxWidth);
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width,
                child: Column(
                  children: [
                    Row(
                      children: [
                        for (final d in [
                          'Пн',
                          'Вт',
                          'Ср',
                          'Чт',
                          'Пт',
                          'Сб',
                          'Вс',
                        ])
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                d,
                                textAlign: TextAlign.center,
                                style: Theme.of(c).textTheme.labelLarge,
                              ),
                            ),
                          ),
                      ],
                    ),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: cells,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 7,
                        crossAxisSpacing: 1,
                        mainAxisSpacing: 3,
                        mainAxisExtent: 86 + math.max(0, scale - 1) * 65,
                      ),
                      itemBuilder: (c, index) {
                        final day = index - leading + 1;
                        if (day < 1 || day > days) {
                          return const SizedBox.shrink();
                        }
                        final date = DateTime.utc(month.year, month.month, day);
                        final entries =
                            s.data.entries
                                .where((e) => dayKey(e.start) == dayKey(date))
                                .toList()
                              ..sort((a, b) => a.start.compareTo(b.start));
                        final mark = s.data.marks[dayKey(date)];
                        final entry = entries.firstOrNull;
                        final active = dayKey(selected) == dayKey(date);
                        final today =
                            dayKey(accountingNow(s.data.offset)) ==
                            dayKey(date);
                        final dark = Theme.of(c).brightness == Brightness.dark;
                        final fill = entry != null
                            ? Color.alphaBlend(
                                colors[entry.color].withValues(
                                  alpha: dark ? 0.25 : 1.0,
                                ),
                                Theme.of(c).colorScheme.surface,
                              )
                            : mark != null
                            ? Theme.of(c).colorScheme.surfaceContainerHighest
                            : Theme.of(c).colorScheme.surfaceContainerLow;
                        return Semantics(
                          selected: active,
                          button: true,
                          label:
                              '${dayKey(date)}${today ? ', сегодня' : ''}, ${entries.length} смен${entry != null ? ', ${entry.kind}, ${clock(entry.start)}–${clock(entry.end)}, ${entry.planned ? 'план' : 'факт'}' : ''}${mark != null ? ', $mark' : ''}',
                          child: ExcludeSemantics(
                            child: Material(
                              color: fill,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(9),
                                side: active
                                    ? BorderSide(
                                        color: Theme.of(c).colorScheme.primary,
                                        width: 2,
                                      )
                                    : BorderSide.none,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => showDay(date),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 2,
                                    vertical: 5,
                                  ),
                                  child: Column(
                                    children: [
                                      Text(
                                        '$day${today ? '·' : ''}',
                                        style: Theme.of(c).textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: today || active
                                                  ? FontWeight.bold
                                                  : null,
                                            ),
                                      ),
                                      if (entry != null) ...[
                                        const SizedBox(height: 3),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            clock(entry.start),
                                            maxLines: 1,
                                            softWrap: false,
                                            style: Theme.of(c).textTheme.labelSmall,
                                          ),
                                        ),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            clock(entry.end),
                                            maxLines: 1,
                                            softWrap: false,
                                            style: Theme.of(c).textTheme.labelSmall,
                                          ),
                                        ),
                                        Text(
                                          entries.length > 1
                                              ? '+${entries.length - 1}'
                                              : entry.planned
                                              ? 'План'
                                              : 'Факт',
                                          maxLines: 1,
                                          softWrap: false,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(
                                            c,
                                          ).textTheme.labelSmall,
                                        ),
                                      ] else if (mark != null)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 6,
                                          ),
                                          child: Text(
                                            mark == 'Выходной'
                                                ? 'Вых'
                                                : mark == 'Отпуск'
                                                ? 'Отп'
                                                : 'Бол',
                                            style: Theme.of(
                                              c,
                                            ).textTheme.labelSmall,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 20, 8, 4),
          child: Text(
            'Факт за месяц: ${durationLabel(total.minutes)}',
            style: Theme.of(c).textTheme.titleMedium,
          ),
        ),
        if (profile == null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => tab = 2),
                child: const Text('Тариф и норма'),
              ),
            ),
          ),
        const Divider(height: 28),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            '${selected.day} ${monthNames[selected.month - 1].toLowerCase()} · ${dayKey(selected)}',
            style: Theme.of(c).textTheme.titleMedium,
          ),
        ),
        if (s.data.marks[dayKey(selected)] case final mark?)
          ListTile(
            leading: const Icon(Icons.event_available),
            title: Text(mark),
            trailing: IconButton(
              tooltip: 'Убрать отметку',
              icon: const Icon(Icons.close),
              onPressed: () async {
                if (await confirm(
                  c,
                  'Убрать отметку?',
                  mark,
                  action: 'Убрать',
                )) {
                  try {
                    await s.mark(selected, null);
                  } catch (e) {
                    if (c.mounted) await showFailure(c, e);
                  }
                }
              },
            ),
          ),
        if (shifts.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 18, 8, 24),
            child: Text(
              'Смен нет. Нажмите «Добавить», чтобы выбрать шаблон или свои часы.',
              style: Theme.of(c).textTheme.bodyLarge,
            ),
          ),
        for (final e in shifts)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 4,
            ),
            leading: Icon(
              e.planned ? Icons.schedule : Icons.check_circle_outline,
            ),
            title: Text(e.kind),
            subtitle: Text(
              '${dayKey(e.start)} ${clock(e.start)} → ${dayKey(e.end)} ${clock(e.end)}\n${e.planned ? 'План' : 'Факт'}${e.breaks.isNotEmpty ? ' · перерывов: ${e.breaks.length}' : ''}${e.note.isNotEmpty ? '\n${e.note}' : ''}',
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                push(c, EntryEditor(schedule: s, day: e.start, entry: e)),
          ),
        if (s.data.entries.any((e) => e.id.startsWith('demo-')))
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'Показаны примерные смены. Они отмечены как план и не являются вашим фактическим графиком.',
            ),
          ),
      ],
    );
  }
}

class FieldBox extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final bool number;
  final int lines;
  final String? identifier;
  const FieldBox(
    this.label,
    this.controller, {
    super.key,
    this.number = false,
    this.lines = 1,
    this.identifier,
  });
  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: Theme.of(c).textTheme.labelLarge),
        const SizedBox(height: 6),
        Semantics(
          identifier: identifier,
          child: isIOS
              ? CupertinoTextField(
                  controller: controller,
                  placeholder: label,
                  padding: const EdgeInsets.all(14),
                  maxLines: lines,
                  keyboardType: number
                      ? const TextInputType.numberWithOptions(decimal: true)
                      : TextInputType.text,
                  style: TextStyle(color: Theme.of(c).colorScheme.onSurface),
                )
              : TextField(
                  controller: controller,
                  maxLines: lines,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    hintText: label,
                  ),
                  keyboardType: number
                      ? const TextInputType.numberWithOptions(decimal: true)
                      : TextInputType.text,
                ),
        ),
      ],
    ),
  );
}

class SaveButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const SaveButton({super.key, this.label = 'Сохранить', this.onPressed});
  @override
  Widget build(BuildContext c) => isIOS
      ? CupertinoButton.filled(onPressed: onPressed, child: Text(label))
      : FilledButton(
          onPressed: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(label),
          ),
        );
}

Future<DateTime?> pickDate(BuildContext c, DateTime value) async {
  if (!isIOS) {
    return showDatePicker(
      context: c,
      initialDate: value,
      firstDate: DateTime(2025),
      lastDate: DateTime(2098, 12, 31),
    );
  }
  var selected = value;
  return await showCupertinoModalPopup<DateTime>(
    context: c,
    builder: (c) => Container(
      height: 340,
      color: CupertinoColors.systemBackground.resolveFrom(c),
      child: SafeArea(
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                CupertinoButton(
                  onPressed: () => Navigator.pop(c, selected),
                  child: const Text('Готово'),
                ),
              ],
            ),
            Expanded(
              child: CupertinoDatePicker(
                mode: CupertinoDatePickerMode.date,
                initialDateTime: value,
                minimumYear: 2025,
                maximumYear: 2098,
                onDateTimeChanged: (d) => selected = d,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<int?> pickTime(BuildContext c, int minutes) async {
  if (!isIOS) {
    final v = await showTimePicker(
      context: c,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    return v == null ? null : v.hour * 60 + v.minute;
  }
  var selected = minutes;
  return await showCupertinoModalPopup<int>(
    context: c,
    builder: (c) => Container(
      height: 320,
      color: CupertinoColors.systemBackground.resolveFrom(c),
      child: SafeArea(
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                CupertinoButton(
                  onPressed: () => Navigator.pop(c, selected),
                  child: const Text('Готово'),
                ),
              ],
            ),
            Expanded(
              child: CupertinoDatePicker(
                mode: CupertinoDatePickerMode.time,
                use24hFormat: true,
                initialDateTime: DateTime(
                  2026,
                  1,
                  1,
                  minutes ~/ 60,
                  minutes % 60,
                ),
                onDateTimeChanged: (d) => selected = d.hour * 60 + d.minute,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class EntryEditor extends StatefulWidget {
  final Schedule schedule;
  final DateTime day;
  final Entry? entry;
  final int? template;
  const EntryEditor({
    super.key,
    required this.schedule,
    required this.day,
    this.entry,
    this.template,
  });
  @override
  State<EntryEditor> createState() => _EntryEditorState();
}

class _EntryEditorState extends State<EntryEditor> {
  late DateTime day;
  late int start, end, color;
  late bool planned, nextDay;
  late TextEditingController kind, note, pause;
  bool saving = false;
  String? error;
  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    day = DateTime.utc(widget.day.year, widget.day.month, widget.day.day);
    start = e != null
        ? e.start.hour * 60 + e.start.minute
        : widget.template == 1
        ? 1200
        : 480;
    end = e != null
        ? e.end.hour * 60 + e.end.minute
        : widget.template == 1
        ? 480
        : widget.template == 2
        ? 720
        : 1200;
    color = e?.color ?? (widget.template ?? 0).clamp(0, 5);
    nextDay = e != null ? dayKey(e.start) != dayKey(e.end) : end <= start;
    planned = e?.planned ?? true;
    kind = TextEditingController(
      text:
          e?.kind ??
          ['Дневная', 'Ночная', 'Окно', 'Поездная работа'][widget.template ??
              3],
    );
    note = TextEditingController(text: e?.note ?? '');
    pause = TextEditingController(
      text:
          e?.breaks.map((b) => '${clock(b.$1)}-${clock(b.$2)}').join(', ') ??
          '',
    );
  }

  @override
  void dispose() {
    kind.dispose();
    note.dispose();
    pause.dispose();
    super.dispose();
  }

  DateTime at(int t) => day.add(Duration(minutes: t));
  Future<void> save() async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final begin = at(start),
          finish = at(end).add(Duration(days: nextDay ? 1 : 0));
      final breaks = <(DateTime, DateTime)>[];
      if (pause.text.trim().isNotEmpty) {
        for (final part in pause.text.split(',')) {
          final match = RegExp(
            r'^\s*(\d{2}):(\d{2})\s*[-–]\s*(\d{2}):(\d{2})\s*$',
          ).firstMatch(part);
          if (match == null) {
            throw const FormatException(
              'Перерыв: 01:00-01:30. Несколько — через запятую.',
            );
          }
          final v = [for (var i = 1; i <= 4; i++) int.parse(match.group(i)!)];
          if (v[0] > 23 || v[2] > 23 || v[1] > 59 || v[3] > 59) {
            throw const FormatException('Проверьте часы перерыва.');
          }
          var a = at(v[0] * 60 + v[1]), b = at(v[2] * 60 + v[3]);
          if (a.isBefore(begin)) a = a.add(const Duration(days: 1));
          if (!b.isAfter(a)) b = b.add(const Duration(days: 1));
          breaks.add((a, b));
        }
      }
      breaks.sort((a, b) => a.$1.compareTo(b.$1));
      await widget.schedule.save(
        Entry(
          id:
              widget.entry?.id ??
              'local-${DateTime.now().microsecondsSinceEpoch}',
          start: begin,
          end: finish,
          kind: kind.text.trim(),
          note: note.text.trim(),
          breaks: breaks,
          planned: planned,
          color: color,
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext c) => PageFrame(
    title: widget.entry == null ? 'Добавить смену' : 'Изменить смену',
    child: ListView(
      key: const ValueKey('entry-form'),
      padding: const EdgeInsets.all(16),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Дата явки'),
          subtitle: Text(dayKey(day)),
          trailing: const Icon(Icons.calendar_today),
          onTap: saving
              ? null
              : () async {
                  final d = await pickDate(c, day);
                  if (d != null && mounted) {
                    setState(() => day = DateTime.utc(d.year, d.month, d.day));
                  }
                },
        ),
        FieldBox('Тип работы', kind, identifier: 'depopulse-field-kind'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Явка'),
          trailing: Text(
            clock(at(start)),
            style: Theme.of(c).textTheme.titleLarge,
          ),
          onTap: saving
              ? null
              : () async {
                  final t = await pickTime(c, start);
                  if (t != null && mounted) {
                    setState(() {
                      start = t;
                      nextDay = end <= start;
                    });
                  }
                },
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Сдача'),
          trailing: Text(
            clock(at(end)),
            style: Theme.of(c).textTheme.titleLarge,
          ),
          onTap: saving
              ? null
              : () async {
                  final t = await pickTime(c, end);
                  if (t != null && mounted) {
                    setState(() {
                      end = t;
                      nextDay = end <= start;
                    });
                  }
                },
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Сдача на следующий день'),
          value: nextDay,
          onChanged: saving ? null : (v) => setState(() => nextDay = v),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Плановая смена'),
          subtitle: const Text(
            'Выключите только после завершения смены. План не входит в итог по факту.',
          ),
          value: planned,
          onChanged: saving ? null : (v) => setState(() => planned = v),
        ),
        const SizedBox(height: 20),
        FieldBox('Неоплачиваемые перерывы · ЧЧ:ММ-ЧЧ:ММ', pause,
          identifier: 'depopulse-field-breaks'),
        const Padding(
          padding: EdgeInsets.only(bottom: 16),
          child: Text(
            'Например: 01:00-01:30, 04:00-04:15. Перерывы исключаются из оплачиваемых, ночных и праздничных часов.',
          ),
        ),
        Text('Цвет смены', style: Theme.of(c).textTheme.labelLarge),
        Wrap(
          spacing: 8,
          children: [
            for (var i = 0; i < colors.length; i++)
              Semantics(
                label: 'Цвет ${i + 1}',
                selected: i == color,
                child: IconButton(
                  tooltip: 'Цвет ${i + 1}',
                  style: IconButton.styleFrom(
                    backgroundColor: colors[i],
                    foregroundColor: const Color(0xFF18263A),
                  ),
                  onPressed: () => setState(() => color = i),
                  icon: Icon(i == color ? Icons.check : Icons.circle_outlined),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        FieldBox('Заметка · необязательно', note, lines: 3,
          identifier: 'depopulse-field-note'),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(c).colorScheme.error),
            ),
          ),
        SaveButton(
          onPressed: saving ? null : save,
          label: saving ? 'Сохранение…' : 'Сохранить смену',
        ),
        if (widget.entry != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: TextButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (await confirm(
                        c,
                        'Удалить смену?',
                        widget.entry!.kind,
                      )) {
                        try {
                          await widget.schedule.remove(widget.entry!.id);
                          if (c.mounted) Navigator.pop(c);
                        } catch (e) {
                          if (c.mounted) await showFailure(c, e);
                        }
                      }
                    },
              child: const Text('Удалить смену'),
            ),
          ),
        const SizedBox(height: 32),
      ],
    ),
  );
}

class Reports extends StatefulWidget {
  final Schedule schedule;
  final String month;
  const Reports({super.key, required this.schedule, required this.month});
  @override
  State<Reports> createState() => _ReportsState();
}

class _ReportsState extends State<Reports> {
  bool plan = false;
  @override
  Widget build(BuildContext c) {
    final p = widget.schedule.data.profiles[widget.month];
    final t = count(
      widget.schedule.data.entries,
      widget.month,
      p ?? Profile(),
      includePlan: plan,
    );
    final pay = payroll(t, p ?? Profile());
    final delta =
        t.minutes - (p == null ? 0 : roundDiv(p.number('norm') * 60, 100));
    Widget row(String title, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(title)),
          const SizedBox(width: 16),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: Theme.of(c).textTheme.titleMedium,
            ),
          ),
        ],
      ),
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Включить введённый план'),
          subtitle: Text(
            plan ? 'Прогноз по факту и плану' : 'Только фактические смены',
          ),
          value: plan,
          onChanged: (v) => setState(() => plan = v),
        ),
        const Divider(height: 28),
        row('Всего', durationLabel(t.minutes)),
        row('Ночные · 22:00–06:00', durationLabel(t.night)),
        row('Праздничные', durationLabel(t.holiday)),
        row('Смены', t.shifts.toString()),
        if (p == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'Для расчёта зарплаты сохраните тариф и норму этого месяца в «Профиль».',
            ),
          )
        else ...[
          row('Норма месяца', '${p.values['norm']} ч'),
          row(
            delta >= 0 ? 'Сверх нормы' : 'До нормы',
            durationLabel(delta.abs()),
          ),
          const Divider(height: 28),
          Text(
            'Предварительная зарплата',
            style: Theme.of(c).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          row('По тарифу', money(pay['base']!)),
          row('Ночные · +${p.values['night_pct']}%', money(pay['night']!)),
          row(
            'Праздничные · +${p.values['holiday_pct']}%',
            money(pay['holiday']!),
          ),
          row('Классность · ${p.values['class_pct']}%', money(pay['class']!)),
          row('Зональная · ${p.values['zone_pct']}%', money(pay['zone']!)),
          row('Прочие начисления', money(pay['adjustment']!)),
          row('Начислено', money(pay['gross']!)),
          row('НДФЛ', money(pay['tax']!)),
          row('Оценка на руки', money(pay['net']!)),
          const SizedBox(height: 16),
          Text(
            p.values['ytd'] == null
                ? 'База НДФЛ до месяца не задана — условно принята за 0 ₽. Укажите её в профиле.'
                : 'База НДФЛ до месяца: ${p.values['ytd']} ₽, введена вручную.',
          ),
        ],
        const SizedBox(height: 20),
        const Text(
          'Сверх нормы не означает подтверждённые сверхурочные: их доплата автоматически не включена. Праздники РФ учитываются по датам; перенос выходного сам по себе не даёт праздничной доплаты.\n\nНДФЛ — оценка общей базы резидента РФ без вычетов и иных удержаний. Точная зарплата зависит от табеля и правил работодателя. Полной проверки РТО пока нет.',
        ),
        if (p != null)
          ...restWarnings(
            widget.schedule.data.entries,
            widget.month,
            p,
            includePlan: plan,
          ).map(
            (w) => Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(w),
            ),
          ),
        if (plan)
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: Text(
              'Прогноз учитывает только внесённые смены. Оставшиеся дни не экстраполируются.',
            ),
          ),
        const SizedBox(height: 30),
      ],
    );
  }
}

class SettingsPage extends StatelessWidget {
  final Schedule schedule;
  final String month;
  const SettingsPage({super.key, required this.schedule, required this.month});
  Future<void> share(
    BuildContext c,
    String text,
    String name,
    String mime,
  ) async {
    final box = c.findRenderObject() as RenderBox?;
    await Share.shareXFiles(
      [XFile.fromData(utf8.encode(text), mimeType: mime, name: name)],
      fileNameOverrides: [name],
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    );
  }

  Future<void> import(BuildContext c) async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'JSON DepoPulse',
            extensions: ['json'],
            uniformTypeIdentifiers: ['public.json'],
          ),
        ],
      );
      if (file == null) return;
      if (await file.length() > 4 * 1024 * 1024) {
        throw const FormatException('Файл больше 4 МБ.');
      }
      final text = await file.readAsString();
      final candidate = Archive.decode(text);
      if (!c.mounted) return;
      if (await confirm(
        c,
        'Заменить график?',
        'В файле ${candidate.entries.length} смен. Текущий график будет заменён. Прежняя копия сохранится для отмены импорта.',
        action: 'Заменить',
      )) {
        await schedule.restore(text);
      }
    } catch (e) {
      if (c.mounted) await showFailure(c, e);
    }
  }

  @override
  Widget build(BuildContext c) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text(month, style: Theme.of(c).textTheme.titleLarge),
      const SizedBox(height: 8),
      const Text(
        'У каждого месяца свой тариф и норма. Выберите месяц в календаре, чтобы настроить его.',
      ),
      const SizedBox(height: 12),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.tune),
        title: const Text('Тариф, норма и доплаты'),
        subtitle: Text(
          schedule.data.profiles[month] == null
              ? 'Для месяца ещё не заданы'
              : 'Тариф ${schedule.data.profiles[month]!.values['rate']} ₽/ч · норма ${schedule.data.profiles[month]!.values['norm']} ч',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => push(c, ProfileEditor(schedule: schedule, month: month)),
      ),
      const Divider(height: 32),
      Text('Данные на устройстве', style: Theme.of(c).textTheme.titleLarge),
      const SizedBox(height: 12),
      Text(
        'Смены хранятся на этом телефоне. Автоматической синхронизации с Telegram или другим телефоном пока нет. Для переноса используйте JSON. В боте — команда /backup. Время учёта: UTC+${schedule.data.offset}.',
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.ios_share),
        title: const Text('Сохранить резервную копию JSON'),
        subtitle: const Text('Смены, отметки и месячные настройки'),
        onTap: () async {
          try {
            await share(
              c,
              schedule.backup(),
              'DepoPulse_backup.json',
              'application/json',
            );
          } catch (e) {
            if (c.mounted) await showFailure(c, e);
          }
        },
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.file_open_outlined),
        title: const Text('Импортировать JSON'),
        subtitle: const Text('Из бота или другого телефона'),
        onTap: () => import(c),
      ),
      if (schedule.preferences.containsKey('${Schedule.key}.before-import'))
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.undo),
          title: const Text('Отменить последний импорт'),
          onTap: () async {
            if (await confirm(
              c,
              'Вернуть прежний график?',
              'Текущие записи будут заменены копией до последнего импорта.',
              action: 'Вернуть',
            )) {
              try {
                await schedule.undoImport();
              } catch (e) {
                if (c.mounted) await showFailure(c, e);
              }
            }
          },
        ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.table_view_outlined),
        title: Text('Экспорт CSV · $month'),
        onTap: () async {
          try {
            await share(
              c,
              schedule.csv(month),
              'DepoPulse_$month.csv',
              'text/csv',
            );
          } catch (e) {
            if (c.mounted) await showFailure(c, e);
          }
        },
      ),
      if (schedule.data.entries.isEmpty && schedule.data.marks.isEmpty)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.visibility_outlined),
          title: const Text('Показать пример графика'),
          subtitle: const Text('Семь примерных плановых смен, можно удалить'),
          onTap: () async {
            try {
              await schedule.seedDemo(wall('$month-01'));
            } catch (e) {
              if (c.mounted) await showFailure(c, e);
            }
          },
        ),
      const Divider(height: 32),
      const Text(
        'DepoPulse 0.2.1\nЛичный учёт смен локомотивной бригады.\nУдаление приложения может удалить локальные данные. Сохраняйте резервные копии.',
      ),
      const SizedBox(height: 30),
    ],
  );
}

class ProfileEditor extends StatefulWidget {
  final Schedule schedule;
  final String month;
  const ProfileEditor({super.key, required this.schedule, required this.month});
  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  late Profile original;
  late Map<String, TextEditingController> fields;
  late TextEditingController offset;
  bool saving = false;
  String? error;
  final labels = {
    'depot': 'Депо',
    'role': 'Должность',
    'rate': 'Часовая ставка · ₽/ч',
    'norm': 'Норма этого месяца · ч',
    'class_pct': 'Классность · % от тарифа',
    'zone_pct': 'Зональная доплата · % от тарифа',
    'night_pct': 'Ночная доплата · % от тарифа',
    'holiday_pct': 'Праздничная доплата · % от тарифа',
    'adjustment': 'Прочие начисления за месяц · ₽',
    'ytd': 'База НДФЛ до этого месяца · ₽',
    'min_rest': 'Личный порог отдыха · ч (0 — отключён)',
    'max_shift': 'Личный порог длины смены · ч (0 — отключён)',
    'extra_holidays': 'Дополнительные праздничные даты',
    'excluded_holidays': 'Даты без праздничной доплаты',
  };
  @override
  void initState() {
    super.initState();
    original = widget.schedule.data.profiles[widget.month] ?? Profile();
    fields = {
      for (final k in labels.keys)
        k: TextEditingController(
          text: original.values[k] is List
              ? (original.values[k] as List).join(', ')
              : '${original.values[k] ?? ''}',
        ),
    };
    offset = TextEditingController(text: '${widget.schedule.data.offset}');
  }

  @override
  void dispose() {
    for (final f in fields.values) {
      f.dispose();
    }
    offset.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final values = {...original.values};
      for (final k in fields.keys) {
        if (k.endsWith('_holidays')) {
          values[k] = fields[k]!.text.trim().isEmpty
              ? <String>[]
              : fields[k]!.text.split(',').map((s) => s.trim()).toList();
        } else {
          values[k] = k == 'ytd' && fields[k]!.text.trim().isEmpty
              ? null
              : fields[k]!.text.trim();
        }
      }
      final utc = int.tryParse(offset.text.trim());
      if (utc == null || utc < 2 || utc > 12) {
        throw const FormatException('UTC-сдвиг: целое число от 2 до 12.');
      }
      await widget.schedule.profile(widget.month, Profile(values), utc);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext c) => PageFrame(
    title: 'Профиль · ${widget.month}',
    child: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Ставку указывайте в рублях за час. Классность и зональную доплату — в процентах. Норма берётся из вашего графика или табеля.',
        ),
        const SizedBox(height: 20),
        for (final k in [
          'depot',
          'role',
          'rate',
          'norm',
          'class_pct',
          'zone_pct',
        ])
          FieldBox(
            labels[k]!,
            fields[k]!,
            identifier: 'depopulse-field-$k',
            number: !['depot', 'role'].contains(k),
          ),
        FieldBox(
          'Единое время учёта · UTC+ (Москва — 3)',
          offset,
          identifier: 'depopulse-field-offset',
          number: true,
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Доплаты, налог и личные пороги'),
          children: [
            for (final k in [
              'night_pct',
              'holiday_pct',
              'adjustment',
              'ytd',
              'min_rest',
              'max_shift',
            ])
              FieldBox(labels[k]!, fields[k]!, number: true,
                identifier: 'depopulse-field-$k'),
            const Text(
              'НДФЛ: база до выбранного месяца. Пустое поле — неизвестна, для оценки принимается 0 ₽. Пороги отдыха — личные напоминания, полной проверки РТО нет.',
            ),
            const SizedBox(height: 16),
          ],
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Особые праздничные даты'),
          children: [
            for (final k in ['extra_holidays', 'excluded_holidays'])
              FieldBox(labels[k]!, fields[k]!, identifier: 'depopulse-field-$k'),
            const Text(
              'Даты выбранного месяца через запятую: ГГГГ-ММ-ДД. Исключения имеют приоритет. Праздничные часы отпуска и больничного не начисляются.',
            ),
            const SizedBox(height: 16),
          ],
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(c).colorScheme.error),
            ),
          ),
        const SizedBox(height: 16),
        SaveButton(
          onPressed: saving ? null : save,
          label: saving ? 'Сохранение…' : 'Сохранить профиль',
        ),
        const SizedBox(height: 36),
      ],
    ),
  );
}

