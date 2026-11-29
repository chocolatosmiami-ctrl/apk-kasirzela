package com.rumah.makan.pos

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.content.Context
import com.google.firebase.messaging.FirebaseMessaging

class MainActivity: FlutterActivity() {
    private var channel: MethodChannel? = null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kasirzela/order_push")
        channel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "token" -> FirebaseMessaging.getInstance().token.addOnCompleteListener {
                    if (it.isSuccessful) result.success(it.result) else result.error("push_unavailable", "Layanan notifikasi belum tersedia", null)
                }
                "bind" -> {
                    val prefs = getSharedPreferences("order_push", Context.MODE_PRIVATE)
                    val account = call.argument<String>("account") ?: ""
                    val branch = call.argument<String>("branch") ?: ""
                    val changed = prefs.getString("account", "") != account || prefs.getString("branch", "") != branch
                    prefs.edit().putString("account", account).putString("branch", branch).apply()
                    if (changed) (getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager).cancelAll()
                    result.success(null)
                }
                "takeTap" -> { result.success(takeTap()); }
                else -> result.notImplemented()
            }
        }
    }
    private fun takeTap(): Map<String, String>? {
        val kind = intent?.getStringExtra("order_push_kind") ?: return null
        val value = mapOf("kind" to kind, "branch" to (intent.getStringExtra("order_push_branch") ?: ""), "account" to (intent.getStringExtra("order_push_account") ?: ""))
        intent.removeExtra("order_push_kind")
        return value
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        channel?.invokeMethod("tap", takeTap())
    }
}
