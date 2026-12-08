package com.example.wanderai_mobile

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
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
        const val EXTRA_IS_TRIP_REMINDER = "gomate_is_trip_reminder"

        private const val PREFS_NAME = "gomate_trip_reminders_native"
        private const val KEY_ACTIVE_USER_ID = "active_user_id"
        private const val KEY_OWNER_IDS_PREFIX = "owner_notif_ids_"

        private fun prefs(context: Context) =
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        private fun ownerKey(ownerUserId: String): String =
            "$KEY_OWNER_IDS_PREFIX${ownerUserId.trim().ifEmpty { "_anon_" }}"

        fun syncActiveOwner(context: Context, ownerUserId: String?) {
            val clean = ownerUserId?.trim() ?: ""
            prefs(context).edit().putString(KEY_ACTIVE_USER_ID, clean).apply()
            Log.i(
                "GoMateReminder",
                "[GoMate][NativeReminder] synced activeOwner=${clean.ifEmpty { "<none>" }}"
            )
        }

        fun registerScheduledNotification(
            context: Context,
            ownerUserId: String,
            notificationId: Int
        ) {
            if (notificationId == 0) return
            val p = prefs(context)
            val key = ownerKey(ownerUserId)
            val updated = (p.getStringSet(key, emptySet()) ?: emptySet()).toMutableSet()
            updated.add(notificationId.toString())
            val editor = p.edit().putStringSet(key, updated)
            val cleanOwner = ownerUserId.trim()
            if (cleanOwner.isNotEmpty()) {
                editor.putString(KEY_ACTIVE_USER_ID, cleanOwner)
            }
            editor.apply()
        }

        fun unregisterNotification(context: Context, notificationId: Int) {
            if (notificationId == 0) return
            val idStr = notificationId.toString()
            val p = prefs(context)
            val all = p.all
            val editor = p.edit()
            var changed = false
            for ((k, v) in all) {
                if (k.startsWith(KEY_OWNER_IDS_PREFIX) && v is Set<*>) {
                    if (v.contains(idStr)) {
                        val copy = v.filterIsInstance<String>().toMutableSet()
                        copy.remove(idStr)
                        editor.putStringSet(k, copy)
                        changed = true
                    }
                }
            }
            if (changed) {
                editor.apply()
            }
        }

        private fun cancelSingleAlarmAndNotification(
            context: Context,
            alarmManager: AlarmManager,
            notifManager: NotificationManager,
            notificationId: Int
        ) {
            if (notificationId == 0) return
            val broadcastIntent = Intent(context, TripReminderReceiver::class.java).apply {
                action = ACTION_FIRE_REMINDER
            }
            val piFlags = PendingIntent.FLAG_NO_CREATE or
                (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
            val existingPi = PendingIntent.getBroadcast(
                context,
                notificationId,
                broadcastIntent,
                piFlags
            )
            if (existingPi != null) {
                alarmManager.cancel(existingPi)
                existingPi.cancel()
            }
            notifManager.cancel(notificationId)
        }

        /**
         * Cancels all pending AlarmManager reminder alarms AND removes all already-posted
         * reminder notifications in the Android status bar belonging to [ownerUserId].
         */
        fun clearRemindersForOwner(
            context: Context,
            ownerUserId: String,
            extraIds: List<Int> = emptyList()
        ): Int {
            val cleanOwner = ownerUserId.trim()
            val p = prefs(context)
            val key = ownerKey(cleanOwner)
            val idsToCancel = mutableSetOf<Int>()

            (p.getStringSet(key, emptySet()) ?: emptySet()).forEach { raw ->
                raw.toIntOrNull()?.let { if (it != 0) idsToCancel.add(it) }
            }
            if (cleanOwner.isEmpty()) {
                for ((k, v) in p.all) {
                    if (k.startsWith(KEY_OWNER_IDS_PREFIX) && v is Set<*>) {
                        v.filterIsInstance<String>().forEach { raw ->
                            raw.toIntOrNull()?.let { if (it != 0) idsToCancel.add(it) }
                        }
                    }
                }
            }
            extraIds.forEach { if (it != 0) idsToCancel.add(it) }

            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val notifManager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            for (notifId in idsToCancel) {
                cancelSingleAlarmAndNotification(context, alarmManager, notifManager, notifId)
            }

            var trayCleared = 0
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                try {
                    for (sbn in notifManager.activeNotifications) {
                        if (sbn.packageName != context.packageName) continue
                        val n = sbn.notification
                        val isReminderChannel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            n.channelId == CHANNEL_ID
                        } else {
                            false
                        }
                        val isReminderFlag = n.extras?.getBoolean(EXTRA_IS_TRIP_REMINDER, false) == true
                        if (!isReminderChannel && !isReminderFlag) continue

                        val notifOwner = n.extras?.getString(EXTRA_OWNER_USER_ID)?.trim() ?: ""
                        if (cleanOwner.isEmpty() || notifOwner.isEmpty() || notifOwner == cleanOwner) {
                            notifManager.cancel(sbn.tag, sbn.id)
                            cancelSingleAlarmAndNotification(context, alarmManager, notifManager, sbn.id)
                            idsToCancel.add(sbn.id)
                            trayCleared++
                        }
                    }
                } catch (e: Exception) {
                    Log.w("GoMateReminder", "[GoMate][NativeReminder] activeNotifications scan warning: ${e.message}")
                }
            }

            val editor = p.edit().remove(key)
            val currentActive = p.getString(KEY_ACTIVE_USER_ID, null)
            if (cleanOwner.isEmpty() || currentActive == cleanOwner) {
                editor.putString(KEY_ACTIVE_USER_ID, "")
            }
            editor.apply()

            Log.i(
                "GoMateReminder",
                "[GoMate][NativeReminder] cleared owner=${cleanOwner.ifEmpty { "<all>" }} ids=${idsToCancel.size} trayCleared=$trayCleared"
            )
            return idsToCancel.size
        }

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

        // Privacy defense-in-depth: never display Account A's reminder or personal stop note
        // after Account A has logged out or while Account B is actively using the device.
        val cleanOwner = ownerUserId.trim()
        val activeUserId = prefs(context).getString(KEY_ACTIVE_USER_ID, null)
        if (cleanOwner.isNotEmpty() &&
            cleanOwner != "local_session" &&
            activeUserId != null &&
            activeUserId != cleanOwner
        ) {
            unregisterNotification(context, notificationId)
            Log.i(
                "GoMateReminder",
                "[GoMate][NativeReminder] suppressed firing for logged-out owner=$cleanOwner active=${activeUserId.ifEmpty { "<none>" }} notifId=$notificationId"
            )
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

        val metaExtras = Bundle().apply {
            putBoolean(EXTRA_IS_TRIP_REMINDER, true)
            putString(EXTRA_OWNER_USER_ID, cleanOwner)
        }

        builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(titleText)
            .setContentText(summaryLine)
            .setStyle(Notification.BigTextStyle().bigText(bodyText))
            .setContentIntent(contentPendingIntent)
            .addExtras(metaExtras)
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
