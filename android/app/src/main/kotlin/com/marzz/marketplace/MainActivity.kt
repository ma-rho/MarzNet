package com.marzz.marketplace

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterFragmentActivity

/** Stripe's payment form needs this kind of activity. */
class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // The name people see in Android's settings. The server uses its ID.
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel("marznet", "Orders and account", NotificationManager.IMPORTANCE_HIGH)
            )
        }
    }
}
