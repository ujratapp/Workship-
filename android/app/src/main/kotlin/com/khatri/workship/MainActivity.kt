package com.khatri.workship

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    // text shared from WhatsApp (a supplier's message): Workship reads it into bills
    private var shared: String? = null
    private var shareChannel: MethodChannel? = null

    private fun grab(i: Intent?) {
        if (i?.action == Intent.ACTION_SEND && i.type?.startsWith("text/") == true) {
            val t = i.getStringExtra(Intent.EXTRA_TEXT)
            if (!t.isNullOrBlank()) {
                shared = t
                shareChannel?.invokeMethod("shared", null)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        grab(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        grab(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "workship/share").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(shared)
                    shared = null
                } else result.notImplemented()
            }
        }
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
