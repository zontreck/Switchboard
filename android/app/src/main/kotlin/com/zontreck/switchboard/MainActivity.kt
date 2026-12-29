package com.zontreck.switchboard

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationManagerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var asking: ((Boolean) -> Unit)? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "switchboard/push").setMethodCallHandler { call, result ->
            when (call.method) {
                "signUp" -> askPermission { allowed ->
                    if (!allowed) return@askPermission result.success(null)
                    Push.signUp(applicationContext, call.arguments as Map<*, *>) { outcome ->
                        outcome.fold(
                            { result.success(mapOf("platform" to "android", "token" to it, "sandbox" to false)) },
                            { result.error("push", it.message, null) },
                        )
                    }
                }
                "signOff" -> {
                    Push.signOff(applicationContext)
                    result.success(null)
                }
                "allowed" -> result.success(NotificationManagerCompat.from(this).areNotificationsEnabled())
                else -> result.notImplemented()
            }
        }
    }

    private fun askPermission(answer: (Boolean) -> Unit) {
        val permission = Manifest.permission.POST_NOTIFICATIONS
        if (Build.VERSION.SDK_INT < 33 || checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            return answer(true)
        }
        asking?.invoke(false)
        asking = answer
        requestPermissions(arrayOf(permission), PERMISSION_REQUEST)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != PERMISSION_REQUEST) return
        asking?.invoke(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        asking = null
    }

    private companion object {
        // Away from those of the plugins, which use the same activity.
        const val PERMISSION_REQUEST = 7301
    }
}
