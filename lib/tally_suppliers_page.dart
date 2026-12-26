import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'config.dart';
import 'dues_widget.dart';

// =====================================================================
// TALLY SUPPLIERS (owner only)
// What we owe each supplier (Sundry Creditors) in Tally, per firm (Khatri Trading Company first).
// The store computer reads it from Tally: every day with the daily sync, and whenever
// "Update from Tally" is pressed here (only the suppliers' balances: light on Tally).
// Purchases (stock received) and payments the clerk enters in Tally show after the next update.
// Database: Restockk update 38 (supplier_balances).
// =====================================================================

class TallySuppliersPage extends StatefulWidget {
  const TallySuppliersPage({super.key});
  @override
  State<TallySuppliersPage> createState() => _TallySuppliersPageState();
}

class _TallySuppliersPageState extends State<TallySuppliersPage> {
  List<Map<String, dynamic>> _firms = [];
  List<Map<String, dynamic>> _rows = [];
  String? _firm;
  String _q = '';
  bool _loading = true;
  String? _error;
  String _status = '';
  bool _asking = false;
  bool _autoAsked = false;
  Timer? _watch;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _watch?.cancel();
    super.dispose();
  }

  Future<String?> _setting(String k) async =>
      (await supabase.from('settings').select().eq('key', k).maybeSingle())?['value']?.toString();

  Future<void> _load() async {
    setState(() {
      _loading = _rows.isEmpty;
      _error = null;
    });
    try {
      final res = await Future.wait<dynamic>([
        supabase.from('firms').select('id, name').order('sort_order'),
        supabase.from('supplier_balances').select(),
        _setting('creditors_status'),
      ]);
      final firms = List<Map<String, dynamic>>.from(res[0] as List);
      _firm ??= (firms.firstWhere((f) => '${f['name']}'.toLowerCase().contains('khatri'),
              orElse: () => firms.isEmpty ? {} : firms.first))['id']
          ?.toString();
      setState(() {
        _firms = firms;
        _rows = List<Map<String, dynamic>>.from(res[1] as List);
        _status = '${res[2] ?? ''}';
        _loading = false;
      });
      refreshDuesWidget();
      // older than 30 minutes: ask the store computer for fresh balances (once per opening)
      if (!_autoAsked) {
        _autoAsked = true;
        final last = _lastSync;
        if (last == null || DateTime.now().difference(last) > const Duration(minutes: 30)) _ask();
      }
    } catch (e) {
      setState(() {
        _error = niceError(e);
        _loading = false;
      });
    }
  }

  DateTime? get _lastSync {
    DateTime? best;
    for (final r in _rows.where((r) => '${r['firm_id']}' == _firm)) {
      final d = DateTime.tryParse('${r['synced_at']}')?.toLocal();
      if (d != null && (best == null || d.isAfter(best))) best = d;
    }
    return best;
  }

  /// Ask the store computer (Restockk with Tally) to read the suppliers now.
  Future<void> _ask() async {
    if (_asking) return;
    setState(() {
      _asking = true;
      _status = 'Asking the store computer to read Tally…';
    });
    try {
      final before = await _setting('creditors_status');
      await supabase.from('settings')
          .upsert({'key': 'creditors_request', 'value': DateTime.now().toUtc().toIso8601String()});
      var tries = 0;
      _watch?.cancel();
      _watch = Timer.periodic(const Duration(seconds: 10), (t) async {
        tries++;
        String? now;
        try {
          now = await _setting('creditors_status');
        } catch (_) {}
        if (!mounted) {
          t.cancel();
          return;
        }
        if (now != null && now != before) {
          t.cancel();
          setState(() => _asking = false);
          await _load();
        } else if (tries >= 30) {
          t.cancel();
          setState(() {
            _asking = false;
            _status = 'The store computer did not answer in 5 minutes. '
                'Is Restockk open there with "Sync automatically" on, and Tally open?';
          });
        }
      });
    } catch (e) {
      setState(() {
        _asking = false;
        _status = niceError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mine = _rows.where((r) => '${r['firm_id']}' == _firm).toList();
    final words = _q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final list = mine.where((r) => words.every('${r['name']}'.toLowerCase().contains)).toList()
      ..sort((a, b) => n(b['outstanding']).compareTo(n(a['outstanding'])));
    final owe = mine.where((r) => n(r['outstanding']) > 0).fold<double>(0, (s, r) => s + n(r['outstanding']));
    final adv = mine.where((r) => n(r['outstanding']) < 0).fold<double>(0, (s, r) => s - n(r['outstanding']));
    final last = _lastSync;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tally suppliers'),
        actions: [
          IconButton(
            tooltip: 'Update from Tally',
            onPressed: _asking ? null : _ask,
            icon: _asking
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.all(12), children: [
                    if (_firms.length > 1)
                      Wrap(spacing: 8, children: [
                        for (final f in _firms)
                          ChoiceChip(
                            label: Text('${f['name']}'),
                            selected: '${f['id']}' == _firm,
                            onSelected: (_) => setState(() => _firm = '${f['id']}'),
                          ),
                      ]),
                    const SizedBox(height: 8),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('We owe suppliers', style: TextStyle(fontWeight: FontWeight.w600)),
                          Text(rs(owe), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: Color(0xFFB42318))),
                          if (adv > 0) Text('Advance paid to suppliers: ${rs(adv)}'),
                          const SizedBox(height: 4),
                          Text(
                            last == null
                                ? 'Not read from Tally yet'
                                : 'From Tally: ${DateFormat('d MMM, h:mm a').format(last)}',
                            style: const TextStyle(fontSize: 12.5, color: Colors.black54),
                          ),
                          if (_status.isNotEmpty)
                            Text(_status, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: _asking ? null : _ask,
                            icon: const Icon(Icons.sync),
                            label: Text(_asking ? 'Reading Tally…' : 'Update from Tally now'),
                          ),
                        ]),
                      ),
                    ),
                    TextField(
                      decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search supplier'),
                      onChanged: (v) => setState(() => _q = v),
                    ),
                    const SizedBox(height: 6),
                    if (list.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('No suppliers yet. Tap "Update from Tally now".', textAlign: TextAlign.center),
                      ),
                    for (final r in list)
                      Card(
                        child: ListTile(
                          title: Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: '${r['tally_group'] ?? ''}'.isEmpty ? null : Text('${r['tally_group']}'),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(rs(n(r['outstanding']).abs()),
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: n(r['outstanding']) > 0 ? const Color(0xFFB42318) : Colors.green.shade800)),
                              Text(
                                  n(r['outstanding']) > 0
                                      ? 'to pay'
                                      : n(r['outstanding']) < 0
                                          ? 'advance'
                                          : 'settled',
                                  style: const TextStyle(fontSize: 11.5, color: Colors.black54)),
                            ],
                          ),
                        ),
                      ),
                  ]),
                ),
    );
  }
}
