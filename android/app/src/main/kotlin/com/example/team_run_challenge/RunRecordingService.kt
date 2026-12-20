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
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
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

/**
 * Při chůzi jen naslouchá polohám, které si vyžádala jiná aplikace (sama GPS nezapíná).
 * Po rozpoznání běhu z nich udělá začátek trasy a nahrává GPS, dokud běh neskončí.
 */
class RunRecordingService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var file: File? = null
    private var startedAt = 0L
    private var lastMovementAt = 0L
    private var anchor: Location? = null
    private var pointCount = 0
    private var lastPointTime = 0L
    private var listeningSince = 0L
    private var lastPendingTime = 0L

    /** Polohy zapnuté jinou aplikací, typicky tou od hodinek hned po startu běhu. */
    private val passiveListener = object : LocationListener {
        override fun onLocationChanged(location: Location) {
            if (location.provider != LocationManager.GPS_PROVIDER || location.time <= lastPendingTime) return
            val pending = RunTracking.pendingFile(this@RunRecordingService)
            try {
                // Po výpadku se začíná znovu, aby zůstal jen souvislý úsek těsně před během.
                if (location.time - lastPendingTime > RunTracking.MAX_PENDING_GAP_MILLIS) {
                    pending.delete()
                    RunTracking.log(this@RunRecordingService, "Jiná aplikace zapnula GPS, zachytávám polohu")
                }
                pending.appendText(csvLine(location))
                lastPendingTime = location.time
            } catch (e: Exception) {
                finishListening("zápis selhal: ${e.message}")
            }
        }

        // Před Androidem 11 nemají tyto metody výchozí implementaci.
        override fun onProviderEnabled(provider: String) = Unit
        override fun onProviderDisabled(provider: String) = Unit

        @Deprecated("Systém ji volá jen před Androidem 10")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
    }

    private val listeningCheck = object : Runnable {
        override fun run() {
            val now = System.currentTimeMillis()
            val stoppedAt = RunTracking.stoppedWalkingAt(this@RunRecordingService)
            when {
                stoppedAt != 0L && now - stoppedAt > LISTEN_AFTER_WALK_MILLIS -> finishListening("chůze skončila")
                now - listeningSince > MAX_DURATION_MILLIS -> finishListening("příliš dlouhá chůze")
                else -> handler.postDelayed(this, CHECK_INTERVAL_MILLIS)
            }
        }
    }

    private val locationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            val target = file ?: return
            try {
                // První poloha bývá starší a mohla by se vrátit před už zachycený začátek.
                val fresh = result.locations.filter { it.time > lastPointTime }
                target.appendText(fresh.joinToString("", transform = ::csvLine))
                fresh.lastOrNull()?.let { lastPointTime = it.time }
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

    private fun csvLine(location: Location) =
        "${location.time},${location.latitude},${location.longitude},${location.accuracy}\n"

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            if (file == null) finishListening("ručně") else finish("ručně")
            return START_NOT_STICKY
        }
        // Prázdný záměr = systém službu ukončil a znovu spustil; pokračujeme v tom, co běželo.
        val listenOnly = file == null &&
            (intent?.action == ACTION_LISTEN || (intent == null && RunTracking.currentFile(this) == null))
        try {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                if (listenOnly) buildListeningNotification() else buildNotification(),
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
        if (listenOnly) {
            if (!isListening) beginListening()
            return if (isListening) START_STICKY else START_NOT_STICKY
        }
        if (file == null) begin(intent)
        return if (file == null) START_NOT_STICKY else START_STICKY
    }

    @SuppressLint("MissingPermission")
    private fun beginListening() {
        if (!RunTracking.isEnabled(this)) {
            finishListening("záznam je vypnutý")
            return
        }
        isListening = true
        listeningSince = System.currentTimeMillis()
        lastPendingTime = RunTracking.lastPendingTime(this)
        try {
            getSystemService(LocationManager::class.java).requestLocationUpdates(
                LocationManager.PASSIVE_PROVIDER,
                0L,
                0f,
                passiveListener,
                Looper.getMainLooper(),
            )
        } catch (e: Exception) {
            finishListening("poloha není dostupná: ${e.message}")
            return
        }
        RunTracking.log(this, "Naslouchám poloze")
        handler.postDelayed(listeningCheck, CHECK_INTERVAL_MILLIS)
    }

    private fun stopPassiveUpdates() {
        isListening = false
        handler.removeCallbacks(listeningCheck)
        getSystemService(LocationManager::class.java).removeUpdates(passiveListener)
    }

    /** Běh nepřišel: dočasné body se smažou. */
    private fun finishListening(reason: String) {
        if (isListening) RunTracking.log(this, "Naslouchání ukončeno: $reason")
        stopPassiveUpdates()
        RunTracking.pendingFile(this).delete()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    @SuppressLint("MissingPermission")
    private fun begin(intent: Intent?) {
        val now = System.currentTimeMillis()
        startedAt = now
        lastMovementAt = now
        // Po ukončení systémem navážeme na stejný soubor.
        val previous = if (intent == null) RunTracking.currentFile(this) else null
        // Zachycený začátek patří jen k rozpoznanému běhu, ne k ručnímu zkoušení.
        val captured = if (intent?.action == ACTION_RUN) RunTracking.promotePending(this) else null
        stopPassiveUpdates()
        RunTracking.pendingFile(this).delete()
        lastPointTime = if (captured != null) lastPendingTime else 0L
        val target = previous ?: captured ?: File(RunTracking.directory(this), "$now.csv")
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
        if (isListening) {
            RunTracking.log(this, "Naslouchání ukončil systém")
            stopPassiveUpdates()
        }
        if (file != null) {
            RunTracking.log(this, "Službu ukončil systém, bodů: $pointCount")
            stopRecording()
        }
        super.onDestroy()
    }

    private fun buildListeningNotification(): Notification {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(LISTEN_CHANNEL_ID, "Čekání na začátek běhu", NotificationManager.IMPORTANCE_MIN),
        )
        return NotificationCompat.Builder(this, LISTEN_CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle("Čekám na začátek běhu")
            .setContentText("GPS nezapínám. Když běh nezačne, nic se neuloží.")
            .setContentIntent(openIntent())
            .setOngoing(true)
            .setSilent(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_DEFERRED)
            .addAction(0, "Ukončit", stopIntent())
            .build()
    }

    private fun openIntent(): PendingIntent = PendingIntent.getActivity(
        this,
        2,
        Intent(this, MainActivity::class.java),
        PendingIntent.FLAG_IMMUTABLE,
    )

    private fun stopIntent(): PendingIntent = PendingIntent.getService(
        this,
        3,
        Intent(this, RunRecordingService::class.java).setAction(ACTION_STOP),
        PendingIntent.FLAG_IMMUTABLE,
    )

    private fun buildNotification(): Notification {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Záznam trasy běhu", NotificationManager.IMPORTANCE_LOW),
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle("Nahrávám trasu běhu")
            .setContentText("Trasa se ukládá jen do tohoto telefonu.")
            .setContentIntent(openIntent())
            .setOngoing(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(0, "Ukončit", stopIntent())
            .build()
    }

    companion object {
        private const val ACTION_STOP = "com.example.team_run_challenge.STOP_RECORDING"
        private const val ACTION_LISTEN = "com.example.team_run_challenge.LISTEN"
        private const val ACTION_RUN = "com.example.team_run_challenge.RUN_DETECTED"
        private const val EXTRA_REASON = "reason"
        private const val CHANNEL_ID = "run_recording"
        private const val LISTEN_CHANNEL_ID = "run_listening"
        private const val NOTIFICATION_ID = 42
        private const val CHECK_INTERVAL_MILLIS = 30_000L
        private const val AFTER_RUN_MILLIS = 3 * 60_000L
        private const val LISTEN_AFTER_WALK_MILLIS = 10 * 60_000L
        private const val NO_MOVEMENT_MILLIS = 5 * 60_000L
        private const val MAX_DURATION_MILLIS = 5 * 60 * 60_000L

        // Služba běží ve stejném procesu, po jeho ukončení hodnota správně zmizí.
        @Volatile
        private var isListening = false

        /** Rozpoznaný běh; naváže na body zachycené při naslouchání. */
        fun startRun(context: Context) = launch(context, ACTION_RUN, "rozpoznaný běh")

        fun startManual(context: Context) = launch(context, null, "ručně")

        fun listen(context: Context) {
            if (!isListening && RunTracking.currentFile(context) == null) launch(context, ACTION_LISTEN, null)
        }

        private fun sendStop(context: Context) {
            context.startService(Intent(context, RunRecordingService::class.java).setAction(ACTION_STOP))
        }

        private fun launch(context: Context, action: String?, reason: String?) {
            try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, RunRecordingService::class.java)
                        .setAction(action)
                        .putExtra(EXTRA_REASON, reason),
                )
            } catch (e: Exception) {
                RunTracking.log(context, "Nahrávání nešlo spustit: ${e.javaClass.simpleName}: ${e.message}")
            }
        }

        /** Volá se jen z otevřené aplikace. */
        fun stop(context: Context) {
            if (isListening || RunTracking.currentFile(context) != null) sendStop(context)
        }
    }
}
