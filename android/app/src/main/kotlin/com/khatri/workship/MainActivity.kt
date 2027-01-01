package com.khatri.workship

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    // shared from WhatsApp: a supplier's message (text) or his slip photo(s)
    private var shared: String? = null
    private var sharedImages: List<ByteArray> = emptyList()
    private var shareChannel: MethodChannel? = null

    private fun readUri(u: Uri?): ByteArray? = try {
        if (u == null) null else contentResolver.openInputStream(u)?.use { it.readBytes() }
    } catch (_: Exception) {
        null
    }

    private fun grab(i: Intent?) {
        if (i == null) return
        val type = i.type ?: ""
        if (i.action == Intent.ACTION_SEND && type.startsWith("text/")) {
            val t = i.getStringExtra(Intent.EXTRA_TEXT)
            if (!t.isNullOrBlank()) {
                shared = t
                sharedImages = emptyList()
                shareChannel?.invokeMethod("shared", null)
            }
        } else if (i.action == Intent.ACTION_SEND && type.startsWith("image/")) {
            @Suppress("DEPRECATION")
            val b = readUri(i.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri)
            if (b != null) {
                sharedImages = listOf(b)
                shared = i.getStringExtra(Intent.EXTRA_TEXT) ?: ""
                shareChannel?.invokeMethod("shared", null)
            }
        } else if (i.action == Intent.ACTION_SEND_MULTIPLE && type.startsWith("image/")) {
            @Suppress("DEPRECATION")
            val list = i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM) ?: arrayListOf()
            val bs = list.mapNotNull { readUri(it) }.take(8)
            if (bs.isNotEmpty()) {
                sharedImages = bs
                shared = ""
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
                    if (shared == null && sharedImages.isEmpty()) {
                        result.success(null)
                    } else {
                        result.success(mapOf("text" to (shared ?: ""), "images" to sharedImages))
                    }
                    shared = null
                    sharedImages = emptyList()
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
