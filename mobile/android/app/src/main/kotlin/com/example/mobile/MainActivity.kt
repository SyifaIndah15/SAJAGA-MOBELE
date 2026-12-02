
package com.example.mobile

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        const val CHANNEL = "com.example.mobile/alarm_bridge"
        const val PREFS_NAME = "sajaga_alarm_prefs"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL
        ).setMethodCallHandler { call, result ->

            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

            
when (call.method) {

    "saveAlarmMapping" -> {
        val alarmId = call.argument<Int>("alarmId")
        val scheduleId = call.argument<String>("scheduleId")
        val dateKey = call.argument<String>("dateKey")

        if (alarmId == null || scheduleId.isNullOrEmpty() || dateKey.isNullOrEmpty()) {
            result.error("INVALID_ARGUMENT", "Data alarm tidak lengkap", null)
        } else {
            prefs.edit()
                .putString("alarm_schedule_$alarmId", scheduleId)
                .putString("alarm_date_$alarmId", dateKey)
                .apply()

            result.success(true)
        }
    }

    "getMedicationAlarmIds" -> {
        val alarmIds = prefs.all.keys
            .filter { it.startsWith("alarm_schedule_") }
            .mapNotNull { key ->
                key.removePrefix("alarm_schedule_").toIntOrNull()
            }

        result.success(alarmIds)
    }

    "getMedicationAlarmId" -> {
        val scheduleId = call.argument<String>("scheduleId")
        val dateKey = call.argument<String>("dateKey")

        if (scheduleId.isNullOrEmpty() || dateKey.isNullOrEmpty()) {
            result.error("INVALID_ARGUMENT", "Data jadwal tidak lengkap", null)
        } else {
            val alarmId = prefs.all.keys
                .filter { it.startsWith("alarm_schedule_") }
                .firstOrNull { key ->
                    val id = key.removePrefix("alarm_schedule_")
                    prefs.getString(key, null) == scheduleId &&
                        prefs.getString("alarm_date_$id", null) == dateKey
                }
                ?.removePrefix("alarm_schedule_")
                ?.toIntOrNull()

            result.success(alarmId)
        }
    }


    "clearMedicationAlarmMappings" -> {
        val keys = prefs.all.keys.filter {
            it.startsWith("alarm_schedule_") ||
                it.startsWith("alarm_date_")
        }

        val editor = prefs.edit()

        keys.forEach { key ->
            editor.remove(key)
        }

        editor.apply()

        result.success(true)
    }

    "removeMedicationAlarmMapping" -> {
        val alarmId = call.argument<Int>("alarmId")

        if (alarmId == null) {
            result.error("INVALID_ARGUMENT", "ID alarm tidak valid", null)
        } else {
            prefs.edit()
                .remove("alarm_schedule_$alarmId")
                .remove("alarm_date_$alarmId")
                .apply()

            result.success(true)
        }
    }

    "getPendingAlarmAction" -> {
        val action = prefs.getString("pending_action", null)
        val scheduleId = prefs.getString("pending_schedule_id", null)
        val alarmId = prefs.getInt("pending_alarm_id", -1)

        if (action == null || scheduleId == null) {
            result.success(null)
        } else {
            result.success(
                mapOf(
                    "action" to action,
                    "scheduleId" to scheduleId,
                    "alarmId" to alarmId
                )
            )
        }
    }

    "clearPendingAlarmAction" -> {
        prefs.edit()
            .remove("pending_action")
            .remove("pending_schedule_id")
            .remove("pending_alarm_id")
            .apply()

        result.success(true)
    }

    else -> result.notImplemented()
}

        }
    }
}
