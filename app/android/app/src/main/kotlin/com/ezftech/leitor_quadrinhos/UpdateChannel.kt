package com.ezftech.leitor_quadrinhos

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Abre a tela de instalação do Android com o APK baixado pelo app. */
class UpdateChannel(private val activity: Activity, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, "com.ezftech.leitor_quadrinhos/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "install" -> install(File(call.arguments as String), result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun install(apk: File, result: MethodChannel.Result) {
        val info = activity.packageManager.getPackageArchiveInfo(apk.path, 0)
        if (info?.packageName != activity.packageName) {
            result.error("invalid", "O arquivo baixado não é o app", null)
            return
        }
        val uri = FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.updates",
            apk,
        )
        try {
            // Se faltar a permissão de instalar, o próprio Android a pede.
            activity.startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
            )
            result.success(null)
        } catch (e: ActivityNotFoundException) {
            result.error("no_installer", e.message, null)
        }
    }
}
