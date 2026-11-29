package com.rumah.makan.pos

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

class OrderMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        val prefs = getSharedPreferences("order_push", Context.MODE_PRIVATE)
        if (prefs.getString("account", "").isNullOrEmpty() ||
            data["account_id"] != prefs.getString("account", "") ||
            data["branch_id"] != prefs.getString("branch", "")) return
        val kind = data["kind"] ?: return
        if (kind !in listOf("table", "takeaway")) return
        val event = data["event_id"] ?: return
        synchronized(OrderMessagingService::class.java) {
            if (prefs.getLong("seen_$event", 0L) != 0L) return
            if (!NotificationManagerCompat.from(this).areNotificationsEnabled()) return
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= 26) {
                val channel = NotificationChannel("incoming_orders_v1", "Pesanan masuk", NotificationManager.IMPORTANCE_HIGH)
                channel.description = "Pesanan QR meja dan takeaway cabang aktif"
                channel.enableVibration(true)
                manager.createNotificationChannel(channel)
            }
            val intent = Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra("order_push_kind", kind).putExtra("order_push_branch", data["branch_id"])
                .putExtra("order_push_account", data["account_id"])
            val pending = PendingIntent.getActivity(this, event.hashCode(), intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val notification = NotificationCompat.Builder(this, "incoming_orders_v1")
                .setSmallIcon(R.drawable.ic_order_notification)
                .setContentTitle(if (kind == "table") "Pesanan QR meja masuk" else "Pesanan takeaway masuk")
                .setContentText(when(data["stage"]) {
                    "proof" -> "Bukti pembayaran perlu diperiksa kasir."
                    "paid" -> "Pembayaran dikonfirmasi. Periksa pesanan untuk diproses."
                    else -> "Ada pesanan baru di cabang Anda. Ketuk untuk memeriksa."
                })
                .setContentIntent(pending).setAutoCancel(true)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setPriority(NotificationCompat.PRIORITY_HIGH).build()
            try {
                manager.notify(event.hashCode(), notification)
                val editor = prefs.edit().putLong("seen_$event", System.currentTimeMillis())
                // Bound the local deduplication cache.
                prefs.all.entries.filter { it.key.startsWith("seen_") }
                    .sortedBy { (it.value as? Long) ?: 0L }.dropLast(150).forEach { editor.remove(it.key) }
                editor.apply()
            } catch (_: SecurityException) { /* Permission can change after the check. */ }
        }
    }
}
