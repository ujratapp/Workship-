package com.khatri.workship

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.NumberFormat
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

/** Home-screen widget 1: ALL suppliers we owe, biggest first (scrolls). */
class DuesWidget : DuesBase() {
    override val clients = false
}

/** Home-screen widget 2: ALL clients who owe us (Khatri + Classic = total), biggest first (scrolls). */
class ClientDuesWidget : DuesBase() {
    override val clients = true
}

abstract class DuesBase : AppWidgetProvider() {
    abstract val clients: Boolean

    companion object {
        const val PREFS = "workship_widget"
        const val ACTION_REFRESH = "com.khatri.workship.DUES_REFRESH"

        /** both widgets */
        fun refreshAll(ctx: Context) {
            val m = AppWidgetManager.getInstance(ctx)
            for ((cls, c) in listOf(DuesWidget::class.java to false, ClientDuesWidget::class.java to true)) {
                val ids = m.getAppWidgetIds(ComponentName(ctx, cls))
                if (ids.isNotEmpty()) update(ctx, m, ids, c, null)
            }
        }

        fun rs(v: Double): String {
            val f = NumberFormat.getNumberInstance(Locale("en", "IN"))
            f.maximumFractionDigits = 0
            return "₹" + f.format(v)
        }

        private fun base(ctx: Context, clients: Boolean, id: Int): RemoteViews {
            val v = RemoteViews(ctx.packageName, R.layout.dues_widget)
            v.setTextViewText(R.id.title, if (clients) "Client dues" else "Supplier dues")
            val open = Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val openPi = PendingIntent.getActivity(ctx, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            v.setOnClickPendingIntent(R.id.title, openPi)
            v.setPendingIntentTemplate(R.id.list, PendingIntent.getActivity(ctx, 3, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE))
            val cls = if (clients) ClientDuesWidget::class.java else DuesWidget::class.java
            val ref = Intent(ctx, cls).setAction(ACTION_REFRESH)
            v.setOnClickPendingIntent(R.id.refresh, PendingIntent.getBroadcast(ctx, if (clients) 2 else 1, ref,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            // the scrolling list
            val svc = Intent(ctx, DuesListService::class.java)
                .putExtra("clients", clients)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
            svc.data = Uri.parse("workship://dues/${if (clients) "c" else "s"}/$id")
            @Suppress("DEPRECATION")
            v.setRemoteAdapter(R.id.list, svc)
            v.setEmptyView(R.id.list, R.id.msg)
            return v
        }

        fun update(ctx: Context, m: AppWidgetManager, ids: IntArray, clients: Boolean, done: (() -> Unit)?) {
            for (id in ids) {
                val loading = base(ctx, clients, id)
                loading.setTextViewText(R.id.updated, "Updating…")
                m.partiallyUpdateAppWidget(id, loading)
            }
            Thread {
                var j: JSONObject? = null
                var msg: String? = null
                try {
                    val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                    val key = p.getString("key", null)
                    val url = p.getString("url", null)
                    val anon = p.getString("anon", null)
                    if (key == null || url == null || anon == null) {
                        msg = "Open Workship once (owner login) to connect"
                    } else {
                        val c = URL("$url/rest/v1/rpc/widget_top_dues").openConnection() as HttpURLConnection
                        c.requestMethod = "POST"
                        c.connectTimeout = 15000
                        c.readTimeout = 25000
                        c.doOutput = true
                        c.setRequestProperty("apikey", anon)
                        c.setRequestProperty("Content-Type", "application/json")
                        c.outputStream.use { it.write(JSONObject().put("p_key", key).toString().toByteArray()) }
                        val text = (if (c.responseCode in 200..299) c.inputStream else c.errorStream).bufferedReader().use { it.readText() }
                        val r = JSONObject(text)
                        if (r.has("error") || !r.has("rows")) {
                            msg = r.optString("error", r.optString("message", "Could not load"))
                        } else {
                            j = r
                            p.edit().putString("last", text).apply() // the list reads it from here
                        }
                    }
                } catch (e: Exception) {
                    msg = "No internet · tap ↻"
                }
                for (id in ids) {
                    val v = base(ctx, clients, id)
                    if (j != null) {
                        v.setTextViewText(R.id.total, "Total due " + rs(j.optDouble(if (clients) "clients_total" else "total", 0.0)))
                        val n = j.optJSONArray(if (clients) "clients" else "rows")?.length() ?: 0
                        v.setTextViewText(R.id.updated, (time(j.optString(if (clients) "clients_synced_at" else "synced_at", ""))
                            ?.let { "Tally: $it" } ?: "not yet from Tally") + "  ·  $n ${if (clients) "clients" else "suppliers"}")
                        v.setTextViewText(R.id.msg, "Nothing due")
                    } else {
                        v.setTextViewText(R.id.total, "")
                        v.setTextViewText(R.id.updated, "")
                        v.setTextViewText(R.id.msg, msg ?: "")
                        v.setViewVisibility(R.id.msg, View.VISIBLE)
                    }
                    m.updateAppWidget(id, v)
                    @Suppress("DEPRECATION")
                    m.notifyAppWidgetViewDataChanged(id, R.id.list)
                }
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

/** Gives the widget's list its rows (all parties) from the last answer saved by the widget. */
class DuesListService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        DuesListFactory(applicationContext, intent.getBooleanExtra("clients", false))
}

class DuesListFactory(private val ctx: Context, private val clients: Boolean) : RemoteViewsService.RemoteViewsFactory {
    private var rows = JSONArray()

    override fun onCreate() {}

    override fun onDataSetChanged() {
        rows = try {
            val t = ctx.getSharedPreferences(DuesBase.PREFS, Context.MODE_PRIVATE).getString("last", null)
            if (t == null) JSONArray() else (JSONObject(t).optJSONArray(if (clients) "clients" else "rows") ?: JSONArray())
        } catch (_: Exception) {
            JSONArray()
        }
    }

    override fun onDestroy() {}
    override fun getCount() = rows.length()

    override fun getViewAt(i: Int): RemoteViews {
        val v = RemoteViews(ctx.packageName, R.layout.dues_row)
        if (i >= rows.length()) return v
        val r = rows.getJSONObject(i)
        v.setTextViewText(R.id.n, "${i + 1}. ${r.optString("name")}")
        if (clients) {
            val k = r.optDouble("khatri", 0.0)
            val c = r.optDouble("classic", 0.0)
            v.setTextViewText(R.id.f, "Khatri ${if (k == 0.0) "—" else DuesBase.rs(k)}  ·  Classic ${if (c == 0.0) "—" else DuesBase.rs(c)}")
        } else {
            v.setTextViewText(R.id.f, r.optString("firm"))
        }
        v.setTextViewText(R.id.a, DuesBase.rs(r.optDouble("amount", 0.0)))
        v.setOnClickFillInIntent(R.id.row, Intent())
        return v
    }

    override fun getLoadingView(): RemoteViews? = null
    override fun getViewTypeCount() = 1
    override fun getItemId(i: Int) = i.toLong()
    override fun hasStableIds() = false
}
