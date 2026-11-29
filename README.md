# Pusula — kişisel yatırım asistanı (geliştirme aşamasında)

> **Yatırım tavsiyesi değildir.** Sistem gerçek emir açmaz, borsa/aracı kurum anahtarı kullanmaz;
> yalnızca analiz ve sinyal üretir. **Sadece Spot** analiz odaklıdır; kaldıraçlı veya marjin işlem önermez.

Bu depo üç şeyi barındırır:

1. **Python referans motoru** (`main.py`, `agents/`): 11 ajanlı, sıfır bağımlılıklı kripto analiz motoru.
   Mobil uygulamanın analiz çekirdeği için başvuru kaynağıdır.
2. **`pusula_core/`**: mobil uygulamanın saf Dart analiz çekirdeği (veri katmanı, BIST takvimi/evreni, göstergeler, 6 kurulum, Monte Carlo, sinyal günlüğü, haftalık rapor, strateji optimizasyonu).
3. **`pusula_app/`**: Flutter (Android + Web önizleme) uygulaması; SQLite v2 kalıcı depolama, yerel bildirim motoru, Android arka plan zamanlayıcısı ve GitHub Releases uygulama içi güncelleyici. Kararlar: [docs/kararlar.md](docs/kararlar.md),
   plan: [docs/plan.md](docs/plan.md), sürümler: [docs/degisiklik-gunlugu.md](docs/degisiklik-gunlugu.md).

## Durum

| Faz | Durum |
|---|---|
| 0 — Telegram temizliği, token silme | Tamam |
| 1 — Veri katmanı, BIST takvimi ve evreni | Tamam |
| 2 — Analiz çekirdeği ve sinyal günlüğü (`pusula_core` 0.2.0) | Tamam (58 test) |
| 3 — Haftalık rapor ve bütçe ağırlıklandırma (`pusula_core` 0.3.0) | Tamam (63 test) |
| 4 — Flutter iskeleti, depolama, arka plan, yerel bildirimler ve APK (`pusula_app` 0.1.0) | Tamam (8 test + APK) |
| 5 — "GÜNDÜZ" arayüzü, 3D bütçe halkası ve 4 ekran (`pusula_app` 0.2.0) | Tamam (11 test + Web önizleme) |
| 6 — Kendini geliştirme, Wilson %95 GA, 30 sinyal kuralı ve sürüm geri alma (`pusula_core` 0.4.0) | Tamam (66 test) |
| 7 — Yayına hazırlık, gizlilik metni, çok kullanıcı denetimi ve Play beyan listesi (`pusula_app` 1.0.0) | Tamam ([docs/gizlilik-ve-play-beyan.md](docs/gizlilik-ve-play-beyan.md)) |
| K9/K10, Güncelleyici & Sertleştirme (`pusula_core` 0.5.0, `pusula_app` 1.1.1) | Tamam (Python: 17, `pusula_core`: 105, `pusula_app`: 77 test) |

Doğrulanmış test paketleri (tümü ağsız, sentetik/sahte verilerle):
- Python referans motoru: **17 test** (`python -m unittest discover -s tests`)
- `pusula_core`: **105 test** (`dart analyze` + `dart test`)
- `pusula_app`: **77 test** (`flutter analyze` + `flutter test`)

> Gerçek cihaz üzerinde doğrulama gerektiren konular (OEM pil öldürücüleri, Doze altında zamanlama, kilit ekranı bildirimleri) ayrıca [docs/plan.md](docs/plan.md) altında listelenir.

## Python referans motoru

Kripto evreni sabittir (`config.json` → `watchlist_symbols`): ONDOUSDT, HBARUSDT, BTCUSDT, SIRENUSDT,
XAGUSDT, LINKUSDT, SOLUSDT, PAXGUSDT, XRPUSDT, ETHUSDT.

| # | Ajan | Görev |
|---|---|---|
| 1 | `scanner_agent` | 5 dk mumda 6 kurulum taraması |
| 2 | `news_agent` | RSS + Korku/Açgözlülük; kritik haberde veto |
| 3 | `whale_agent` | Alıcı baskısı, emir defteri, fonlama oranı |
| 4 | `entry_agent` | Yalnızca kapanmış mumla giriş teyidi |
| 5 | `exit_agent` | Stop, hedef, başabaş, süre sınırı |
| 6 | `timemachine_agent` | Monte Carlo olasılık süzgeci |
| 7 | `budget_agent` | Sanal kasaya göre boyut |
| 8 | `risk_agent` | 16 kurallı risk kapısı |
| 9 | `broker_agent` | Sanal (kağıt) pozisyon defteri |
| 10 | `alerts_agent` | Açık pozisyon izleme |
| 11 | `notifier` | Yalnızca yerel bildirim (`data/notifications.jsonl`) |

```powershell
python main.py analyze BTCUSDT   # tek varlık analizi (canlı veri çeker)
python main.py once              # tek tarama + izleme turu
python main.py status            # sanal kasa özeti
python -m unittest discover -s tests   # 17 test (sentetik veri, ağ gerekmez)
```

`backtest_3ay.py` proje kuralı gereği çalıştırılmaz; performans yalnızca sistemin ileriye dönük
ürettiği sinyallerin gerçekleşen sonuçlarıyla ölçülür.

## Gizlilik, depolama, güvenlik ve erişilebilirlik

- **Gizlilik ve sıfır sır politikası:** Kodda, yapılandırmada ve loglarda anahtar/token bulunmaz; motor `.env` okumaz. Bildirimler yalnızca yereldir; telemetri, reklam veya üçüncü taraf mesajlaşma servisi yoktur.
- **SQLite v2 şeması ve veri yaşam döngüsü:** Mobil uygulama verileri yalnızca cihazdaki SQLite v2 veritabanında (`pusula_local.db`: `candle_cache`, `signal_journal`, `weekly_reports`, `app_settings`, `strategy_versions`, `notifications`) tutulur; `WAL`, `busy_timeout = 5000`, `foreign_keys = ON`, sorgu indeksleri ve `v1 → v2` kayıpsız geçiş uygulanır (Web ve testlerde otomatik `StorageBundle.inMemory()`).
- **Yedekleme ve kalıcı silme kontrolleri:** Android bulut yedeği kapalıdır (`android:allowBackup="false"`, `android:fullBackupContent="false"`). Kullanıcı **Ayarlar** ekranından boyut/kayıt sınırı doğrulamalı JSON yedek dışa/içe aktarabilir (`Yedeği Dışa Aktar` / `Yedeği İçe Aktar`), ayarları varsayılana döndürebilir (`Ayarları Sıfırla`) veya tüm yerel tabloları, bildirim geçmişini, arka plan zamanlamalarını ve güncelleme önbelleğini tek dokunuşla silebilir (`Tüm Verileri Sil`). Ayrıntılar: [docs/gizlilik-ve-play-beyan.md](docs/gizlilik-ve-play-beyan.md).
- **HTTPS, güncelleyici ve R8 sertleştirme:** `NetworkHttpFetcher` üretimde yalnızca `HTTPS` kabul eder, `userInfo` içeren URI'leri ve 10 MB üstü yanıtları reddeder; hata günlüklerine tam URL veya kullanıcı bütçesi yazılmaz. Uygulama içi GitHub Releases APK güncelleyici yalnızca `github.com`, `api.github.com` ve `*.githubusercontent.com` HTTPS yönlendirmelerini kabul eder, 250 MB sınırı ve ZIP/APK (`PK`) sihirli başlık doğrulaması uygular. Android release derlemelerinde `isMinifyEnabled = true`, `isShrinkResources = true` ve `proguard-rules.pro` ile R8 küçültme etkindir; yerel imza anahtarı `araclar/keystore-olustur.ps1` ile rastgele güçlü parolayla üretilir.
- **Performans ve durum mimarisi:** `Indicators` (`wilderRsiPair`, `Float64List`) ve `MonteCarloSimulator` (`Float64List` blok önyükleme dizileri) ek liste kopyalarını azaltır; `Donut3DChart` döndürme sırasında `ValueNotifier` ile gereksiz widget yeniden kurulumunu önler; durum katmanı `PusulaAppState`, `demo_seed_builder.dart` ve `scan_runner.dart` olarak ayrıştırılmıştır.
- **WCAG 2.1 AA erişilebilirlik:** `PusulaPalette.light` (GÜNDÜZ) ve `PusulaPalette.dark` (Phantom OLED) temalarında tüm metin/zemin ve rozet/çip renk çiftleri en az `4.5:1` karşıtlık oranını korur; etkileşimli hedefler en az `48×48 dp` boyutunda ve `Semantics` etiketlidir (`accessibility_audit_test.dart`). Büyük metin ölçeklerinde taşma önlenir; sistem animasyon azaltma ve pil tasarrufu kipinde 2D sade görünüme geçilir.

## Geliştirici notları

- Araçlar varsayılan olarak `$HOME\dev` (`C:\Users\<kullanıcı>\dev`) altında konumlanır (Flutter, Temurin JDK 17.0.21+9, Android SDK ve `PUB_CACHE`). Farklı bir kök dizin kullanmak için `PUSULA_DEV_ROOT` ortam değişkenini ayarlayın.
- Her yeni terminalde ortamı yalnızca o oturum için açın (sistem PATH'i değiştirilmez):
  - PowerShell: `. .\araclar\ortam.ps1` (Web önizlemesi için yerel salt-okunur `127.0.0.1:8787` CORS köprüsünü de başlatır)
  - Git Bash: `source araclar/ortam.sh`
- Dart çekirdeği (`105 test`): `cd pusula_core; dart pub get; dart analyze; dart test`
- Canlı duman testi (ağ gerekir, birim testlerin parçası değil): `dart run tool/smoke.dart --all`
- Testler `config.json` dosyasını okur; yapılandırma şeması değişirse testleri güncelleyin.
- Flutter analiz, test (`77 test`) ve APK derleme adımları:
  ```powershell
  . .\araclar\ortam.ps1
  cd pusula_app
  flutter pub get
  flutter analyze
  flutter test
  flutter build apk --debug
  # Telefon USB hata ayıklama ile bağlıysa:
  adb devices
  adb install -r build\app\outputs\flutter-apk\app-debug.apk
  ```
