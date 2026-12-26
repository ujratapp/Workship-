import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'config.dart';
import 'prefs.dart';

// =====================================================================
// WINDOWS DESKTOP WIDGET (Workship.exe --widget): sits on the desktop behind
// other windows, no taskbar button. Two tables, biggest dues on top:
//   1. Suppliers we owe (Tally, Khatri Trading + Classic Food)
//   2. Clients who owe us (Khatri + Classic = total)
// Updates by itself every minute. Owner login only (same login as the app).
// =====================================================================

const _bg = Color(0xF0122F2A);
const _row = Color(0x22FFFFFF);
const _amt = Color(0xFFFFD8A8);
const _sub = Color(0xFF9FE3C9);

Future<void> runDesktopWidget() async {
  await windowManager.ensureInitialized();
  final x = double.tryParse(Prefs.text('widget2_x'));
  final y = double.tryParse(Prefs.text('widget2_y'));
  final w = double.tryParse(Prefs.text('widget2_w')) ?? 1180;
  final h = double.tryParse(Prefs.text('widget2_h')) ?? 760;
  const opts = WindowOptions(
    title: 'Workship dues',
    skipTaskbar: true,
    titleBarStyle: TitleBarStyle.hidden,
    backgroundColor: Colors.transparent,
  );
  windowManager.waitUntilReadyToShow(opts, () async {
    await windowManager.setAsFrameless();
    await windowManager.setSize(Size(w, h));
    if (x != null && y != null) {
      await windowManager.setPosition(Offset(x, y));
    } else {
      await windowManager.setAlignment(Alignment.center);
    }
    await windowManager.setMinimumSize(const Size(360, 420));
    await windowManager.setResizable(true);
    await windowManager.show();
    await windowManager.setAlwaysOnBottom(true); // stays on the desktop, under other windows
  });
  runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: _DuesBoard()));
}

/// Start the widget now (from the app).
Future<void> openDesktopWidget() async {
  await Process.start(Platform.resolvedExecutable, ['--widget'], mode: ProcessStartMode.detached);
}

String get _startupFile =>
    '${Platform.environment['APPDATA']}\\Microsoft\\Windows\\Start Menu\\Programs\\Startup\\Workship dues widget.vbs';

bool desktopWidgetAtStartup() => File(_startupFile).existsSync();

/// Show the widget every time Windows starts (a tiny script in the Startup folder).
Future<void> setDesktopWidgetAtStartup(bool on) async {
  final f = File(_startupFile);
  if (on) {
    final exe = Platform.resolvedExecutable.replaceAll('"', '');
    await f.writeAsString('CreateObject("WScript.Shell").Run """$exe"" --widget", 0, False\r\n');
  } else if (await f.exists()) {
    await f.delete();
  }
}

class _DuesBoard extends StatefulWidget {
  const _DuesBoard();

  @override
  State<_DuesBoard> createState() => _DuesBoardState();
}

class _DuesBoardState extends State<_DuesBoard> with WindowListener {
  List<Map<String, dynamic>> _sup = [];
  List<Map<String, dynamic>> _cli = [];
  String? _msg;
  DateTime? _tally;
  DateTime? _checked;
  bool _busy = false;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _load();
    _t = Timer.periodic(const Duration(minutes: 1), (_) => _load());
  }

  @override
  void dispose() {
    _t?.cancel();
    windowManager.removeListener(this);
    super.dispose();
  }

  // remember where the widget was put
  @override
  void onWindowMoved() => _savePlace();
  @override
  void onWindowResized() => _savePlace();

  Future<void> _savePlace() async {
    final b = await windowManager.getBounds();
    await Prefs.setText('widget2_x', '${b.left}');
    await Prefs.setText('widget2_y', '${b.top}');
    await Prefs.setText('widget2_w', '${b.width}');
    await Prefs.setText('widget2_h', '${b.height}');
  }

  static String _firm(dynamic name) {
    final n = '${name ?? ''}'.toLowerCase();
    if (n.contains('khatri')) return 'Khatri';
    if (n.contains('classic')) return 'Classic';
    return '${name ?? ''}';
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (supabase.auth.currentSession == null) {
        setState(() => _msg = 'Open Workship and log in with the owner login.');
        return;
      }
      final res = await Future.wait<dynamic>([
        supabase.from('supplier_balances').select('name, outstanding, synced_at, firms(name)').gt('outstanding', 0),
        supabase.from('party_balances').select('outstanding, synced_at, firms(name), parties(name, active)'),
      ]);
      DateTime? last;
      void seen(dynamic s) {
        final d = DateTime.tryParse('${s ?? ''}')?.toLocal();
        if (d != null && (last == null || d.isAfter(last!))) last = d;
      }

      final sup = <Map<String, dynamic>>[];
      for (final r in res[0] as List) {
        seen(r['synced_at']);
        sup.add({'name': r['name'], 'firm': _firm((r['firms'] as Map?)?['name']), 'amt': (r['outstanding'] as num).toDouble()});
      }
      sup.sort((a, b) => (b['amt'] as double).compareTo(a['amt'] as double));

      final by = <String, Map<String, dynamic>>{};
      for (final r in res[1] as List) {
        final p = r['parties'] as Map?;
        if (p == null || p['active'] == false) continue;
        seen(r['synced_at']);
        final e = by.putIfAbsent('${p['name']}', () => {'name': p['name'], 'Khatri': 0.0, 'Classic': 0.0});
        final f = _firm((r['firms'] as Map?)?['name']);
        e[f] = ((e[f] as double?) ?? 0) + (r['outstanding'] as num).toDouble();
      }
      final cli = [
        for (final e in by.values) {...e, 'total': (e['Khatri'] as double) + (e['Classic'] as double)}
      ].where((e) => (e['total'] as double) > 0).toList()
        ..sort((a, b) => (b['total'] as double).compareTo(a['total'] as double));

      setState(() {
        _sup = sup;
        _cli = cli;
        _tally = last;
        _checked = DateTime.now();
        _msg = null;
      });
    } catch (e) {
      setState(() => _msg = 'Could not load (${niceError(e)}). Trying again in a minute.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _rs(double v) => '₹${NumberFmt.inr(v)}';
  static String _t2(DateTime d) {
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]}, $h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    final supTotal = _sup.fold<double>(0, (a, r) => a + (r['amt'] as double));
    final cliTotal = _cli.fold<double>(0, (a, r) => a + (r['total'] as double));
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Container(
        decoration: BoxDecoration(color: _bg, borderRadius: BorderRadius.circular(22)),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: DefaultTextStyle(
          style: const TextStyle(color: Colors.white, fontSize: 13.5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // top line: drag here to move the widget
            DragToMoveArea(
              child: Row(children: [
                const Icon(Icons.drag_indicator, color: Colors.white38, size: 18),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Workship · outstanding', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                    Text(
                      [
                        if (_tally != null) 'Tally: ${_t2(_tally!)}',
                        if (_checked != null) 'checked ${_t2(_checked!).split(', ').last}',
                      ].join('  ·  '),
                      style: const TextStyle(fontSize: 11, color: Colors.white60),
                    ),
                  ]),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _busy ? null : _load,
                  icon: _busy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.refresh, color: Colors.white70, size: 20),
                ),
                IconButton(
                  tooltip: 'Close the widget',
                  onPressed: () => windowManager.close(),
                  icon: const Icon(Icons.close, color: Colors.white54, size: 18),
                ),
              ]),
            ),
            if (_msg != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(_msg!, style: const TextStyle(color: _amt)),
              ),
            const SizedBox(height: 10),
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                final supT = _table(
                title: 'Suppliers we owe',
                total: supTotal,
                head: const ['Supplier', 'Firm', 'Due'],
                rows: [
                  for (final r in _sup) [r['name'], r['firm'], _rs(r['amt'] as double)]
                ]);
                final cliT = _table(
                title: 'Clients owe us',
                total: cliTotal,
                head: const ['Client', 'Khatri', 'Classic', 'Total'],
                rows: [
                  for (final r in _cli)
                    [
                      r['name'],
                      (r['Khatri'] as double) == 0 ? '—' : _rs(r['Khatri'] as double),
                      (r['Classic'] as double) == 0 ? '—' : _rs(r['Classic'] as double),
                      _rs(r['total'] as double),
                    ]
                ]);
                // wide: side by side (suppliers left, clients right); narrow: one under the other
                if (box.maxWidth >= 820) {
                  return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(flex: 5, child: supT),
                    Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 16), color: Colors.white12),
                    Expanded(flex: 6, child: cliT),
                  ]);
                }
                return Column(children: [Expanded(child: supT), const SizedBox(height: 12), Expanded(child: cliT)]);
              }),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _table({required String title, required double total, required List<String> head, required List<List<dynamic>> rows}) {
    final four = head.length == 4;
    Widget cells(List<dynamic> c, {bool bold = false, Color? color}) => Row(children: [
          SizedBox(width: 28, child: Text(bold ? '#' : '', style: const TextStyle(color: Colors.white54, fontSize: 12))),
          Expanded(
            flex: 5,
            child: Text('${c[0]}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w600, color: color)),
          ),
          for (var i = 1; i < c.length; i++)
            Expanded(
              flex: i == c.length - 1 ? 3 : (four ? 3 : 2),
              child: Text('${c[i]}',
                  textAlign: i == 1 && !four ? TextAlign.left : TextAlign.right,
                  maxLines: 1,
                  style: TextStyle(
                    fontWeight: i == c.length - 1 ? FontWeight.w800 : FontWeight.w500,
                    color: color ?? (i == c.length - 1 ? _amt : (i == 1 && !four ? _sub : Colors.white70)),
                  )),
            ),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800))),
        Text('Total ${_rs(total)}', style: const TextStyle(color: _amt, fontWeight: FontWeight.w800)),
      ]),
      const SizedBox(height: 4),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: cells(head, bold: true, color: Colors.white54)),
      const SizedBox(height: 2),
      Expanded(
        child: rows.isEmpty
            ? const Center(child: Text('Nothing due', style: TextStyle(color: Colors.white54)))
            : ListView.builder(
                itemCount: rows.length,
                itemBuilder: (_, i) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(
                    color: i.isEven ? _row : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Stack(children: [
                    cells(rows[i]),
                    Positioned(left: 0, top: 0, bottom: 0, child: Center(child: Text('${i + 1}', style: const TextStyle(color: Colors.white38, fontSize: 12)))),
                  ]),
                ),
              ),
      ),
    ]);
  }
}

/// Indian grouping without decimals: 12,34,567
class NumberFmt {
  static String inr(double v) {
    final neg = v < 0;
    var s = v.abs().round().toString();
    if (s.length > 3) {
      final last = s.substring(s.length - 3);
      var rest = s.substring(0, s.length - 3);
      final parts = <String>[];
      while (rest.length > 2) {
        parts.insert(0, rest.substring(rest.length - 2));
        rest = rest.substring(0, rest.length - 2);
      }
      if (rest.isNotEmpty) parts.insert(0, rest);
      s = '${parts.join(',')},$last';
    }
    return neg ? '-$s' : s;
  }
}
