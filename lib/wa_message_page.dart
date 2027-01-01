import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'config.dart';

// =====================================================================
// A supplier's WhatsApp message instead of a slip, e.g.
//   "10 kg paneer, 3750 payment, 8kg paneer 5kg Dudh, 3240 payment"
// Each "… payment" closes one bill: its items + the bill amount (what we owe him).
// WhatsApp → long-press the message → Share → Workship  (or paste it in the supplier's page).
// Workship asks the date of each bill, then saves them as slips ("read by: WhatsApp").
// =====================================================================

class WaLine {
  final TextEditingController name, qty, unit;
  WaLine(String n, String q, String u)
      : name = TextEditingController(text: n),
        qty = TextEditingController(text: q),
        unit = TextEditingController(text: u);
  void dispose() {
    name.dispose();
    qty.dispose();
    unit.dispose();
  }
}

class WaBill {
  final List<WaLine> lines;
  final TextEditingController total;
  final String text;
  DateTime? date;
  bool keep = true;
  WaBill(this.lines, double? amount, this.text) : total = TextEditingController(text: amount == null ? '' : _n(amount));
}

String _n(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

const _units = {
  'kg': 'kg', 'kgs': 'kg', 'kilo': 'kg', 'किलो': 'kg',
  'g': 'g', 'gm': 'g', 'gms': 'g', 'gram': 'g', 'grams': 'g', 'ग्राम': 'g',
  'l': 'ltr', 'lt': 'ltr', 'ltr': 'ltr', 'ltrs': 'ltr', 'litre': 'ltr', 'liter': 'ltr', 'लीटर': 'ltr',
  'pc': 'pcs', 'pcs': 'pcs', 'pkt': 'pkt', 'packet': 'pkt', 'dozen': 'dozen', 'dz': 'dozen', 'tray': 'tray',
};
const _itemNames = {
  'paneer': 'Paneer', 'panir': 'Paneer', 'pnr': 'Paneer', 'पनीर': 'Paneer',
  'dudh': 'Milk (Dudh)', 'doodh': 'Milk (Dudh)', 'dood': 'Milk (Dudh)', 'milk': 'Milk (Dudh)', 'दूध': 'Milk (Dudh)',
  'dahi': 'Dahi', 'curd': 'Dahi', 'दही': 'Dahi', 'cream': 'Cream', 'malai': 'Malai', 'मलाई': 'Malai',
  'ghee': 'Ghee', 'घी': 'Ghee', 'butter': 'Butter', 'makhan': 'Butter', 'khoya': 'Khoya', 'mawa': 'Khoya',
};
const _moneyWords = ['payment', 'paymnt', 'pymt', 'pay', 'rs', 'rs.', 'rupees', 'rupaye', 'रुपये', 'रु', 'total', 'bill', '/-'];
const _skip = ['and', 'aur', 'or', 'ka', 'ki', 'ke', 'ko', 'se', 'hai', 'he', 'diya', 'bheja', 'today', 'aaj', 'kal'];

String _niceName(String w) {
  final k = w.toLowerCase();
  return _itemNames[k] ?? (w.isEmpty ? '' : w[0].toUpperCase() + w.substring(1));
}

/// Split the message into bills. Each money amount ("3750 payment", "Rs 3750", "₹3750") closes a bill.
List<WaBill> parseWaMessage(String msg) {
  final t = msg.replaceAll('₹', ' rs ').replaceAll(RegExp(r'[,;\n]+'), ' , ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final toks = t.split(' ');
  final bills = <WaBill>[];
  var lines = <WaLine>[];
  var from = 0;
  bool isNum(String s) => double.tryParse(s) != null;
  // "8kg" -> "8", "kg"
  final words = <String>[];
  for (final w in toks) {
    final m = RegExp(r'^(\d+(?:\.\d+)?)([a-zA-Z\u0900-\u097F/.-]+)$').firstMatch(w);
    if (m != null && (_units.containsKey(m.group(2)!.toLowerCase()) || _moneyWords.contains(m.group(2)!.toLowerCase()))) {
      words.addAll([m.group(1)!, m.group(2)!]);
    } else {
      words.add(w);
    }
  }
  String? lastName;
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    final next = i + 1 < words.length ? words[i + 1].toLowerCase() : '';
    final prev = i > 0 ? words[i - 1].toLowerCase() : '';
    if (isNum(w)) {
      final v = double.parse(w);
      // money: "3750 payment" / "rs 3750"
      if (_moneyWords.contains(next) || prev == 'rs' || prev == 'rs.' || prev == 'रु') {
        bills.add(WaBill(lines, v, words.sublist(from, (i + 2).clamp(0, words.length)).join(' ').replaceAll(' , ', ', ')));
        lines = <WaLine>[];
        from = i + 2;
        if (_moneyWords.contains(next)) i++;
        continue;
      }
      // item: "10 kg paneer"  (or "paneer 10 kg")
      if (_units.containsKey(next)) {
        final unit = _units[next]!;
        var name = '';
        final after = i + 2 < words.length ? words[i + 2] : '';
        if (after.isNotEmpty && after != ',' && !isNum(after) && !_moneyWords.contains(after.toLowerCase()) &&
            !_skip.contains(after.toLowerCase())) {
          name = after;
          i += 2;
        } else {
          name = lastName ?? '';
          i += 1;
        }
        lines.add(WaLine(_niceName(name), _n(v), unit));
        continue;
      }
      // a bare number after an item word: "paneer 10" -> 10 kg (the usual unit)
      if (lastName != null && lines.isEmpty) {
        lines.add(WaLine(_niceName(lastName), _n(v), 'kg'));
      }
      continue;
    }
    if (w != ',' && !_moneyWords.contains(w.toLowerCase()) && !_skip.contains(w.toLowerCase())) lastName = w;
  }
  if (lines.isNotEmpty) bills.add(WaBill(lines, null, words.sublist(from).join(' ').replaceAll(' , ', ', ')));
  return bills;
}

class WaMessagePage extends StatefulWidget {
  final String text;
  final String? supplierId;
  const WaMessagePage({super.key, required this.text, this.supplierId});

  @override
  State<WaMessagePage> createState() => _WaMessagePageState();
}

class _WaMessagePageState extends State<WaMessagePage> {
  late final TextEditingController _msg = TextEditingController(text: widget.text);
  List<WaBill> _bills = [];
  List<Map<String, dynamic>> _suppliers = [];
  String? _supplier;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _bills = parseWaMessage(widget.text);
    _supplier = widget.supplierId;
    _loadSuppliers();
  }

  Future<void> _loadSuppliers() async {
    try {
      final r = List<Map<String, dynamic>>.from(await supabase.from('ls_suppliers').select('id, name').order('name'));
      setState(() {
        _suppliers = r;
        // the milk & paneer supplier sends these messages
        _supplier ??= r
                .where((s) => RegExp('milk|paneer|dudh|doodh', caseSensitive: false).hasMatch('${s['name']}'))
                .map((s) => '${s['id']}')
                .firstOrNull ??
            (r.isEmpty ? null : '${r.first['id']}');
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _msg.dispose();
    for (final b in _bills) {
      for (final l in b.lines) {
        l.dispose();
      }
      b.total.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate(WaBill b) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: b.date ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: now,
      helpText: 'Date of this bill',
    );
    if (d != null) setState(() => b.date = d);
  }

  Future<void> _save() async {
    final use = _bills.where((b) => b.keep).toList();
    if (_supplier == null) return _say('Choose the supplier.');
    if (use.isEmpty) return _say('Nothing to save.');
    for (var k = 0; k < use.length; k++) {
      if (use[k].date == null) return _say('Choose the date of bill ${_bills.indexOf(use[k]) + 1}.');
      if ((double.tryParse(use[k].total.text.trim()) ?? 0) <= 0) {
        return _say('Enter the amount of bill ${_bills.indexOf(use[k]) + 1}.');
      }
    }
    setState(() => _saving = true);
    try {
      for (final b in use) {
        final total = double.parse(b.total.text.trim());
        final lines = [
          for (final l in b.lines)
            if (l.name.text.trim().isNotEmpty)
              {
                'name': l.name.text.trim(),
                'qty': double.tryParse(l.qty.text.trim()),
                'unit': l.unit.text.trim(),
                // one item: the whole amount is that item's; its rate follows from it
                if (b.lines.length == 1) 'amount': total,
                if (b.lines.length == 1 && (double.tryParse(l.qty.text.trim()) ?? 0) > 0)
                  'rate': (total / double.parse(l.qty.text.trim()) * 100).round() / 100,
              }
        ];
        await supabase.rpc('ls_save_slip', params: {
          'p': {
            'supplier_id': _supplier,
            'slip_date': DateFormat('yyyy-MM-dd').format(b.date!),
            'total': total,
            'written_total': total,
            'flags': <String>[],
            'photos': <String>[],
            'note': 'WhatsApp: ${b.text}',
            'read_by': 'whatsapp',
            'lines': lines,
          }
        });
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${use.length} ${use.length == 1 ? 'bill' : 'bills'} saved from the WhatsApp message.')));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        _say('Could not save: $e');
      }
    }
  }

  void _say(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  @override
  Widget build(BuildContext context) {
    final f = DateFormat('d MMM yyyy');
    return Scaffold(
      appBar: AppBar(title: const Text('From a WhatsApp message')),
      body: ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 100), children: [
        DropdownButtonFormField<String>(
          value: _supplier,
          decoration: const InputDecoration(labelText: 'Supplier', border: OutlineInputBorder()),
          items: [
            for (final s in _suppliers) DropdownMenuItem(value: '${s['id']}', child: Text('${s['name']}')),
          ],
          onChanged: (v) => setState(() => _supplier = v),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _msg,
          minLines: 2,
          maxLines: 6,
          decoration: InputDecoration(
            labelText: 'His message',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: 'Paste',
              icon: const Icon(Icons.content_paste),
              onPressed: () async {
                final c = await Clipboard.getData('text/plain');
                if (c?.text != null) setState(() => _msg.text = c!.text!);
              },
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            icon: const Icon(Icons.refresh),
            label: const Text('Read the message again'),
            onPressed: () => setState(() => _bills = parseWaMessage(_msg.text)),
          ),
        ),
        if (_bills.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No items or amounts found. Write it like: 10 kg paneer, 3750 payment', textAlign: TextAlign.center),
          ),
        for (var k = 0; k < _bills.length; k++) _billCard(k, _bills[k], f),
      ]),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
        child: SizedBox(
          height: 52,
          child: FilledButton.icon(
            onPressed: _saving || _bills.isEmpty ? null : _save,
            icon: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.save),
            label: Text('Save ${_bills.where((b) => b.keep).length} bill(s)'),
          ),
        ),
      ),
    );
  }

  Widget _billCard(int k, WaBill b, DateFormat f) => Card(
        margin: const EdgeInsets.only(top: 10),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Checkbox(value: b.keep, onChanged: (v) => setState(() => b.keep = v ?? true)),
              Text('Bill ${k + 1}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const Spacer(),
              // Workship asks the date of each bill
              FilledButton.tonalIcon(
                onPressed: () => _pickDate(b),
                style: b.date == null ? FilledButton.styleFrom(backgroundColor: Colors.orange.shade100) : null,
                icon: const Icon(Icons.event, size: 18),
                label: Text(b.date == null ? 'Which date?' : f.format(b.date!)),
              ),
            ]),
            Text('“${b.text}”', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
            const SizedBox(height: 6),
            for (final l in b.lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  Expanded(flex: 5, child: TextField(controller: l.name, decoration: const InputDecoration(labelText: 'Item', isDense: true))),
                  const SizedBox(width: 6),
                  Expanded(
                      flex: 2,
                      child: TextField(
                          controller: l.qty,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Qty', isDense: true))),
                  const SizedBox(width: 6),
                  Expanded(flex: 2, child: TextField(controller: l.unit, decoration: const InputDecoration(labelText: 'Unit', isDense: true))),
                ]),
              ),
            TextButton.icon(
              onPressed: () => setState(() => b.lines.add(WaLine('', '', 'kg'))),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add item'),
            ),
            TextField(
              controller: b.total,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              decoration: const InputDecoration(labelText: 'Bill amount ₹ (adds to what we owe)', prefixText: '₹ '),
            ),
          ]),
        ),
      );
}
