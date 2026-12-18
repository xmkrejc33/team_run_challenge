package com.example.team_run_challenge

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.location.Location
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import java.io.File

/** Nahrává GPS do souboru v telefonu, dokud běh neskončí. */
class RunRecordingService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var file: File? = null
    private var startedAt = 0L
    private var lastMovementAt = 0L
    private var anchor: Location? = null
    private var pointCount = 0

    private val locationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            val target = file ?: return
            try {
                target.appendText(
                    result.locations.joinToString("") {
                        "${it.time},${it.latitude},${it.longitude},${it.accuracy}\n"
                    },
                )
            } catch (e: Exception) {
                finish("zápis selhal: ${e.message}")
                return
            }
            if (pointCount == 0) {
                val seconds = (System.currentTimeMillis() - startedAt) / 1000
                RunTracking.log(this@RunRecordingService, "První poloha po $seconds s")
            }
            pointCount += result.locations.size
            result.locations.forEach(::trackMovement)
            checkEnd()
        }
    }

    private val periodicCheck = object : Runnable {
        override fun run() {
            if (!checkEnd()) handler.postDelayed(this, CHECK_INTERVAL_MILLIS)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            finish("ručně")
            return START_NOT_STICKY
        }
        try {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                buildNotification(),
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                } else {
                    0
                },
            )
        } catch (e: Exception) {
            RunTracking.log(this, "Nahrávání na pozadí zakázáno: ${e.javaClass.simpleName}: ${e.message}")
            finish("systém nahrávání nepovolil")
            return START_NOT_STICKY
        }
        if (file == null) begin(intent)
        return if (file == null) START_NOT_STICKY else START_STICKY
    }

    @SuppressLint("MissingPermission")
    private fun begin(intent: Intent?) {
        val now = System.currentTimeMillis()
        startedAt = now
        lastMovementAt = now
        // Prázdný záměr = systém službu ukončil a znovu spustil; navážeme na stejný soubor.
        val previous = if (intent == null) RunTracking.currentFile(this) else null
        val target = previous ?: File(RunTracking.directory(this), "$now.csv")
        file = target
        RunTracking.setCurrentFile(this, target)
        val reason = intent?.getStringExtra(EXTRA_REASON) ?: "obnoveno po ukončení systémem"
        RunTracking.log(this, "Nahrávání spuštěno: $reason")

        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1000L)
            .setMinUpdateIntervalMillis(1000L)
            .build()
        try {
            LocationServices.getFusedLocationProviderClient(this)
                .requestLocationUpdates(request, locationCallback, Looper.getMainLooper())
                .addOnFailureListener { finish("GPS selhalo: ${it.message}") }
        } catch (e: SecurityException) {
            finish("chybí oprávnění k poloze")
            return
        }
        handler.postDelayed(periodicCheck, CHECK_INTERVAL_MILLIS)
    }

    private fun trackMovement(location: Location) {
        if (location.accuracy > 30f) return
        val from = anchor
        if (from == null || from.distanceTo(location) > 40f) {
            anchor = location
            lastMovementAt = System.currentTimeMillis()
        }
    }

    /** Pojistky, aby GPS neběželo déle, než je potřeba. */
    private fun checkEnd(): Boolean {
        if (file == null) return true
        val now = System.currentTimeMillis()
        val endedAt = RunTracking.runEndedAt(this)
        val reason = when {
            endedAt != 0L && now - endedAt > AFTER_RUN_MILLIS -> "běh skončil"
            now - lastMovementAt > NO_MOVEMENT_MILLIS -> "bez pohybu"
            now - startedAt > MAX_DURATION_MILLIS -> "příliš dlouhý záznam"
            else -> return false
        }
        finish(reason)
        return true
    }

    private fun finish(reason: String) {
        if (file != null) {
            RunTracking.log(this, "Nahrávání ukončeno: $reason, bodů: $pointCount")
        }
        stopRecording()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun stopRecording() {
        handler.removeCallbacks(periodicCheck)
        LocationServices.getFusedLocationProviderClient(this).removeLocationUpdates(locationCallback)
        file = null
        anchor = null
        pointCount = 0
        RunTracking.setCurrentFile(this, null)
    }

    override fun onDestroy() {
        if (file != null) {
            RunTracking.log(this, "Službu ukončil systém, bodů: $pointCount")
            stopRecording()
        }
        super.onDestroy()
    }

    private fun buildNotification(): Notification {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Záznam trasy běhu", NotificationManager.IMPORTANCE_LOW),
        )
        val open = PendingIntent.getActivity(
            this,
            2,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this,
            3,
            Intent(this, RunRecordingService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle("Nahrávám trasu běhu")
            .setContentText("Trasa se ukládá jen do tohoto telefonu.")
            .setContentIntent(open)
            .setOngoing(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(0, "Ukončit", stop)
            .build()
    }

    companion object {
        private const val ACTION_STOP = "com.example.team_run_challenge.STOP_RECORDING"
        private const val EXTRA_REASON = "reason"
        private const val CHANNEL_ID = "run_recording"
        private const val NOTIFICATION_ID = 42
        private const val CHECK_INTERVAL_MILLIS = 30_000L
        private const val AFTER_RUN_MILLIS = 3 * 60_000L
        private const val NO_MOVEMENT_MILLIS = 5 * 60_000L
        private const val MAX_DURATION_MILLIS = 5 * 60 * 60_000L

        fun start(context: Context, reason: String) {
            try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, RunRecordingService::class.java).putExtra(EXTRA_REASON, reason),
                )
            } catch (e: Exception) {
                RunTracking.log(context, "Nahrávání nešlo spustit: ${e.javaClass.simpleName}: ${e.message}")
            }
        }

        /** Volá se jen z otevřené aplikace. */
        fun stop(context: Context) {
            if (RunTracking.currentFile(context) == null) return
            context.startService(Intent(context, RunRecordingService::class.java).setAction(ACTION_STOP))
        }
    }
}
