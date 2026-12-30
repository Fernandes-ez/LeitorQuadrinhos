package com.ezftech.leitor_quadrinhos

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONException
import org.json.JSONObject
import org.unifiedpush.android.connector.FailedReason
import org.unifiedpush.android.connector.PushService
import org.unifiedpush.android.connector.data.PushEndpoint
import org.unifiedpush.android.connector.data.PushMessage

/** Recebe as notificações do clube, mesmo com o app fechado. */
class ClubPushService : PushService() {
    override fun onNewEndpoint(endpoint: PushEndpoint, instance: String) {
        val keys = endpoint.pubKeySet
        // Sem ninguém à espera, o app pega o endereço novo quando abrir.
        val waiting = onRegistered ?: return
        onRegistered = null
        waiting(
            keys?.let {
                mapOf("endpoint" to endpoint.url, "p256dh" to it.pubKey, "auth" to it.auth)
            },
        )
    }

    override fun onRegistrationFailed(reason: FailedReason, instance: String) {
        onRegistered?.invoke(null)
        onRegistered = null
    }

    override fun onUnregistered(instance: String) {}

    override fun onMessage(message: PushMessage, instance: String) {
        if (!message.decrypted) return
        val notice = try {
            JSONObject(String(message.content, Charsets.UTF_8))
        } catch (_: JSONException) {
            return
        }
        val destination = notice.optString("destino", "avisos")
        // Com o app na frente, a mensagem já aparece na conversa.
        if (MainActivity.isVisible && destination.startsWith("chat:")) return

        val manager = NotificationManagerCompat.from(this)
        if (!manager.areNotificationsEnabled()) return
        createChannel(this)

        val tag = notice.optString("marca", "avisos")
        val open = Intent(this, MainActivity::class.java)
            .putExtra(MainActivity.EXTRA_DESTINATION, destination)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val text = notice.optString("corpo")
        val notification = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(0xFFE62429.toInt())
            .setContentTitle(notice.optString("titulo", "Alexandria Comics"))
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setContentIntent(
                PendingIntent.getActivity(
                    this,
                    tag.hashCode(),
                    open,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .build()
        try {
            manager.notify(tag, 1, notification)
        } catch (_: SecurityException) {
            // A permissão foi retirada neste instante.
        }
    }

    companion object {
        private const val CHANNEL = "avisos"

        /** Quem espera o endereço deste aparelho; nulo quando não deu certo. */
        var onRegistered: ((Map<String, String>?) -> Unit)? = null

        private fun createChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(
                    CHANNEL,
                    "Avisos do clube",
                    NotificationManager.IMPORTANCE_DEFAULT,
                ),
            )
        }
    }
}
