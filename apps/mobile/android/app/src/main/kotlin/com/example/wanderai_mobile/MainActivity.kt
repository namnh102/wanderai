package com.example.wanderai_mobile

import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.wanderai.mobile/trip_reminders"
        private const val REQ_POST_NOTIFICATIONS = 9104
    }

    private var reminderChannel: MethodChannel? = null
    private var pendingLaunchPayload: Map<String, Any?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        TripReminderReceiver.ensureChannel(this)
        captureReminderIntent(intent, dispatchIfReady = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureReminderIntent(intent, dispatchIfReady = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
        reminderChannel = channel
        channel.setMethodCallHandler { call, result ->
            handleMethodCall(call, result)
        }
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestPermission" -> {
                TripReminderReceiver.ensureChannel(this)
                if (Build.VERSION.SDK_INT >= 33) {
                    val granted = checkSelfPermission("android.permission.POST_NOTIFICATIONS") ==
                        PackageManager.PERMISSION_GRANTED
                    if (!granted) {
                        requestPermissions(
                            arrayOf("android.permission.POST_NOTIFICATIONS"),
                            REQ_POST_NOTIFICATIONS
                        )
                    }
                    result.success(areNotificationsEnabled())
                } else {
                    result.success(areNotificationsEnabled())
                }
            }
            "scheduleReminder" -> {
                val notificationId = call.argument<Number>("notificationId")?.toInt() ?: 0
                val triggerAtMs = call.argument<Number>("triggerAtEpochMs")?.toLong() ?: 0L
                val reminderKey = call.argument<String>("reminderKey") ?: ""
                val ownerUserId = call.argument<String>("ownerUserId") ?: ""
                val tripId = call.argument<String>("tripId") ?: ""
                val itemId = call.argument<String>("itemId") ?: ""
                val tripTitle = call.argument<String>("tripTitle") ?: ""
                val stopTitle = call.argument<String>("stopTitle") ?: ""
                val timeLabel = call.argument<String>("scheduledTimeLabel") ?: ""
                val note = call.argument<String>("note") ?: ""

                if (notificationId == 0 || triggerAtMs <= 0L || tripId.isEmpty() || itemId.isEmpty()) {
                    result.error("INVALID_ARGS", "Missing reminder schedule fields", null)
                    return
                }

                TripReminderReceiver.ensureChannel(this)
                val broadcastIntent = Intent(this, TripReminderReceiver::class.java).apply {
                    action = TripReminderReceiver.ACTION_FIRE_REMINDER
                    putExtra(TripReminderReceiver.EXTRA_NOTIFICATION_ID, notificationId)
                    putExtra(TripReminderReceiver.EXTRA_REMINDER_KEY, reminderKey)
                    putExtra(TripReminderReceiver.EXTRA_OWNER_USER_ID, ownerUserId)
                    putExtra(TripReminderReceiver.EXTRA_TRIP_ID, tripId)
                    putExtra(TripReminderReceiver.EXTRA_ITEM_ID, itemId)
                    putExtra(TripReminderReceiver.EXTRA_TRIP_TITLE, tripTitle)
                    putExtra(TripReminderReceiver.EXTRA_STOP_TITLE, stopTitle)
                    putExtra(TripReminderReceiver.EXTRA_TIME_LABEL, timeLabel)
                    putExtra(TripReminderReceiver.EXTRA_NOTE, note)
                }

                val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
                val pendingIntent = PendingIntent.getBroadcast(
                    this,
                    notificationId,
                    broadcastIntent,
                    piFlags
                )

                val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
                val canExact = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    alarmManager.canScheduleExactAlarms()
                } else {
                    true
                }

                try {
                    if (canExact && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        alarmManager.setExactAndAllowWhileIdle(
                            AlarmManager.RTC_WAKEUP,
                            triggerAtMs,
                            pendingIntent
                        )
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        alarmManager.setAndAllowWhileIdle(
                            AlarmManager.RTC_WAKEUP,
                            triggerAtMs,
                            pendingIntent
                        )
                    } else {
                        alarmManager.setExact(
                            AlarmManager.RTC_WAKEUP,
                            triggerAtMs,
                            pendingIntent
                        )
                    }
                    TripReminderReceiver.registerScheduledNotification(
                        this,
                        ownerUserId,
                        notificationId
                    )
                    Log.i(
                        "GoMateReminder",
                        "[GoMate][NativeReminder] scheduled notifId=$notificationId exact=$canExact triggerAtMs=$triggerAtMs tripId=$tripId itemId=$itemId owner=$ownerUserId"
                    )
                    result.success(mapOf("scheduled" to true, "exact" to canExact))
                } catch (e: SecurityException) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        alarmManager.setAndAllowWhileIdle(
                            AlarmManager.RTC_WAKEUP,
                            triggerAtMs,
                            pendingIntent
                        )
                    } else {
                        alarmManager.set(AlarmManager.RTC_WAKEUP, triggerAtMs, pendingIntent)
                    }
                    TripReminderReceiver.registerScheduledNotification(
                        this,
                        ownerUserId,
                        notificationId
                    )
                    result.success(mapOf("scheduled" to true, "exact" to false))
                }
            }
            "cancelReminder" -> {
                val notificationId = call.argument<Number>("notificationId")?.toInt() ?: 0
                if (notificationId != 0) {
                    val broadcastIntent = Intent(this, TripReminderReceiver::class.java).apply {
                        action = TripReminderReceiver.ACTION_FIRE_REMINDER
                    }
                    val piFlags = PendingIntent.FLAG_NO_CREATE or
                        (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
                    val existingPi = PendingIntent.getBroadcast(
                        this,
                        notificationId,
                        broadcastIntent,
                        piFlags
                    )
                    if (existingPi != null) {
                        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
                        alarmManager.cancel(existingPi)
                        existingPi.cancel()
                    }
                    val notifManager =
                        getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    notifManager.cancel(notificationId)
                    TripReminderReceiver.unregisterNotification(this, notificationId)
                    Log.i(
                        "GoMateReminder",
                        "[GoMate][NativeReminder] cancelled notifId=$notificationId"
                    )
                }
                result.success(true)
            }
            "syncActiveOwner" -> {
                val ownerUserId = call.argument<String>("ownerUserId")
                TripReminderReceiver.syncActiveOwner(this, ownerUserId)
                result.success(true)
            }
            "clearRemindersForOwner" -> {
                val ownerUserId = call.argument<String>("ownerUserId") ?: ""
                val rawIds = call.argument<List<*>>("notificationIds") ?: emptyList<Any>()
                val extraIds = rawIds.mapNotNull { (it as? Number)?.toInt() }
                val clearedCount = TripReminderReceiver.clearRemindersForOwner(
                    this,
                    ownerUserId,
                    extraIds
                )
                result.success(clearedCount)
            }
            "consumeInitialLaunchPayload" -> {
                val payload = pendingLaunchPayload
                pendingLaunchPayload = null
                result.success(payload)
            }
            else -> result.notImplemented()
        }
    }

    private fun areNotificationsEnabled(): Boolean {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            manager.areNotificationsEnabled()
        } else {
            true
        }
    }

    private fun captureReminderIntent(incoming: Intent?, dispatchIfReady: Boolean) {
        if (incoming == null) return
        val isReminderAction = incoming.action == TripReminderReceiver.ACTION_OPEN_REMINDER ||
            incoming.hasExtra(TripReminderReceiver.EXTRA_TRIP_ID)
        if (!isReminderAction) return

        val tripId = incoming.getStringExtra(TripReminderReceiver.EXTRA_TRIP_ID) ?: ""
        val itemId = incoming.getStringExtra(TripReminderReceiver.EXTRA_ITEM_ID) ?: ""
        if (tripId.isEmpty() || itemId.isEmpty()) return

        val payload = mapOf<String, Any?>(
            "notificationId" to incoming.getIntExtra(TripReminderReceiver.EXTRA_NOTIFICATION_ID, 0),
            "reminderKey" to (incoming.getStringExtra(TripReminderReceiver.EXTRA_REMINDER_KEY) ?: ""),
            "ownerUserId" to (incoming.getStringExtra(TripReminderReceiver.EXTRA_OWNER_USER_ID) ?: ""),
            "tripId" to tripId,
            "itemId" to itemId,
            "tripTitle" to (incoming.getStringExtra(TripReminderReceiver.EXTRA_TRIP_TITLE) ?: ""),
            "stopTitle" to (incoming.getStringExtra(TripReminderReceiver.EXTRA_STOP_TITLE) ?: ""),
            "scheduledTimeLabel" to (incoming.getStringExtra(TripReminderReceiver.EXTRA_TIME_LABEL) ?: ""),
            "note" to (incoming.getStringExtra(TripReminderReceiver.EXTRA_NOTE) ?: "")
        )

        Log.i(
            "GoMateReminder",
            "[GoMate][NativeReminder] tapped tripId=$tripId itemId=$itemId owner=${payload["ownerUserId"]} dispatch=$dispatchIfReady"
        )

        incoming.removeExtra(TripReminderReceiver.EXTRA_TRIP_ID)
        incoming.removeExtra(TripReminderReceiver.EXTRA_ITEM_ID)

        if (dispatchIfReady && reminderChannel != null) {
            reminderChannel?.invokeMethod("onReminderTapped", payload)
        } else {
            pendingLaunchPayload = payload
        }
    }
}
