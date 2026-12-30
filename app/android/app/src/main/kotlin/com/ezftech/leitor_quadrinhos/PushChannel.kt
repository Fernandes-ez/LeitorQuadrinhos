package com.ezftech.leitor_quadrinhos

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.unifiedpush.android.connector.UnifiedPush

/** Liga o lado Flutter às notificações push do Android. */
class PushChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel =
        MethodChannel(messenger, "com.ezftech.leitor_quadrinhos/push").apply {
            setMethodCallHandler(::handle)
        }
    private var permissionResult: MethodChannel.Result? = null

    private val prefs
        get() = activity.getSharedPreferences("push", Activity.MODE_PRIVATE)

    private val allowed
        get() = NotificationManagerCompat.from(activity).areNotificationsEnabled()

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "support" -> result.success(support())
            "askPermission" -> askPermission(result)
            "register" -> register(call.arguments as String, result)
            "unregister" -> {
                UnifiedPush.unregister(activity)
                result.success(null)
            }
            "openSettings" -> {
                openSettings()
                result.success(null)
            }
            "takeDestination" -> result.success(takeDestination(activity.intent))
            else -> result.notImplemented()
        }
    }

    private fun support(): String = when {
        // A entrega passa pelo Google Play Services do aparelho.
        activity.packageName !in UnifiedPush.getDistributors(activity) -> "unavailable"
        allowed -> "allowed"
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU -> "blocked"
        // Depois de duas recusas, o Android não mostra mais o pedido.
        prefs.getBoolean(ASKED, false) &&
            !activity.shouldShowRequestPermissionRationale(
                Manifest.permission.POST_NOTIFICATIONS,
            ) -> "blocked"
        else -> "canAsk"
    }

    private fun askPermission(result: MethodChannel.Result) {
        if (allowed || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(allowed)
            return
        }
        permissionResult?.success(false)
        permissionResult = result
        activity.requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQUEST_CODE,
        )
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQUEST_CODE) return
        // Vazio quer dizer que o pedido foi interrompido, não respondido.
        if (grantResults.isNotEmpty()) prefs.edit().putBoolean(ASKED, true).apply()
        permissionResult?.success(
            grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED,
        )
        permissionResult = null
    }

    private fun register(serverKey: String, result: MethodChannel.Result) {
        ClubPushService.onRegistered?.invoke(null)
        ClubPushService.onRegistered = { address ->
            activity.runOnUiThread {
                if (address != null) {
                    result.success(address)
                } else {
                    result.error("push", "Registro recusado", null)
                }
            }
        }
        try {
            UnifiedPush.saveDistributor(activity, activity.packageName)
            UnifiedPush.register(activity, vapid = serverKey)
        } catch (e: UnifiedPush.VapidNotValidException) {
            ClubPushService.onRegistered = null
            result.error("push", "Chave inválida", null)
        }
    }

    private fun openSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        } else {
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", activity.packageName, null),
            )
        }
        activity.startActivity(intent)
    }

    /** O app já estava aberto quando a notificação foi tocada. */
    fun onNewIntent(intent: Intent) {
        takeDestination(intent)?.let { channel.invokeMethod("open", it) }
    }

    private fun takeDestination(intent: Intent?): String? {
        val destination = intent?.getStringExtra(MainActivity.EXTRA_DESTINATION)
        intent?.removeExtra(MainActivity.EXTRA_DESTINATION)
        // Reabrir pelos recentes repete o último toque.
        val fromRecents =
            (intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        return destination.takeUnless { fromRecents }
    }

    private companion object {
        const val ASKED = "permission_asked"
        const val REQUEST_CODE = 4107
    }
}
