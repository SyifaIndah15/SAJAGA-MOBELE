
package com.example.mobile

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.os.Bundle
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import com.gdelataillade.alarm.alarm.AlarmReceiver

class AlarmActivity : Activity() {

    private var alarmId: Int = -1

    companion object {
        const val PREFS_NAME = "sajaga_alarm_prefs"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        window.addFlags(
            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        )

        alarmId = intent.getIntExtra("alarmId", -1)

        val title = intent.getStringExtra("alarmTitle")
            ?: "Waktunya Minum Obat!"

        val body = intent.getStringExtra("alarmBody")
            ?: "Jangan lupa minum obat sesuai jadwal."

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(28), dp(32), dp(28), dp(32))
            setBackgroundColor(Color.rgb(12, 22, 43))
        }

        val heading = TextView(this).apply {
            text = "SAJAGA"
            textSize = 30f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setTypeface(null, Typeface.BOLD)
        }

        val subtitle = TextView(this).apply {
            text = "PENGINGAT MINUM OBAT"
            textSize = 12f
            setTextColor(Color.rgb(120, 190, 255))
            gravity = Gravity.CENTER
            setPadding(0, dp(8), 0, dp(32))
        }

        val message = TextView(this).apply {
            text = title
            textSize = 24f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setTypeface(null, Typeface.BOLD)
        }

        val description = TextView(this).apply {
            text = body
            textSize = 16f
            setTextColor(Color.LTGRAY)
            gravity = Gravity.CENTER
            setPadding(0, dp(16), 0, dp(36))
        }

        val takenButton = Button(this).apply {
            text = "Minum Sekarang"
            textSize = 16f
            isAllCaps = false
            setOnClickListener {
                handleAlarmAction("taken")
            }
        }

        val skippedButton = Button(this).apply {
            text = "Lewati Jadwal"
            textSize = 16f
            isAllCaps = false
            setOnClickListener {
                handleAlarmAction("skipped")
            }
        }

        root.addView(heading)
        root.addView(subtitle)
        root.addView(message)
        root.addView(description)

        root.addView(
            takenButton,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(56)
            )
        )

        root.addView(
            skippedButton,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(56)
            ).apply {
                topMargin = dp(12)
            }
        )

        setContentView(root)
    }

    private fun handleAlarmAction(action: String) {
        val prefs = getSharedPreferences(
            PREFS_NAME,
            MODE_PRIVATE
        )

        val scheduleId = prefs.getString(
            "alarm_schedule_$alarmId",
            null
        )

        // Simpan tindakan untuk diproses oleh Flutter.
        prefs.edit()
            .putString("pending_action", action)
            .putString("pending_schedule_id", scheduleId)
            .putInt("pending_alarm_id", alarmId)
            .apply()

        stopAlarm()

        // Buka MainActivity tanpa melewati keamanan layar kunci.
        val mainIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }

        startActivity(mainIntent)
        finish()
    }

    private fun stopAlarm() {
        if (alarmId != -1) {
            sendBroadcast(
                Intent(this, AlarmReceiver::class.java).apply {
                    action = "com.gdelataillade.alarm.ACTION_STOP"
                    putExtra("id", alarmId)
                }
            )
        }
    }

    private fun dp(value: Int): Int {
        return (value * resources.displayMetrics.density).toInt()
    }
}
