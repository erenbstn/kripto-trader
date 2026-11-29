package app.pusula.pusula_app

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    companion object {
        private const val REQ_POST_NOTIFICATIONS = 4101
    }

    private val channelName = "app.pusula/background"
    private val updateChannelName = "app.pusula/update"
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updateChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppVersion" -> {
                        try {
                            val pInfo = packageManager.getPackageInfo(packageName, 0)
                            val versionCode = PackageInfoCompat.getLongVersionCode(pInfo)
                            result.success(
                                mapOf(
                                    "versionName" to (pInfo.versionName ?: "1.0.0"),
                                    "versionCode" to versionCode.toInt()
                                )
                            )
                        } catch (e: Exception) {
                            result.error("VERSION_ERROR", "Sürüm okunamadı (${e.javaClass.simpleName}).", null)
                        }
                    }
                    "getUpdateCacheDir" -> {
                        val dir = File(cacheDir, "updates").apply { mkdirs() }
                        result.success(dir.absolutePath)
                    }
                    "canRequestPackageInstalls" -> {
                        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(allowed)
                    }
                    "openUnknownSourcesSettings" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                                    data = Uri.parse("package:$packageName")
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(intent)
                            }
                            result.success(true)
                        } catch (_: Throwable) {
                            result.success(false)
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK yolu boş.", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val updatesRoot = File(cacheDir, "updates").canonicalFile
                            val rootPrefix = updatesRoot.path.let {
                                if (it.endsWith(File.separator)) it else it + File.separator
                            }
                            val apkFile = File(path).canonicalFile
                            if (!apkFile.path.startsWith(rootPrefix) ||
                                !apkFile.isFile ||
                                apkFile.length() <= 4L ||
                                !apkFile.name.endsWith(".apk", ignoreCase = true)
                            ) {
                                result.error("INVALID_FILE", "APK dosyası doğrulanamadı.", null)
                                return@setMethodCallHandler
                            }
                            val header = ByteArray(4)
                            val readBytes = apkFile.inputStream().use { it.read(header) }
                            val isZipArchive = readBytes == 4 &&
                                header[0] == 0x50.toByte() &&
                                header[1] == 0x4B.toByte() &&
                                header[2] == 0x03.toByte() &&
                                header[3] == 0x04.toByte()
                            if (!isZipArchive) {
                                result.error("INVALID_FILE", "APK arşivi doğrulanamadı.", null)
                                return@setMethodCallHandler
                            }
                            val uri = FileProvider.getUriForFile(
                                applicationContext,
                                "${packageName}.fileprovider",
                                apkFile
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("INSTALL_ERROR", "APK kurulumu başlatılamadı (${e.javaClass.simpleName}).", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "schedulePeriodicScan" -> {
                            val minutes = (call.argument<Number>("intervalMinutes")?.toLong() ?: 15L).coerceAtLeast(15L)
                            val req = PeriodicWorkRequestBuilder<PusulaPeriodicScanWorker>(minutes, TimeUnit.MINUTES)
                                .build()
                            WorkManager.getInstance(applicationContext).enqueueUniquePeriodicWork(
                                "pusula_periodic_scan",
                                ExistingPeriodicWorkPolicy.KEEP,
                                req
                            )
                            result.success(true)
                        }
                        "scheduleExactAlarms" -> {
                            val sundayMs = call.argument<Number>("sundayReportMs")?.toLong()
                            val bistOpenMs = call.argument<Number>("bistOpenMs")?.toLong()
                            val bistCloseMs = call.argument<Number>("bistCloseMs")?.toLong()
                            if (sundayMs != null) scheduleExact(101, "sunday_report", sundayMs)
                            if (bistOpenMs != null) scheduleExact(102, "bist_open", bistOpenMs)
                            if (bistCloseMs != null) scheduleExact(103, "bist_close", bistCloseMs)
                            result.success(true)
                        }
                        "setLiveMonitor" -> {
                            val enabled = call.argument<Boolean>("enabled") ?: false
                            val svcIntent = Intent(applicationContext, PusulaLiveMonitorService::class.java)
                            if (enabled) {
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                    applicationContext.startForegroundService(svcIntent)
                                } else {
                                    applicationContext.startService(svcIntent)
                                }
                            } else {
                                applicationContext.stopService(svcIntent)
                            }
                            result.success(enabled)
                        }
                        "isIgnoringBatteryOptimizations" -> {
                            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                            result.success(pm.isIgnoringBatteryOptimizations(packageName))
                        }
                        "requestIgnoreBatteryOptimizations" -> {
                            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                            if (!pm.isIgnoringBatteryOptimizations(packageName)) {
                                val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                    data = Uri.parse("package:$packageName")
                                }
                                startActivity(intent)
                            }
                            result.success(true)
                        }
                        "initNotificationChannels" -> {
                            ensureChannels()
                            result.success(true)
                        }
                        "areNotificationsEnabled" -> {
                            result.success(hasNotificationPermission(applicationContext))
                        }
                        "requestNotificationPermission" -> {
                            ensureChannels()
                            if (hasNotificationPermission(applicationContext)) {
                                result.success(true)
                            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                pendingNotificationPermissionResult?.success(false)
                                pendingNotificationPermissionResult = result
                                ActivityCompat.requestPermissions(
                                    this,
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                    REQ_POST_NOTIFICATIONS
                                )
                            } else {
                                result.success(false)
                            }
                        }
                        "openNotificationSettings" -> {
                            result.success(openAppNotificationSettings())
                        }
                        "showLocalNotification" -> {
                            ensureChannels()
                            if (!hasNotificationPermission(applicationContext)) {
                                result.success(false)
                                return@setMethodCallHandler
                            }
                            val id = call.argument<Number>("id")?.toInt() ?: 1000
                            val chId = call.argument<String>("channelId") ?: "pusula_signal"
                            val title = call.argument<String>("title") ?: "Pusula"
                            val body = call.argument<String>("body") ?: ""
                            val high = call.argument<Boolean>("highPriority") ?: false
                            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                            val notif = NotificationCompat.Builder(applicationContext, chId)
                                .setSmallIcon(R.drawable.ic_stat_pusula)
                                .setContentTitle(title)
                                .setContentText(body)
                                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                                .setPriority(
                                    if (high) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_DEFAULT
                                )
                                .setAutoCancel(true)
                                .build()
                            nm.notify(id, notif)
                            result.success(true)
                        }
                        "clearLocalArtifacts" -> {
                            applicationContext.getSharedPreferences("pusula_bg", Context.MODE_PRIVATE)
                                .edit()
                                .clear()
                                .apply()
                            WorkManager.getInstance(applicationContext).cancelUniqueWork("pusula_periodic_scan")
                            applicationContext.stopService(Intent(applicationContext, PusulaLiveMonitorService::class.java))
                            cancelAlarm(101, "sunday_report")
                            cancelAlarm(102, "bist_open")
                            cancelAlarm(103, "bist_close")
                            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                            nm.cancelAll()
                            val updatesDir = File(cacheDir, "updates")
                            if (updatesDir.exists()) {
                                updatesDir.deleteRecursively()
                            }
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Throwable) {
                    // OEM Android cihazlarda alarm/pil/bildirim servisleri istisna fırlatırsa
                    // uygulamanın başlangıçta çökmesini engelle.
                    result.success(false)
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (requestCode == REQ_POST_NOTIFICATIONS) {
            val pending = pendingNotificationPermissionResult
            pendingNotificationPermissionResult = null
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED &&
                hasNotificationPermission(applicationContext)
            pending?.success(granted)
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun openAppNotificationSettings(): Boolean {
        return try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                }
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:$packageName")
                }
            }.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun ensureChannels() {
        try {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val channels = listOf(
                NotificationChannel("pusula_signal", "Sinyal", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Yeni teknik kurulum ve giriş bölgesi bildirimleri"
                },
                NotificationChannel("pusula_outcome", "Sonuç", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Hedef, stop, başabaş ve stopa yakınlık bildirimleri"
                },
                NotificationChannel("pusula_report", "Rapor", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "Pazar günü haftalık rapor bildirimleri"
                },
                NotificationChannel("pusula_system", "Sistem", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Veri kaynağı ve canlı izleme durum bildirimleri"
                }
            )
            for (ch in channels) {
                nm.createNotificationChannel(ch)
            }
        } catch (_: Throwable) {
            // Kanal oluşturma hatası uygulamayı durdurmamalı.
        }
    }

    private fun scheduleExact(requestCode: Int, kind: String, triggerAtMs: Long) {
        try {
            val am = getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val intent = Intent(applicationContext, PusulaAlarmReceiver::class.java).apply {
                putExtra("alarm_kind", kind)
            }
            val pi = PendingIntent.getBroadcast(
                applicationContext,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !am.canScheduleExactAlarms()) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pi)
            } else {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pi)
            }
        } catch (_: Throwable) {
            // Kesin alarm izni veya OEM kısıtlamasında sessizce geri çekil.
        }
    }

    private fun cancelAlarm(requestCode: Int, kind: String) {
        try {
            val am = getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val intent = Intent(applicationContext, PusulaAlarmReceiver::class.java).apply {
                putExtra("alarm_kind", kind)
            }
            val pi = PendingIntent.getBroadcast(
                applicationContext,
                requestCode,
                intent,
                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
            )
            if (pi != null) {
                am.cancel(pi)
                pi.cancel()
            }
        } catch (_: Throwable) {
            // İptal hatası silme işlemini engellememeli.
        }
    }
}

internal fun hasNotificationPermission(context: Context): Boolean {
    val nmEnabled = NotificationManagerCompat.from(context).areNotificationsEnabled()
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        val granted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.POST_NOTIFICATIONS
        ) == PackageManager.PERMISSION_GRANTED
        return granted && nmEnabled
    }
    return nmEnabled
}

class PusulaPeriodicScanWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        // Arka plan periyodik kontrol işareti kaydedilir
        applicationContext.getSharedPreferences("pusula_bg", Context.MODE_PRIVATE)
            .edit()
            .putLong("last_periodic_scan_ms", System.currentTimeMillis())
            .apply()
        return Result.success()
    }
}

class PusulaAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (!hasNotificationPermission(context)) return
        val kind = intent?.getStringExtra("alarm_kind") ?: "scheduled"
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channelId = if (kind == "sunday_report") "pusula_report" else "pusula_system"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                channelId,
                if (kind == "sunday_report") "Rapor" else "Sistem",
                NotificationManager.IMPORTANCE_DEFAULT
            )
            nm.createNotificationChannel(ch)
        }
        val (title, body) = when (kind) {
            "sunday_report" -> "Pazar raporun hazır" to "Haftalık BIST ve Kripto analizini görmek için Pusula'yı açın."
            "bist_open" -> "BIST seansı açıldı" to "Sürekli işlem seansı başladı; açık sinyaller izleniyor."
            "bist_close" -> "BIST seansı kapandı" to "Gün sonu kapanış verileri güncelleniyor."
            else -> "Pusula zamanlı kontrol" to "Piyasa durumu kontrol edildi."
        }
        val notif = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_stat_pusula)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .build()
        nm.notify(kind.hashCode(), notif)
    }
}

class PusulaLiveMonitorService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val channelId = "pusula_system"
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(channelId, "Sistem", NotificationManager.IMPORTANCE_LOW)
            nm.createNotificationChannel(ch)
        }
        val notification = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_stat_pusula)
            .setContentTitle("Pusula Canlı İzleme Aktif")
            .setContentText("Açık sinyaller ve kurulumlar 1 dk aralıkla yerel olarak izleniyor.")
            .setOngoing(true)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(9001, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(9001, notification)
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
    }

    override fun onDestroy() {
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
