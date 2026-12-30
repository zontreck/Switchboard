package com.zontreck.switchboard

import android.Manifest
import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import org.json.JSONObject

/** Notifications of friends, and of what Astara Studios announces, for lib/push.dart. */
object Push {
    private const val NOTICES = "notices"
    private const val FRIENDS = "friends"
    private const val SETTINGS = "firebase"

    /**
     * The server says which Firebase project it sends through, so none is built into
     * the app. It is kept, since a notification can start the app without its window.
     */
    fun start(context: Context, given: Map<*, *>? = null) {
        val storage = context.getSharedPreferences("push", Context.MODE_PRIVATE)
        if (given != null) {
            storage.edit().putString(SETTINGS, JSONObject(given).toString()).apply()
        }
        val settings = JSONObject(storage.getString(SETTINGS, null) ?: return)
        val options = FirebaseOptions.Builder()
            .setProjectId(settings.getString("project_id"))
            .setGcmSenderId(settings.getString("sender_id"))
            .setApplicationId(settings.getString("app_id"))
            .setApiKey(settings.getString("api_key"))
            .build()
        val current = FirebaseApp.getApps(context).firstOrNull()
        if (current?.options == options) return
        current?.delete()
        FirebaseApp.initializeApp(context, options)
    }

    fun signUp(context: Context, settings: Map<*, *>, done: (Result<String>) -> Unit) {
        try {
            start(context, settings)
            FirebaseMessaging.getInstance().token.addOnCompleteListener {
                done(if (it.isSuccessful) Result.success(it.result) else Result.failure(it.exception!!))
            }
        } catch (error: RuntimeException) {
            done(Result.failure(error))
        }
    }

    fun signOff(context: Context) {
        NotificationManagerCompat.from(context).cancelAll()
        if (FirebaseApp.getApps(context).isNotEmpty()) FirebaseMessaging.getInstance().deleteToken()
    }

    /** A tap opens its web page, or just the app if it has none. */
    fun show(context: Context, title: String, body: String, notice: Int, link: String?, friends: Boolean) {
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) return
        val open = if (link?.startsWith("https://") == true) {
            Intent(Intent.ACTION_VIEW, Uri.parse(link))
        } else {
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val manager = NotificationManagerCompat.from(context)
        // The phone's settings can turn off each of these.
        val channel = if (friends) FRIENDS else NOTICES
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(
                    channel,
                    if (friends) "Friends" else "Announcements",
                    NotificationManager.IMPORTANCE_HIGH,
                ),
            )
        }
        val notification = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(0xFF4E4695.toInt())
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(
                PendingIntent.getActivity(
                    context, notice, open,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .build()
        // Should the same one come twice, it takes the place of the first.
        manager.notify(notice, notification)
    }
}

class SwitchboardApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        Push.start(this)
    }
}

class PushService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val title = message.data["title"] ?: return
        val notice = message.data["notice"]?.toIntOrNull() ?: return
        val friends = message.data["about"] == "friends"
        Push.show(this, title, message.data["body"] ?: "", notice, message.data["link"], friends)
    }

    // The app sends the token to the server each time it starts.
    override fun onNewToken(token: String) {}
}
