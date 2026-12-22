import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

late SharedPreferences store;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  store = await SharedPreferences.getInstance();
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(brightness: Brightness.dark, colorSchemeSeed: const Color(0xFFA78BFA)),
    builder: (_, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
    home: const Home(),
  ));
}

List<dynamic> load(String key, [List<dynamic> fallback = const []]) {
  final s = store.getString(key);
  return s == null ? List.of(fallback) : jsonDecode(s) as List;
}

void save(String key, Object value) => store.setString(key, jsonEncode(value));

Future<String?> ask(BuildContext context, String title) {
  var text = '';
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(autofocus: true, onChanged: (v) => text = v),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(c, text.trim()), child: const Text('حفظ')),
      ],
    ),
  );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  final tasks = load('tasks');
  final expenses = load('expenses');
  final feeds = load('feeds', [
    'https://feeds.bbci.co.uk/arabic/rss.xml',
    'https://blog.playstation.com/feed/',
  ]);
  Map<String, dynamic>? weather;
  List<dynamic> news = load('news');
  String status = '';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final w = store.getString('weather');
    if (w != null) weather = jsonDecode(w) as Map<String, dynamic>;
    refresh();
  }

  Future<String> get(String url) async {
    final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    return utf8.decode(r.bodyBytes, allowMalformed: true);
  }

  Future<void> refresh() async {
    if (busy) return;
    setState(() => busy = true);
    var failed = false;

    // الطقس: الجزائر العاصمة
    try {
      final body = await get('https://api.open-meteo.com/v1/forecast'
          '?latitude=36.75&longitude=3.06'
          '&current=temperature_2m,relative_humidity_2m,wind_speed_10m'
          '&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max'
          '&timezone=auto');
      weather = jsonDecode(body) as Map<String, dynamic>;
      weather!['saved'] = DateTime.now().toString().substring(0, 16);
      save('weather', weather!);
    } catch (_) {
      failed = true;
    }

    // الأخبار: RSS و Atom
    final fresh = <Map<String, String>>[];
    for (final url in feeds) {
      try {
        final doc = XmlDocument.parse(await get(url as String));
        final items = [...doc.findAllElements('item'), ...doc.findAllElements('entry')];
        for (final i in items.take(15)) {
          final title = i.getElement('title')?.innerText.trim() ?? '';
          final link = i.getElement('link');
          final href = link?.getAttribute('href') ?? link?.innerText.trim() ?? '';
          if (title.isNotEmpty && !fresh.any((n) => n['title'] == title)) {
            fresh.add({'title': title, 'link': href, 'source': Uri.parse(url).host});
          }
        }
      } catch (_) {
        failed = true;
      }
    }
    if (fresh.isNotEmpty) {
      news = fresh;
      save('news', news);
    }

    if (!mounted) return;
    setState(() {
      busy = false;
      status = failed ? 'تعذر تحديث بعض البيانات، نعرض آخر نسخة محفوظة' : '';
    });
  }

  Future<void> add() async {
    if (tab == 0) {
      final t = await ask(context, 'مهمة جديدة');
      if (t != null && t.isNotEmpty) tasks.add({'title': t, 'done': false});
      save('tasks', tasks);
    } else if (tab == 1) {
      final t = await ask(context, 'مبلغ المصروف (دج)');
      final a = int.tryParse(t ?? '');
      if (a != null && a > 0) expenses.insert(0, {'amount': a, 'date': DateTime.now().toString().substring(0, 10)});
      save('expenses', expenses);
    } else {
      final t = await ask(context, 'رابط خلاصة RSS');
      if (t != null && t.startsWith('https://')) {
        feeds.add(t);
        save('feeds', feeds);
        await refresh();
      }
    }
    if (mounted) setState(() {});
  }

  Widget tasksPage() => ListView(children: [
        if (tasks.isEmpty) const ListTile(title: Text('لا مهام بعد. اضغط + للإضافة.')),
        for (final t in tasks)
          Dismissible(
            key: ObjectKey(t),
            onDismissed: (_) => setState(() {
              tasks.remove(t);
              save('tasks', tasks);
            }),
            child: Card(
              child: CheckboxListTile(
                title: Text(t['title'] as String),
                value: t['done'] as bool,
                onChanged: (v) => setState(() {
                  t['done'] = v;
                  save('tasks', tasks);
                }),
              ),
            ),
          ),
      ]);

  Widget moneyPage() {
    final month = DateTime.now().toString().substring(0, 7);
    final total = expenses
        .where((e) => (e['date'] as String).startsWith(month))
        .fold<int>(0, (s, e) => s + (e['amount'] as int));
    return ListView(children: [
      Card(child: ListTile(title: const Text('مصاريف هذا الشهر'), subtitle: Text('$total دج', style: const TextStyle(fontSize: 34)))),
      for (final e in expenses)
        ListTile(title: Text('${e['amount']} دج'), subtitle: Text(e['date'] as String)),
    ]);
  }

  Widget weatherPage() {
    final w = weather;
    if (w == null) return const Center(child: Text('لا بيانات بعد. اتصل بالإنترنت ثم حدّث.'));
    final c = w['current'], d = w['daily'];
    return ListView(children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const Text('الجزائر العاصمة'),
            Text('${c['temperature_2m']}°', style: const TextStyle(fontSize: 64)),
            Text('الرطوبة ${c['relative_humidity_2m']}% • الرياح ${c['wind_speed_10m']} كم/س'),
            Text('آخر تحديث: ${w['saved']}'),
          ]),
        ),
      ),
      for (var i = 0; i < (d['time'] as List).length; i++)
        ListTile(
          title: Text('${d['time'][i]}'),
          subtitle: Text('احتمال المطر ${d['precipitation_probability_max'][i] ?? '-'}%'),
          trailing: Text('${d['temperature_2m_max'][i]}° / ${d['temperature_2m_min'][i]}°'),
        ),
      const Center(child: Text('بيانات الطقس: Open-Meteo.com')),
    ]);
  }

  Widget newsPage() => ListView(children: [
        if (news.isEmpty) const ListTile(title: Text('لا أخبار محفوظة بعد.')),
        for (final n in news)
          Card(
            child: ListTile(
              title: Text(n['title'] as String),
              subtitle: Text(n['source'] as String),
              trailing: const Icon(Icons.copy),
              onTap: () {
                Clipboard.setData(ClipboardData(text: n['link'] as String));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('نُسخ رابط المقال')));
              },
            ),
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    const titles = ['المهام', 'المالية', 'الطقس', 'الأخبار'];
    return Scaffold(
      appBar: AppBar(title: Text(titles[tab]), actions: [
        IconButton(onPressed: busy ? null : refresh, tooltip: 'تحديث', icon: const Icon(Icons.refresh)),
      ]),
      body: Column(children: [
        if (busy) const LinearProgressIndicator(),
        if (status.isNotEmpty && tab > 1) Padding(padding: const EdgeInsets.all(8), child: Text(status)),
        Expanded(child: [tasksPage, moneyPage, weatherPage, newsPage][tab]()),
      ]),
      floatingActionButton: tab == 2 ? null : FloatingActionButton(onPressed: add, child: const Icon(Icons.add)),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.check_circle_outline), label: 'المهام'),
          NavigationDestination(icon: Icon(Icons.wallet), label: 'المالية'),
          NavigationDestination(icon: Icon(Icons.cloud_outlined), label: 'الطقس'),
          NavigationDestination(icon: Icon(Icons.article_outlined), label: 'الأخبار'),
        ],
      ),
    );
  }
}
