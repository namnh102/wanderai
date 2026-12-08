package com.example.wanderai_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

class TripReminderReceiver : BroadcastReceiver() {
    companion object {
        const val CHANNEL_ID = "gomate_trip_reminders"
        const val CHANNEL_NAME = "Nhắc lịch chuyến đi GoMate"
        const val ACTION_FIRE_REMINDER = "com.example.wanderai_mobile.ACTION_FIRE_TRIP_REMINDER"
        const val ACTION_OPEN_REMINDER = "com.example.wanderai_mobile.ACTION_OPEN_TRIP_REMINDER"

        const val EXTRA_NOTIFICATION_ID = "gomate_reminder_notification_id"
        const val EXTRA_REMINDER_KEY = "gomate_reminder_key"
        const val EXTRA_OWNER_USER_ID = "gomate_reminder_owner_user_id"
        const val EXTRA_TRIP_ID = "gomate_reminder_trip_id"
        const val EXTRA_ITEM_ID = "gomate_reminder_item_id"
        const val EXTRA_TRIP_TITLE = "gomate_reminder_trip_title"
        const val EXTRA_STOP_TITLE = "gomate_reminder_stop_title"
        const val EXTRA_TIME_LABEL = "gomate_reminder_time_label"
        const val EXTRA_NOTE = "gomate_reminder_note"

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val manager =
                    context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                val existing = manager.getNotificationChannel(CHANNEL_ID)
                if (existing == null) {
                    val channel = NotificationChannel(
                        CHANNEL_ID,
                        CHANNEL_NAME,
                        NotificationManager.IMPORTANCE_HIGH
                    ).apply {
                        description = "Thông báo nhắc giờ xuất phát từng chặng trong chuyến đi đã lưu"
                        enableVibration(true)
                        lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                    }
                    manager.createNotificationChannel(channel)
                }
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent?) {
        if (intent == null) return
        val notificationId = intent.getIntExtra(EXTRA_NOTIFICATION_ID, 0)
        val reminderKey = intent.getStringExtra(EXTRA_REMINDER_KEY) ?: ""
        val ownerUserId = intent.getStringExtra(EXTRA_OWNER_USER_ID) ?: ""
        val tripId = intent.getStringExtra(EXTRA_TRIP_ID) ?: ""
        val itemId = intent.getStringExtra(EXTRA_ITEM_ID) ?: ""
        val tripTitle = intent.getStringExtra(EXTRA_TRIP_TITLE) ?: "Chuyến đi GoMate"
        val stopTitle = intent.getStringExtra(EXTRA_STOP_TITLE) ?: "Chặng tiếp theo"
        val timeLabel = intent.getStringExtra(EXTRA_TIME_LABEL) ?: ""
        val note = intent.getStringExtra(EXTRA_NOTE) ?: ""

        if (tripId.isEmpty() || itemId.isEmpty()) {
            return
        }

        ensureChannel(context)

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            action = ACTION_OPEN_REMINDER
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_NEW_TASK
            putExtra(EXTRA_NOTIFICATION_ID, notificationId)
            putExtra(EXTRA_REMINDER_KEY, reminderKey)
            putExtra(EXTRA_OWNER_USER_ID, ownerUserId)
            putExtra(EXTRA_TRIP_ID, tripId)
            putExtra(EXTRA_ITEM_ID, itemId)
            putExtra(EXTRA_TRIP_TITLE, tripTitle)
            putExtra(EXTRA_STOP_TITLE, stopTitle)
            putExtra(EXTRA_TIME_LABEL, timeLabel)
            putExtra(EXTRA_NOTE, note)
        }

        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        val contentPendingIntent = PendingIntent.getActivity(
            context,
            notificationId,
            launchIntent,
            pendingFlags
        )

        val titleText = "Sắp tới chặng: $stopTitle"
        val summaryLine = if (timeLabel.isNotEmpty()) {
            "Giờ chặng $timeLabel · $tripTitle"
        } else {
            tripTitle
        }
        val bodyText = if (note.trim().isNotEmpty()) {
            "$summaryLine\nGhi chú: ${note.trim()}"
        } else {
            summaryLine
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }

        builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(titleText)
            .setContentText(summaryLine)
            .setStyle(Notification.BigTextStyle().bigText(bodyText))
            .setContentIntent(contentPendingIntent)
            .setAutoCancel(true)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            builder.setVisibility(Notification.VISIBILITY_PUBLIC)
            builder.setCategory(Notification.CATEGORY_REMINDER)
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            builder.setPriority(Notification.PRIORITY_HIGH)
        }

        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(notificationId, builder.build())

        Log.i(
            "GoMateReminder",
            "[GoMate][NativeReminder] fired notifId=$notificationId key=$reminderKey tripId=$tripId itemId=$itemId owner=$ownerUserId"
        )
    }
}
