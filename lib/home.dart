import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app_lock.dart';
import 'config.dart';
import 'desktop_widget.dart';
import 'dues_widget.dart';
import 'local_suppliers_page.dart';
import 'tally_suppliers_page.dart';
import 'password_page.dart';
import 'unit_page.dart';
import 'updater.dart';
import 'wa_message_page.dart';

/// Who is logged in (filled after login). Workship uses the same logins as Restockk;
/// only the OWNER login can open it.
class Me {
  static String role = '';
  static String name = '';
  static String realRole = '';
  static bool mustChange = false;
}

/// Loads the login's role and opens Workship (owner only).
class HomeGate extends StatefulWidget {
  const HomeGate({super.key});

  @override
  State<HomeGate> createState() => _HomeGateState();
}

class _HomeGateState extends State<HomeGate> {
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final me = Map<String, dynamic>.from(await supabase.rpc('whoami') as Map);
      Me.role = me['active'] == false ? '' : '${me['role'] ?? ''}';
      Me.name = '${me['name'] ?? ''}';
      Me.realRole = '${me['real_role'] ?? me['role'] ?? ''}';
      Me.mustChange = me['must_change'] == true;
    } catch (e) {
      _error = niceError(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_error != null) return _Message(text: 'Could not open: $_error', button: 'Try again', onTap: _load);
    if (Me.realRole != 'admin') {
      return const _Message(text: 'Workship is for the owner only.\nLog in with the Owner login.');
    }
    if (Me.mustChange) return ChangePasswordPage(first: true, onDone: _load);
    return const WorkshipShell();
  }
}

/// Two parts: the spice unit (manufacturing) and the local suppliers.
class WorkshipShell extends StatefulWidget {
  const WorkshipShell({super.key});

  @override
  State<WorkshipShell> createState() => _WorkshipShellState();
}

class _WorkshipShellState extends State<WorkshipShell> with WidgetsBindingObserver {
  int _tab = 0;
  int _due = 0;

  @override
  void initState() {
    super.initState();
    _checkDue();
    connectDuesWidget();
    // a supplier's WhatsApp message shared to Workship (WhatsApp → Share → Workship)
    if (Platform.isAndroid) {
      _share.setMethodCallHandler((c) async {
        if (c.method == 'shared') _takeShared();
      });
      Future.delayed(const Duration(milliseconds: 600), _takeShared);
      WidgetsBinding.instance.addObserver(this);
      Future.delayed(const Duration(seconds: 1), _checkCopied);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _checkCopied();
  }

  // WhatsApp can't share a text message to other apps, only Copy it.
  // So: copy his message in WhatsApp, open Workship → it offers to make bills from it.
  String _lastCopied = '';
  Future<void> _checkCopied() async {
    if (_openShare || !mounted) return;
    try {
      final c = (await Clipboard.getData('text/plain'))?.text?.trim() ?? '';
      if (c.isEmpty || c == _lastCopied || c.length > 2000) return;
      final looks = RegExp(r'\d+\s*(kg|kilo|ltr|litre|liter|gm|pcs|dozen|payment|pay|rs)\b|(paneer|dudh|doodh|milk|anda|egg|पनीर|दूध)',
              caseSensitive: false)
          .hasMatch(c);
      if (!looks) return;
      _lastCopied = c;
      if (!mounted) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          icon: const Icon(Icons.chat_outlined, size: 34),
          title: const Text('Make bills from the copied message?'),
          content: Text('“${c.length > 160 ? '${c.substring(0, 160)}…' : c}”'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('No')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Yes')),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      _openShare = true;
      final party = await _askParty(false);
      if (party != null && mounted) {
        await Navigator.push(
            context, MaterialPageRoute(builder: (_) => WaMessagePage(text: c, supplierId: '${party['id']}')));
        _checkDue();
      }
      _openShare = false;
    } catch (_) {
      _openShare = false;
    }
  }

  static const _share = MethodChannel('workship/share');
  bool _openShare = false;

  Future<void> _takeShared() async {
    if (_openShare) return;
    try {
      final got = await _share.invokeMethod<Map>('take');
      if (got == null || !mounted) return;
      final text = '${got['text'] ?? ''}'.trim();
      final images = [for (final b in (got['images'] as List? ?? [])) if (b is Uint8List) b];
      if (text.isEmpty && images.isEmpty) return;
      _openShare = true;
      final party = await _askParty(images.isNotEmpty);
      if (party != null && mounted) {
        if (images.isNotEmpty) {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => AddSlipPage(supplier: party, photos: images)));
        } else {
          await Navigator.push(
              context, MaterialPageRoute(builder: (_) => WaMessagePage(text: text, supplierId: '${party['id']}')));
        }
        _checkDue();
      }
      _openShare = false;
    } catch (_) {
      _openShare = false;
    }
  }

  /// "Share to which party?" — the local suppliers
  Future<Map<String, dynamic>?> _askParty(bool photo) async {
    List<Map<String, dynamic>> list = [];
    try {
      list = List<Map<String, dynamic>>.from(await supabase.from('ls_balance').select().order('name'));
    } catch (_) {}
    if (!mounted) return null;
    return showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(photo ? 'Share this slip to which party?' : 'Share this message to which party?',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          if (list.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No suppliers found.')),
          for (final p in list)
            ListTile(
              leading: const Icon(Icons.storefront_outlined),
              title: Text('${p['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pop(c, p),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  /// red badge + "Pay now" notification when a supplier reached the limit
  Future<void> _checkDue() async {
    final d = await localSuppliersDue();
    if (mounted) setState(() => _due = d);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [const UnitPage(), const LocalSuppliersPage(), const TallySuppliersPage(), const _AccountPage()];
    return Scaffold(
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          setState(() => _tab = i);
          if (i == 1) _checkDue();
        },
        destinations: [
          const NavigationDestination(icon: Icon(Icons.factory_outlined), selectedIcon: Icon(Icons.factory), label: 'Spice unit'),
          NavigationDestination(
            icon: Badge(isLabelVisible: _due > 0, label: Text('$_due'), child: const Icon(Icons.local_shipping_outlined)),
            selectedIcon: Badge(isLabelVisible: _due > 0, label: Text('$_due'), child: const Icon(Icons.local_shipping)),
            label: 'Suppliers',
          ),
          const NavigationDestination(
              icon: Icon(Icons.account_balance_outlined), selectedIcon: Icon(Icons.account_balance), label: 'Tally dues'),
          const NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Account'),
        ],
      ),
    );
  }
}

class _AccountPage extends StatefulWidget {
  const _AccountPage();

  @override
  State<_AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<_AccountPage> {
  String _version = '';
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((i) {
      if (mounted) setState(() => _version = 'v${i.version} (build ${i.buildNumber})');
    });
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    await checkForUpdate(() => context, onResult: (m) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    });
    if (mounted) setState(() => _checking = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Image.asset('assets/images/workship_logo.png', width: 96, height: 96),
            ),
            const SizedBox(height: 8),
            const Text(appName, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            Text(_version.isEmpty ? appTagline : '$appTagline · $_version', style: const TextStyle(color: Colors.black54)),
          ]),
        ),
        Card(
          child: ListTile(
            leading: _checking
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.system_update),
            title: const Text('Check for updates'),
            subtitle: const Text('Workship also checks by itself when it opens and every few hours'),
            onTap: _checking ? null : _check,
          ),
        ),
        if (Platform.isWindows) ...[
          Card(
            child: ListTile(
              leading: const Icon(Icons.dashboard_outlined),
              title: const Text('Open the desktop widget'),
              subtitle: const Text('Supplier dues + client dues on the desktop, updates by itself'),
              onTap: openDesktopWidget,
            ),
          ),
          Card(
            child: SwitchListTile(
              secondary: const Icon(Icons.power_settings_new),
              title: const Text('Show the widget when Windows starts'),
              value: desktopWidgetAtStartup(),
              onChanged: (v) async {
                await setDesktopWidgetAtStartup(v);
                if (v) await openDesktopWidget();
                setState(() {});
              },
            ),
          ),
        ],
        Card(
          child: ListTile(
            leading: const Icon(Icons.verified_user_outlined),
            title: Text(Me.name.isEmpty ? 'Owner' : Me.name),
            subtitle: Text('${shortLogin(supabase.auth.currentUser?.email)} · $appName'),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('Change password'),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ChangePasswordPage())),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.fingerprint),
            title: const Text('Fingerprint lock'),
            subtitle: const Text('Ask for the fingerprint when Workship opens (this phone)'),
            onTap: () => appLockDialog(context),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Log out'),
            onTap: () async {
              await disconnectDuesWidget();
              await supabase.auth.signOut();
            },
          ),
        ),
      ]),
    );
  }
}

class _Message extends StatelessWidget {
  final String text;
  final String? button;
  final VoidCallback? onTap;
  const _Message({required this.text, this.button, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 16),
            if (button != null) FilledButton(onPressed: onTap, child: Text(button!)),
            const SizedBox(height: 8),
            TextButton(onPressed: () => supabase.auth.signOut(), child: const Text('Log out')),
          ]),
        ),
      ),
    );
  }
}
