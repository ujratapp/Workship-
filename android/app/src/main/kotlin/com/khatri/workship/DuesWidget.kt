package com.khatri.workship

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.NumberFormat
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

/** Home-screen widget 1: the 8 suppliers we owe the most (Tally, Khatri Trading + Classic Food). */
class DuesWidget : DuesBase() {
    override val clients = false
}

/** Home-screen widget 2: the 8 clients who owe us the most (Khatri + Classic = total). */
class ClientDuesWidget : DuesBase() {
    override val clients = true
}

abstract class DuesBase : AppWidgetProvider() {
    abstract val clients: Boolean

    companion object {
        const val PREFS = "workship_widget"
        const val ACTION_REFRESH = "com.khatri.workship.DUES_REFRESH"
        private val ROWS = intArrayOf(R.id.r1, R.id.r2, R.id.r3, R.id.r4, R.id.r5, R.id.r6, R.id.r7, R.id.r8)
        private val NAMES = intArrayOf(R.id.n1, R.id.n2, R.id.n3, R.id.n4, R.id.n5, R.id.n6, R.id.n7, R.id.n8)
        private val FIRMS = intArrayOf(R.id.f1, R.id.f2, R.id.f3, R.id.f4, R.id.f5, R.id.f6, R.id.f7, R.id.f8)
        private val AMTS = intArrayOf(R.id.a1, R.id.a2, R.id.a3, R.id.a4, R.id.a5, R.id.a6, R.id.a7, R.id.a8)

        /** both widgets */
        fun refreshAll(ctx: Context) {
            val m = AppWidgetManager.getInstance(ctx)
            for ((cls, c) in listOf(DuesWidget::class.java to false, ClientDuesWidget::class.java to true)) {
                val ids = m.getAppWidgetIds(ComponentName(ctx, cls))
                if (ids.isNotEmpty()) update(ctx, m, ids, c, null)
            }
        }

        private fun rs(v: Double): String {
            val f = NumberFormat.getNumberInstance(Locale("en", "IN"))
            f.maximumFractionDigits = 0
            return "₹" + f.format(v)
        }

        private fun base(ctx: Context, clients: Boolean): RemoteViews {
            val v = RemoteViews(ctx.packageName, R.layout.dues_widget)
            v.setTextViewText(R.id.title, if (clients) "Client dues" else "Supplier dues")
            val open = Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            v.setOnClickPendingIntent(R.id.body, PendingIntent.getActivity(ctx, 0, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            val cls = if (clients) ClientDuesWidget::class.java else DuesWidget::class.java
            val ref = Intent(ctx, cls).setAction(ACTION_REFRESH)
            v.setOnClickPendingIntent(R.id.refresh, PendingIntent.getBroadcast(ctx, if (clients) 2 else 1, ref,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            return v
        }

        fun update(ctx: Context, m: AppWidgetManager, ids: IntArray, clients: Boolean, done: (() -> Unit)?) {
            val loading = base(ctx, clients)
            loading.setTextViewText(R.id.updated, "Updating…")
            m.partiallyUpdateAppWidget(ids, loading)
            Thread {
                val v = base(ctx, clients)
                try {
                    val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                    val key = p.getString("key", null)
                    val url = p.getString("url", null)
                    val anon = p.getString("anon", null)
                    if (key == null || url == null || anon == null) {
                        show(v, null, clients, "Open Workship once (owner login) to connect")
                    } else {
                        val c = URL("$url/rest/v1/rpc/widget_top_dues").openConnection() as HttpURLConnection
                        c.requestMethod = "POST"
                        c.connectTimeout = 15000
                        c.readTimeout = 20000
                        c.doOutput = true
                        c.setRequestProperty("apikey", anon)
                        c.setRequestProperty("Content-Type", "application/json")
                        c.outputStream.use { it.write(JSONObject().put("p_key", key).toString().toByteArray()) }
                        val text = (if (c.responseCode in 200..299) c.inputStream else c.errorStream).bufferedReader().use { it.readText() }
                        val j = JSONObject(text)
                        if (j.has("error") || !j.has("rows")) {
                            show(v, null, clients, j.optString("error", j.optString("message", "Could not load")))
                        } else {
                            show(v, j, clients, null)
                        }
                    }
                } catch (e: Exception) {
                    show(v, null, clients, "No internet · tap ↻")
                }
                m.updateAppWidget(ids, v)
                done?.invoke()
            }.start()
        }

        private fun time(at: String): String? {
            if (at.isEmpty() || at == "null") return null
            return try {
                val inF = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US)
                inF.timeZone = TimeZone.getTimeZone("UTC")
                SimpleDateFormat("d MMM, h:mm a", Locale("en", "IN")).format(inF.parse(at.substring(0, 19))!!)
            } catch (_: Exception) {
                null
            }
        }

        private fun show(v: RemoteViews, j: JSONObject?, clients: Boolean, msg: String?) {
            val rows = j?.optJSONArray(if (clients) "clients" else "rows")
            for (i in 0 until 8) {
                if (rows != null && i < rows.length()) {
                    val r = rows.getJSONObject(i)
                    v.setViewVisibility(ROWS[i], View.VISIBLE)
                    v.setTextViewText(NAMES[i], "${i + 1}. ${r.optString("name")}")
                    if (clients) {
                        val k = r.optDouble("khatri", 0.0)
                        val c = r.optDouble("classic", 0.0)
                        v.setTextViewText(FIRMS[i], "Khatri ${if (k == 0.0) "—" else rs(k)}  ·  Classic ${if (c == 0.0) "—" else rs(c)}")
                    } else {
                        v.setTextViewText(FIRMS[i], r.optString("firm"))
                    }
                    v.setTextViewText(AMTS[i], rs(r.optDouble("amount", 0.0)))
                } else {
                    v.setViewVisibility(ROWS[i], View.GONE)
                }
            }
            if (j != null) {
                v.setTextViewText(R.id.total, "Total due " + rs(j.optDouble(if (clients) "clients_total" else "total", 0.0)))
                v.setTextViewText(R.id.updated, time(j.optString(if (clients) "clients_synced_at" else "synced_at", ""))
                    ?.let { "Tally: $it" } ?: "not yet from Tally")
                v.setViewVisibility(R.id.msg, if (rows == null || rows.length() == 0) View.VISIBLE else View.GONE)
                v.setTextViewText(R.id.msg, "Nothing due")
            } else {
                v.setTextViewText(R.id.total, "")
                v.setTextViewText(R.id.updated, "")
                v.setViewVisibility(R.id.msg, View.VISIBLE)
                v.setTextViewText(R.id.msg, msg ?: "")
            }
        }
    }

    override fun onUpdate(ctx: Context, m: AppWidgetManager, ids: IntArray) {
        val r = goAsync()
        update(ctx, m, ids, clients) { r.finish() }
    }

    override fun onReceive(ctx: Context, intent: Intent) {
        super.onReceive(ctx, intent)
        if (intent.action == ACTION_REFRESH) {
            val m = AppWidgetManager.getInstance(ctx)
            val ids = m.getAppWidgetIds(ComponentName(ctx, this::class.java))
            if (ids.isNotEmpty()) {
                val r = goAsync()
                update(ctx, m, ids, clients) { r.finish() }
            }
        }
    }
}
