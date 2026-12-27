package com.khatri.workship

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // the home-screen dues widget: its key and "refresh now"
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "workship/widget").setMethodCallHandler { call, result ->
            val p = getSharedPreferences(DuesBase.PREFS, MODE_PRIVATE)
            when (call.method) {
                "getKey" -> result.success(p.getString("key", null))
                "setKey" -> {
                    p.edit().putString("key", call.argument<String>("key")).putString("url", call.argument<String>("url"))
                        .putString("anon", call.argument<String>("anon")).apply()
                    DuesBase.refreshAll(this)
                    result.success(true)
                }
                "clear" -> {
                    p.edit().clear().apply()
                    DuesBase.refreshAll(this)
                    result.success(true)
                }
                "refresh" -> {
                    DuesBase.refreshAll(this)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}
