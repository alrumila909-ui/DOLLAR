import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

typedef Row_ = Map<String, Object?>;

// ───────────── قاعدة البيانات ─────────────
class Db {
  static late Database d;
  static Future<void> init() async {
    final path = p.join(await getDatabasesPath(), 'vault.db');
    d = await openDatabase(path, version: 1, onCreate: (db, v) async {
      await db.execute(
          'CREATE TABLE customers(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, phone TEXT, deleted INTEGER DEFAULT 0)');
      await db.execute(
          'CREATE TABLE notes(id INTEGER PRIMARY KEY AUTOINCREMENT, serial TEXT NOT NULL, denom TEXT, series TEXT, cond TEXT, image TEXT, customer_id INTEGER, status TEXT, created TEXT, deleted INTEGER DEFAULT 0)');
      await db.execute(
          'CREATE TABLE moves(id INTEGER PRIMARY KEY AUTOINCREMENT, note_id INTEGER, at TEXT, kind TEXT, who TEXT, memo TEXT)');
      await db.execute('CREATE INDEX idx_serial ON notes(serial)');
    });
  }
}

String nowStr() =>
    DateTime.now().toIso8601String().substring(0, 16).replaceFirst('T', ' ');

String? extractSerial(String text) {
  final re = RegExp(r'[A-L]{1,2}\d{8}[A-Z*]');
  final whole = text.toUpperCase().replaceAll(RegExp(r'[\s\-]'), '');
  final m = re.firstMatch(whole);
  if (m != null) return m.group(0);
  for (final line in text.toUpperCase().split('\n')) {
    final l = line.replaceAll(RegExp(r'[\s\-]'), '');
    final mm = re.firstMatch(l);
    if (mm != null) return mm.group(0);
  }
  return null;
}

void snack(BuildContext c, String m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

Future<List<String>?> askFields(
    BuildContext c, String title, List<String> labels) {
  final ctrls = labels.map((_) => TextEditingController()).toList();
  return showDialog<List<String>>(
    context: c,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < labels.length; i++)
          TextField(
              controller: ctrls[i],
              decoration: InputDecoration(labelText: labels[i])),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(
            onPressed: () =>
                Navigator.pop(ctx, ctrls.map((e) => e.text.trim()).toList()),
            child: const Text('حفظ')),
      ],
    ),
  );
}

// ───────────── التطبيق ─────────────
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Db.init();
  runApp(const VaultApp());
}

class VaultApp extends StatelessWidget {
  const VaultApp({super.key});
  ThemeData _t(Brightness b) => ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF0B2A5B),
            secondary: const Color(0xFFC9A227),
            brightness: b),
      );
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'خزنة الدولار',
        debugShowCheckedModeBanner: false,
        theme: _t(Brightness.light),
        darkTheme: _t(Brightness.dark),
        themeMode: ThemeMode.system,
        builder: (c, w) =>
            Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Gate(),
      );
}

// ───────────── قفل PIN ─────────────
String hashPin(String pin) =>
    sha256.convert(utf8.encode('vault-$pin')).toString();

class Gate extends StatefulWidget {
  const Gate({super.key});
  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  String? _pin;
  bool _ready = false, _ok = false;
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((pr) {
      setState(() {
        _pin = pr.getString('pin');
        _ready = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_ok) return const Home();
    return PinScreen(
      setup: _pin == null,
      onDone: (pin) async {
        final h = hashPin(pin);
        if (_pin == null) {
          final pr = await SharedPreferences.getInstance();
          await pr.setString('pin', h);
          _pin = h;
          setState(() => _ok = true);
          return true;
        }
        if (h == _pin) {
          setState(() => _ok = true);
          return true;
        }
        return false;
      },
    );
  }
}

class PinScreen extends StatefulWidget {
  final bool setup;
  final Future<bool> Function(String) onDone;
  const PinScreen({super.key, required this.setup, required this.onDone});
  @override
  State<PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<PinScreen> {
  final c = TextEditingController();
  String? err;
  Future<void> submit() async {
    if (c.text.length < 4) {
      setState(() => err = 'الرمز 4 أرقام على الأقل');
      return;
    }
    final ok = await widget.onDone(c.text);
    if (!ok && mounted) setState(() => err = 'رمز خاطئ');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.lock, size: 64),
              const SizedBox(height: 12),
              Text(widget.setup ? 'أنشئ رمز PIN جديد' : 'أدخل رمز PIN',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 16),
              TextField(
                controller: c,
                obscureText: true,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                maxLength: 8,
                decoration: InputDecoration(
                    errorText: err, border: const OutlineInputBorder()),
                onSubmitted: (_) => submit(),
              ),
              FilledButton(onPressed: submit, child: const Text('متابعة')),
            ]),
          ),
        ),
      );
}

// ───────────── الصفحة الرئيسية ─────────────
class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int i = 0;
  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      const NotesPage(key: ValueKey('n')),
      const CustomersPage(key: ValueKey('c')),
      const MorePage(key: ValueKey('m')),
    ];
    return Scaffold(
      body: pages[i],
      bottomNavigationBar: NavigationBar(
        selectedIndex: i,
        onDestinationSelected: (v) => setState(() => i = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.payments), label: 'الأوراق'),
          NavigationDestination(icon: Icon(Icons.people), label: 'العملاء'),
          NavigationDestination(icon: Icon(Icons.more_horiz), label: 'المزيد'),
        ],
      ),
    );
  }
}

// ───────────── الأوراق ─────────────
class NotesPage extends StatefulWidget {
  const NotesPage({super.key});
  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  String q = '';
  List<Row_> rows = [];
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await Db.d.rawQuery(
        "SELECT n.*, c.name AS cname FROM notes n LEFT JOIN customers c ON c.id=n.customer_id WHERE n.deleted=0 AND (n.serial LIKE ? OR IFNULL(c.name,'') LIKE ?) ORDER BY n.id DESC",
        ['%$q%', '%$q%']);
    if (mounted) setState(() => rows = r);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('خزنة الدولار')),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'بحث بالسيريال أو اسم العميل',
                  border: OutlineInputBorder()),
              onChanged: (v) {
                q = v.trim();
                load();
              },
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? const Center(child: Text('لا توجد أوراق'))
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (c, k) {
                      final r = rows[k];
                      final img = r['image'] as String?;
                      return ListTile(
                        leading: img != null && File(img).existsSync()
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.file(File(img),
                                    width: 56, height: 40, fit: BoxFit.cover))
                            : const Icon(Icons.attach_money),
                        title: Text(r['serial'] as String,
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.right),
                        subtitle: Text(
                            '${r['denom'] ?? ''} دولار • ${r['cname'] ?? 'بدون مالك'}'),
                        trailing: Chip(
                            label: Text(r['status'] == 'out' ? 'مُسلَّمة' : 'في العهدة')),
                        onTap: () async {
                          await Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => NoteDetail(id: r['id'] as int)));
                          load();
                        },
                      );
                    },
                  ),
          ),
        ]),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () async {
            await Navigator.push(context,
                MaterialPageRoute(builder: (_) => const AddNotePage()));
            load();
          },
          icon: const Icon(Icons.document_scanner),
          label: const Text('مسح ورقة'),
        ),
      );
}

// ───────────── إضافة ورقة ─────────────
class AddNotePage extends StatefulWidget {
  const AddNotePage({super.key});
  @override
  State<AddNotePage> createState() => _AddNotePageState();
}

class _AddNotePageState extends State<AddNotePage> {
  final serial = TextEditingController(), series = TextEditingController();
  String denom = '100', cond = 'جيدة';
  int? cust;
  String? img, hint;
  bool busy = false;
  List<Row_> custs = [];

  @override
  void initState() {
    super.initState();
    Db.d
        .query('customers', where: 'deleted=0', orderBy: 'name')
        .then((v) => setState(() => custs = v));
  }

  Future<void> pick(ImageSource src) async {
    final x = await ImagePicker().pickImage(source: src, imageQuality: 90);
    if (x == null) return;
    setState(() {
      img = x.path;
      busy = true;
      hint = null;
    });
    final rec = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final res = await rec.processImage(InputImage.fromFilePath(x.path));
      final sn = extractSerial(res.text);
      setState(() {
        if (sn != null) {
          serial.text = sn;
          hint = 'تمت قراءة السيريال. راجعه قبل الحفظ.';
        } else {
          hint = 'لم يُقرأ السيريال. أدخله يدوياً أو أعد التصوير.';
        }
      });
    } catch (e) {
      setState(() => hint = 'تعذرت القراءة: $e');
    } finally {
      await rec.close();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    final sn = serial.text.trim().toUpperCase();
    if (sn.isEmpty) {
      snack(context, 'أدخل السيريال');
      return;
    }
    final dup = await Db.d
        .query('notes', where: 'serial=? AND deleted=0', whereArgs: [sn]);
    if (dup.isNotEmpty && mounted) {
      final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('سيريال مكرر'),
          content: const Text('هذا السيريال مسجل سابقاً. هل تريد الحفظ على أي حال؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('حفظ')),
          ],
        ),
      );
      if (go != true) return;
    }
    String? saved;
    if (img != null) {
      final dir = Directory(
          p.join((await getApplicationDocumentsDirectory()).path, 'images'));
      await dir.create(recursive: true);
      saved = p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}.jpg');
      await File(img!).copy(saved);
    }
    final now = nowStr();
    final id = await Db.d.insert('notes', {
      'serial': sn,
      'denom': denom,
      'series': series.text.trim(),
      'cond': cond,
      'image': saved,
      'customer_id': cust,
      'status': 'in',
      'created': now,
    });
    String who = 'بدون مالك';
    for (final c in custs) {
      if (c['id'] == cust) who = c['name'] as String;
    }
    await Db.d.insert('moves',
        {'note_id': id, 'at': now, 'kind': 'استلام', 'who': who, 'memo': ''});
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('ورقة جديدة')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (img != null)
            ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(File(img!), height: 180, fit: BoxFit.cover)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: busy ? null : () => pick(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('تصوير'))),
            const SizedBox(width: 8),
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: busy ? null : () => pick(ImageSource.gallery),
                    icon: const Icon(Icons.photo),
                    label: const Text('من المعرض'))),
          ]),
          if (busy) const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator()),
          if (hint != null) Padding(padding: const EdgeInsets.all(8), child: Text(hint!)),
          const SizedBox(height: 8),
          TextField(
            controller: serial,
            textDirection: TextDirection.ltr,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
                labelText: 'السيريال', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: denom,
            decoration: const InputDecoration(labelText: 'الفئة', border: OutlineInputBorder()),
            items: ['1', '2', '5', '10', '20', '50', '100']
                .map((e) => DropdownMenuItem(value: e, child: Text('$e دولار')))
                .toList(),
            onChanged: (v) => setState(() => denom = v!),
          ),
          const SizedBox(height: 12),
          TextField(
              controller: series,
              decoration: const InputDecoration(
                  labelText: 'السلسلة (مثال: 2017A)', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: cond,
            decoration: const InputDecoration(labelText: 'الحالة', border: OutlineInputBorder()),
            items: ['جديدة', 'جيدة', 'مستعملة', 'متضررة']
                .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                .toList(),
            onChanged: (v) => setState(() => cond = v!),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            value: cust,
            decoration: const InputDecoration(labelText: 'المالك', border: OutlineInputBorder()),
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('بدون مالك')),
              ...custs.map((e) => DropdownMenuItem<int?>(
                  value: e['id'] as int, child: Text(e['name'] as String))),
            ],
            onChanged: (v) => setState(() => cust = v),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
              onPressed: busy ? null : save,
              icon: const Icon(Icons.save),
              label: const Text('حفظ')),
          const SizedBox(height: 8),
          const Text(
              'تنبيه: قراءة السيريال لا تثبت أن الورقة أصلية.',
              textAlign: TextAlign.center),
        ]),
      );
}

// ───────────── تفاصيل الورقة ─────────────
class NoteDetail extends StatefulWidget {
  final int id;
  const NoteDetail({super.key, required this.id});
  @override
  State<NoteDetail> createState() => _NoteDetailState();
}

class _NoteDetailState extends State<NoteDetail> {
  Row_? n;
  List<Row_> moves = [];
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await Db.d.rawQuery(
        'SELECT n.*, c.name AS cname FROM notes n LEFT JOIN customers c ON c.id=n.customer_id WHERE n.id=?',
        [widget.id]);
    final m = await Db.d.query('moves',
        where: 'note_id=?', whereArgs: [widget.id], orderBy: 'id DESC');
    if (mounted) {
      setState(() {
        n = r.first;
        moves = m;
      });
    }
  }

  Future<void> move(String kind) async {
    final v = await askFields(context, kind, ['الاسم', 'ملاحظة']);
    if (v == null) return;
    await Db.d.insert('moves', {
      'note_id': widget.id,
      'at': nowStr(),
      'kind': kind,
      'who': v[0],
      'memo': v[1],
    });
    await Db.d.update('notes', {'status': kind == 'تسليم' ? 'out' : 'in'},
        where: 'id=?', whereArgs: [widget.id]);
    load();
  }

  Future<void> del() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('حذف الورقة؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;
    await Db.d.update('notes', {'deleted': 1}, where: 'id=?', whereArgs: [widget.id]);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final r = n;
    if (r == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final img = r['image'] as String?;
    return Scaffold(
      appBar: AppBar(title: const Text('تفاصيل الورقة'), actions: [
        IconButton(onPressed: del, icon: const Icon(Icons.delete_outline)),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (img != null && File(img).existsSync())
          ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(File(img), height: 200, fit: BoxFit.cover)),
        const SizedBox(height: 12),
        Text(r['serial'] as String,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text('الفئة: ${r['denom']} دولار   السلسلة: ${r['series'] ?? ''}'),
        Text('الحالة: ${r['cond']}   المالك: ${r['cname'] ?? 'بدون مالك'}'),
        Text('أُضيفت: ${r['created']}'),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [
          FilledButton(onPressed: () => move('تسليم'), child: const Text('تسليم')),
          FilledButton.tonal(onPressed: () => move('استلام'), child: const Text('استلام')),
          OutlinedButton(onPressed: () => move('نقل ملكية'), child: const Text('نقل ملكية')),
        ]),
        const Divider(height: 32),
        Text('سجل الحركة', style: Theme.of(context).textTheme.titleMedium),
        for (final m in moves)
          ListTile(
            dense: true,
            leading: const Icon(Icons.swap_horiz),
            title: Text('${m['kind']} • ${m['who']}'),
            subtitle: Text('${m['at']}  ${m['memo'] ?? ''}'),
          ),
      ]),
    );
  }
}

// ───────────── العملاء ─────────────
class CustomersPage extends StatefulWidget {
  const CustomersPage({super.key});
  @override
  State<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends State<CustomersPage> {
  List<Row_> rows = [];
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await Db.d.rawQuery(
        'SELECT c.*, (SELECT COUNT(*) FROM notes n WHERE n.customer_id=c.id AND n.deleted=0) AS cnt FROM customers c WHERE c.deleted=0 ORDER BY c.name');
    if (mounted) setState(() => rows = r);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('العملاء')),
        body: rows.isEmpty
            ? const Center(child: Text('لا يوجد عملاء'))
            : ListView.builder(
                itemCount: rows.length,
                itemBuilder: (c, k) {
                  final r = rows[k];
                  return ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.person)),
                    title: Text(r['name'] as String),
                    subtitle: Text('${r['phone'] ?? ''}'),
                    trailing: Text('${r['cnt']} ورقة'),
                  );
                }),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            final v = await askFields(context, 'عميل جديد', ['الاسم', 'الهاتف']);
            if (v == null || v[0].isEmpty) return;
            await Db.d.insert('customers', {'name': v[0], 'phone': v[1]});
            load();
          },
          child: const Icon(Icons.person_add),
        ),
      );
}

// ───────────── المزيد ─────────────
class MorePage extends StatefulWidget {
  const MorePage({super.key});
  @override
  State<MorePage> createState() => _MorePageState();
}

class _MorePageState extends State<MorePage> {
  int total = 0, inCustody = 0, custCount = 0;
  @override
  void initState() {
    super.initState();
    stats();
  }

  Future<void> stats() async {
    final a = Sqflite.firstIntValue(await Db.d
        .rawQuery('SELECT COUNT(*) FROM notes WHERE deleted=0'));
    final b = Sqflite.firstIntValue(await Db.d.rawQuery(
        "SELECT COUNT(*) FROM notes WHERE deleted=0 AND status='in'"));
    final c = Sqflite.firstIntValue(await Db.d
        .rawQuery('SELECT COUNT(*) FROM customers WHERE deleted=0'));
    if (mounted) {
      setState(() {
        total = a ?? 0;
        inCustody = b ?? 0;
        custCount = c ?? 0;
      });
    }
  }

  Future<void> exportCsv() async {
    final rows = await Db.d.rawQuery(
        "SELECT n.serial,n.denom,n.series,n.cond,n.status,n.created,IFNULL(c.name,'') AS owner FROM notes n LEFT JOIN customers c ON c.id=n.customer_id WHERE n.deleted=0 ORDER BY n.id");
    String q(Object? v) => '"${(v ?? '').toString().replaceAll('"', '""')}"';
    final sb = StringBuffer('\uFEFF');
    sb.writeln('السيريال,الفئة,السلسلة,الحالة,الوضع,التاريخ,المالك');
    for (final r in rows) {
      sb.writeln([r['serial'], r['denom'], r['series'], r['cond'], r['status'], r['created'], r['owner']].map(q).join(','));
    }
    final dir = await getTemporaryDirectory();
    final f = File(p.join(dir.path, 'dollar-vault.csv'));
    await f.writeAsString(sb.toString());
    await Share.shareXFiles([XFile(f.path)]);
  }

  Future<void> backup() async {
    await Db.d.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final dir = await getTemporaryDirectory();
    final dst = p.join(dir.path, 'vault-backup-${DateTime.now().millisecondsSinceEpoch}.db');
    await File(Db.d.path).copy(dst);
    await Share.shareXFiles([XFile(dst)]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المزيد')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                Text('إجمالي الأوراق: $total'),
                Text('في العهدة: $inCustody'),
                Text('العملاء: $custCount'),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
              leading: const Icon(Icons.table_chart),
              title: const Text('تصدير CSV (يفتح في Excel)'),
              onTap: exportCsv),
          ListTile(
              leading: const Icon(Icons.backup),
              title: const Text('نسخة احتياطية (ملف قاعدة البيانات)'),
              onTap: backup),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
                'قراءة السيريال تساعد في التسجيل فقط ولا تثبت أن الورقة أصلية.',
                textAlign: TextAlign.center),
          ),
        ]),
      );
}
