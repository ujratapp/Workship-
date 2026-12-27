import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import 'config.dart';

// =====================================================================
// HOME-SCREEN WIDGET "Supplier dues" (Android): the 8 suppliers we owe the most.
// The widget reads the database itself with a key that lives only on this phone
// (Restockk database update 39: widget_keys / widget_top_dues). Owner login only.
// =====================================================================

const _ch = MethodChannel('workship/widget');

/// Owner logged in: make sure the widget has its key (once per phone), then refresh it.
Future<void> connectDuesWidget() async {
  try {
    if (!Platform.isAndroid) return;
    final have = await _ch.invokeMethod<String>('getKey');
    if (have != null && have.length >= 32) {
      // register it again every time (repairs a widget that lost its connection)
      await supabase.rpc('widget_key_set', params: {'p_key': have});
      await _ch.invokeMethod('setKey', {'key': have, 'url': supabaseUrl, 'anon': supabaseKey});
      return;
    }
    final r = Random.secure();
    final key = List.generate(32, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    await supabase.rpc('widget_key_set', params: {'p_key': key});
    await _ch.invokeMethod('setKey', {'key': key, 'url': supabaseUrl, 'anon': supabaseKey});
  } catch (_) {} // not Android, or database update 39 missing: the app works without the widget
}

Future<void> refreshDuesWidget() async {
  try {
    await _ch.invokeMethod('refresh');
  } catch (_) {}
}

/// Logging out: the widget stops showing the dues on this phone.
Future<void> disconnectDuesWidget() async {
  try {
    final have = await _ch.invokeMethod<String>('getKey');
    if (have != null) await supabase.rpc('widget_key_drop', params: {'p_key': have});
  } catch (_) {}
  try {
    await _ch.invokeMethod('clear');
  } catch (_) {}
}
