# Geliştirme ortamı (PowerShell). Kullanım:  . .\araclar\ortam.ps1
# Sistem ayarlarını değiştirmez; yalnızca bu oturum için geçerlidir.
$devRoot = if ($env:PUSULA_DEV_ROOT) { $env:PUSULA_DEV_ROOT } else { Join-Path $env:USERPROFILE "dev" }
$env:JAVA_HOME = Join-Path $devRoot "jdk-17.0.21+9"
$env:ANDROID_HOME = Join-Path $devRoot "android-sdk"
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
$env:PUB_CACHE = Join-Path $devRoot "pub-cache"
$flutterBin = Join-Path $devRoot "flutter\bin"
$env:Path = "$flutterBin;$env:JAVA_HOME\bin;$env:ANDROID_HOME\cmdline-tools\latest\bin;$env:ANDROID_HOME\platform-tools;" + $env:Path

# PC (Chrome / Web) önizlemesinde Yahoo Finance ve İş Yatırım CORS engeline takılmaması için
# yerel salt-okunur köprüyü (127.0.0.1:8787) arka planda başlatır.
$proxyScript = Join-Path $PSScriptRoot "cors_proxy.dart"
if (Test-Path $proxyScript) {
  $conn = Get-NetTCPConnection -LocalPort 8787 -State Listen -ErrorAction SilentlyContinue
  if (-not $conn) {
    $dartBat = Join-Path $flutterBin "dart.bat"
    if (Test-Path $dartBat) {
      Start-Process -FilePath $dartBat -ArgumentList "run `"$proxyScript`"" -WindowStyle Hidden
    }
  }
}
