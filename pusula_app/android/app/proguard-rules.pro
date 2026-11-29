# Flutter / Android R8 kuralları (Pusula)
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Android bileşenleri ve WorkManager işçisi (yansıma ile başlatılır)
-keep class app.pusula.pusula_app.MainActivity { *; }
-keep class app.pusula.pusula_app.PusulaLiveMonitorService { *; }
-keep class app.pusula.pusula_app.PusulaAlarmReceiver { *; }
-keep class app.pusula.pusula_app.PusulaPeriodicScanWorker { *; }
-keepclassmembers class * extends androidx.work.Worker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
-keepclassmembers class * extends androidx.work.ListenableWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}

# sqflite eklentisi
-keep class com.tekartik.sqflite.** { *; }

# Flutter Play Store deferred components (uygulamada kullanılmıyor; R8 isteğe bağlı referanslar için)
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**
