# Pardus Ağ Tanılama ve İzleme Aracı (`netdiag`)

**BLM0365 Linux Araçları ve Kabuk Programlama — Pardus için Sistem Yönetim Aracı (Modül 3.6: Ağ Tanılama Aracı)**

`netdiag`, **Pardus (Debian tabanlı Linux)** üzerinde çalışmak üzere tamamen **Bash** ile geliştirilmiş modüler bir ağ tanılama, izleme ve raporlama aracıdır.

Araç, yerel ağ yapılandırmasını analiz eder, yapılandırılan hedefler için DNS, ping (paket kaybı ve ortalama gecikme) ve TCP port kontrollerini gerçekleştirir, sistemde dinlenen TCP/UDP portlarını listeler ve elde edilen verilerden **Ağ Sağlığı Değerlendirme Sistemi** ile bağlantının genel sağlık durumunu yorumlayarak metin raporu üretir.

Tüm işlemler **tek bir çekirdek kütüphane katmanı** üzerinden yürütülür ve üç farklı çalışma kipinde kullanılabilir:
- **CLI (Komut Satırı Kipi):** Arayüzsüz çalışma ve `cron` otomasyonu için
- **TUI (Terminal Arayüzü):** `whiptail` ile menü tabanlı terminal kullanımı
- **GUI (Grafik Arayüzü):** `Zenity` ile masaüstü pencere kullanımı

---

## Tanıtım Videosu (YouTube)

> **YouTube Video Bağlantısı:** `[]`


---

## Proje Dizin Yapısı ve Mimari

Üç çalışma kipi (`CLI`, `TUI`, `GUI`) ve `cron` zamanlaması **aynı çekirdek fonksiyonları** çağırır; ağ analiz veya raporlama kodu hiçbir yerde tekrar edilmez.

```text
netdiag/
├── netdiag.sh              # Ana çalıştırılabilir betik ve kip yönlendiricisi
├── lib/
│   ├── core.sh             # Loglama (>> ve 2>>), hata kontrolü, bağımlılık ve güvenli ayar/hedef yükleme
│   ├── network_checks.sh   # Yerel ağ bilgisi, dinlenen portlar, hedef analizi, ağ sağlığı ve raporlama
│   ├── cron_manager.sh     # Crontab otomatik raporlama görevi ekleme, sorgulama ve kaldırma
│   ├── tui.sh              # whiptail tabanlı terminal arayüzü (--tui)
│   └── gui.sh              # Zenity tabanlı grafik arayüzü (--gui)
├── config/
│   ├── netdiag.conf        # Varsayılan yapılandırma ayarları
│   └── targets.conf        # Kontrol edilecek ağ hedefleri
├── logs/
│   └── .gitkeep            # İşlem ve hata kayıtları (netdiag.log)
└── reports/
    └── .gitkeep            # Üretilen metin raporları (rapor_YYYY-AA-GG_SS-DD.txt)
```

---

## Sistem Gereksinimleri ve Bağımlılıklar

| Bileşen | Gerekli Komutlar | Pardus / Debian Paketi |
|---|---|---|
| Ağ bilgisi ve dinlenen portlar | `ip`, `ss` | `iproute2` |
| Erişilebilirlik (ICMP) | `ping` | `iputils-ping` |
| DNS çözümleme | `dig` | `dnsutils` |
| Port erişilebilirliği | `nc` | `netcat-openbsd` |
| Metin işleme ve sıralama | `awk`, `grep`, `sed`, `sort` | `gawk`, `grep`, `sed`, `coreutils` |
| Otomatik zamanlama | `crontab` | `cron` |
| Terminal arayüzü (TUI) | `whiptail` | `whiptail` |
| Grafik arayüzü (GUI) | `zenity` | `zenity` |
| Statik kod denetimi *(opsiyonel)* | `shellcheck` | `shellcheck` |

---

## Pardus Üzerinde Kurulum

```bash
# 1. Gerekli sistem paketlerini kurun
sudo apt update
sudo apt install -y iproute2 iputils-ping dnsutils netcat-openbsd gawk grep sed coreutils cron whiptail zenity

# 2. Depoyu klonlayın
git clone https://github.com/mlkyzgt/pardus-netdiag.git
cd pardus-netdiag

# 3. Çalıştırma iznini doğrulayın
chmod +x netdiag.sh

# 4. Yardım ekranı ile kurulumu doğrulayın
./netdiag.sh --yardim
```

---

## Yapılandırma Dosyaları

### `config/netdiag.conf`
`lib/core.sh` içindeki `ayarlari_yukle` fonksiyonu tarafından `source` veya `eval` **kullanılmadan**, satır satır güvenli biçimde okunur ve doğrulanır:

```ini
LOG_FILE="logs/netdiag.log"
REPORT_DIR="reports"
PING_COUNT=3
MAX_LATENCY_MS=150
TARGETS_FILE="config/targets.conf"
```

### `config/targets.conf`
Biçim: `Etiket|Adres|Port|KritikMi` (`#` ile başlayan yorum satırları ve boş satırlar atlanır):

```text
GoogleDNS|8.8.8.8|53|EVET
PardusWeb|www.pardus.org.tr|443|EVET
YerelAgGecidi|GATEWAY|0|HAYIR
```

- `Adres`: IPv4 adresi, alan adı veya dinamik varsayılan ağ geçidi için `GATEWAY`
- `Port`: `0` (port kontrolü atlanır) veya `1–65535`
- `KritikMi`: Yalnızca `EVET` veya `HAYIR`

---

## Kullanım Kılavuzu

### 1. Komut Satırı Kipi (CLI)

```bash
# Yerel ağ yapılandırmasını göster (arayüz, IPv4, gateway, DNS)
./netdiag.sh --bilgi

# Hedef analizi ve ağ sağlığı değerlendirmesi çalıştır
./netdiag.sh --tara

# Dinlenen TCP ve UDP portlarını listele (program adları için sudo önerilir)
./netdiag.sh --portlar
sudo ./netdiag.sh --portlar

# Tüm kontrolleri çalıştır ve reports/rapor_YYYY-AA-GG_SS-DD.txt dosyasını oluştur
./netdiag.sh --rapor

# Kullanım bilgilerini göster
./netdiag.sh --yardim
```

### 2. Cron ile Otomatik Zamanlama

```bash
# Hazır periyot ile ekle (15dk, 30dk, saatlik, gunluk, haftalik)
./netdiag.sh --cron-ekle saatlik

# Özel 5 alanlı cron ifadesi ile ekle
./netdiag.sh --cron-ekle "*/30 * * * *"

# Aktif zamanlama durumunu görüntüle
./netdiag.sh --cron-durum

# Yalnızca netdiag görevini crontab'tan kaldır (diğer görevlere dokunmaz)
./netdiag.sh --cron-kaldir
```

### 3. Terminal Arayüzü (TUI — `whiptail`)

```bash
./netdiag.sh --tui
```

TUI ana menüsü üzerinden yerel ağ bilgisi, hedef tarama ve ağ sağlığı, dinlenen portlar, tam rapor oluşturma/görüntüleme, cron yönetimi ve son log kayıtları tek ekrandan yönetilebilir.

### 4. Grafik Arayüzü (GUI — `Zenity`)

```bash
./netdiag.sh --gui
```

Pardus masaüstü ortamında Zenity pencereleri, tarama sırasında ilerleme çubuğu (`--progress --pulsate`) ve sabit genişlikli rapor görüntüleyici (`Monospace 10`) ile tüm işlemler görsel olarak gerçekleştirilebilir.

---

## Özgün Özellik: Ağ Sağlığı Değerlendirme Sistemi

`ag_sagligini_degerlendir`, mevcut hedef analiz verilerini (`HEDEF_SONUCLARI`) yeniden ping/DNS sorgusu çalıştırmadan yorumlar ve bağlantının genel sağlık durumunu öncelik sırasına göre sınıflandırır:

| Öncelik | Durum | Kriter |
|---:|---|---|
| 1 | `YEREL AĞ SORUNU` | Varsayılan ağ geçidi bulunamıyor veya erişilemiyor |
| 2 | `DNS SORUNU` | Alan adının DNS çözümlemesi başarısız |
| 3 | `ERİŞİLEMİYOR` | Ping başarısız ve başka bir kontrol (ör. açık TCP portu) bağlantıyı doğrulamıyor |
| 4 | `KARARSIZ` | Paket kaybı mevcut veya ping başarılı iken hedef servis portu kapalı |
| 5 | `YAVAŞ` | Erişim mevcut ancak ortalama gecikme `MAX_LATENCY_MS` üzerinde |
| 6 | `SAĞLIKLI` | DNS, ping, gecikme ve port kontrolleri normal |

- **ICMP Güvenlik Duvarı Farkındalığı:** Ping yanıt vermese bile hedef TCP portu açıksa (ör. `www.pardus.org.tr:443`) hedef yanlışlıkla `ERİŞİLEMİYOR` olarak işaretlenmez; durum `SAĞLIKLI` korunur ve güvenlik duvarı ICMP engeli not olarak raporlanır.
- **Kritik / Kritik Olmayan Ayrımı:** `KritikMi=HAYIR` olan bir hedefteki arıza, kritik hedefler sağlıklı iken genel ağ durumunu gereksiz yere kritik kesinti seviyesine yükseltmez.
- **Çoklu Bulgu Koruması:** Bir hedefte birden fazla sorun varsa en ciddi durum ana durum olarak seçilir, diğer bulguların tamamı açıklama listesinde saklanır.

---

## Örnek CLI Çıktısı

```text
HEDEF ANALİZ SONUÇLARI
----------------------------------------------------------------------------------------------------------------
HEDEF           | ADRES                | DNS                | PING      | KAYIP   | GECIKME      | PORT         | KRITIK
----------------------------------------------------------------------------------------------------------------
GoogleDNS       | 8.8.8.8              | IP Dogrudan        | Erisildi  | %0      | 45.30ms      | 53/Acik      | EVET
PardusWeb       | www.pardus.org.tr    | Basarili           | Basarisiz | %100    | -            | 443/Acik     | EVET
YerelAgGecidi   | GW(172.17.0.1)       | IP Dogrudan        | Erisildi  | %0      | 0.17ms       | -            | HAYIR
----------------------------------------------------------------------------------------------------------------

AĞ SAĞLIĞI RAPORU
------------------------------------------------------------
Genel Durum: SAĞLIKLI
------------------------------------------------------------
GoogleDNS        : SAĞLIKLI (Kritik)
PardusWeb        : SAĞLIKLI (Kritik)
YerelAgGecidi    : SAĞLIKLI

Tespit Edilen Sorunlar:
  - PardusWeb hedefinde ICMP (ping) yanıt vermiyor ancak 443 numaralı port açık (güvenlik duvarı ICMP engelliyor olabilir).

Genel Değerlendirme:
  Ağ bağlantısı ve kontrol edilen tüm hedefler sağlıklı çalışıyor.
  (Başarılı hedef: 3 | Sorunlu hedef: 0)
------------------------------------------------------------
```

---

## Ekran Görüntüleri (Pardus)

### CLI — Ağ Sağlığı Değerlendirme Raporu (`--tara`)
![CLI Ağ Sağlığı Raporu](docs/screenshots/cli_saglik.jpg)

### CLI ve Cron Zamanlama
![CLI ve Cron Çıktısı](docs/screenshots/cli_cron.jpg)

### TUI (`whiptail`) — Ana Menü
![TUI Ana Menü](docs/screenshots/tui_menu.jpg)

### TUI (`whiptail`) — Hedef Analizi Sonucu
![TUI Hedef Analizi](docs/screenshots/tui_tara.jpg)

### TUI (`whiptail`) — Oluşturulan Rapor
![TUI Oluşturulan Rapor](docs/screenshots/tui_rapor.jpg)

### GUI (`Zenity`) — Ana Menü
![GUI Ana Menü](docs/screenshots/gui_menu.jpg)

### GUI (`Zenity`) — Yerel Ağ Bilgileri
![GUI Yerel Ağ Bilgileri](docs/screenshots/gui_bilgi.jpg)

### GUI (`Zenity`) — Hedef Analizi ve Ağ Sağlığı Raporu
![GUI Hedef Analizi ve Ağ Sağlığı](docs/screenshots/gui_sonuc.jpg)

---

## Zorunlu Özellikler Karşılama Tablosu (Bölüm 4)

| No | Özellik | Dosya | Satır Aralığı | Açıklama |
|---:|---|---|---|---|
| 1 | Üç çalışma kipi (CLI, TUI, GUI) | `netdiag.sh`, `lib/tui.sh`, `lib/gui.sh` | `netdiag.sh`: 100–200, `lib/tui.sh`: 304–341, `lib/gui.sh`: 404–453 | Kip `case "$1"` ile seçilir (`--bilgi/--tara/--portlar/--rapor`, `--tui`, `--gui`); üç kip de aynı çekirdek fonksiyonları çağırır. |
| 2 | Cron ile zamanlama | `lib/cron_manager.sh`, `netdiag.sh` | `lib/cron_manager.sh`: 104–201, `netdiag.sh`: 168–194 | `cron_gorevi_ekle`, `cron_gorevi_kaldir`, `cron_durum_goster` ile `--rapor` görevi `crontab`'a eklenir ve kaldırılır. |
| 3 | Günlük (log) tutma (`>>` ve `2>>`) | `lib/core.sh`, `lib/cron_manager.sh` | `lib/core.sh`: 123–179 (`2>>`: 165, `>>`: 171), `lib/cron_manager.sh`: 126 | `log_islem` tarih-saat damgasıyla `INFO` kayıtlarını `>>`, `ERROR` kayıtlarını `2>>` ile `LOG_FILE` dosyasına yazar. |
| 4 | Fonksiyonlar (en az 3) | `netdiag.sh`, `lib/*.sh` | Tüm dosyalar (toplam 63 fonksiyon) | `netdiag.sh` (3), `lib/core.sh` (9), `lib/network_checks.sh` (17), `lib/cron_manager.sh` (7), `lib/tui.sh` (13), `lib/gui.sh` (14). |
| 5 | Koşul ve döngüler (`if`, `case`, `for`, `while`) | `netdiag.sh`, `lib/core.sh`, `lib/network_checks.sh` | `case`: `netdiag.sh`: 100, `while`: `lib/core.sh`: 286, 385, `for`: `lib/network_checks.sh`: 534, 845 | Parametre ayrıştırma, dosya okuma, hedef tarama ve arayüz döngülerinde kullanılır. |
| 6 | Bash dizisi | `lib/core.sh`, `lib/network_checks.sh` | `lib/core.sh`: 32, 207; `lib/network_checks.sh`: 34, 40, 41 | `TARGETS_ARRAY`, `gerekli_komutlar`, `HEDEF_SONUCLARI`, `SAGLIK_SONUCLARI`, `TESPIT_EDILEN_SORUNLAR`. |
| 7 | Pipe zinciri (en az 3 komut) | `lib/network_checks.sh` | `lib/network_checks.sh`: 204–228 | `ss -tulnp \| grep -E \| awk \| sort` (4 komutlu pipe zinciri). |
| 8 | Düzenli ifade (`grep`, `awk`) | `lib/network_checks.sh`, `lib/core.sh` | `lib/network_checks.sh`: 60, 130, 205, 216, 353; `lib/core.sh`: 59, 108 | `grep -E` ile DNS ve port filtreleme, `awk` regexleri ile gateway, süreç adı ve ping RTT ayrıştırma. |
| 9 | Ayarlar (ayar dosyası) | `config/netdiag.conf`, `config/targets.conf`, `lib/core.sh` | `lib/core.sh`: 262–351 (`hedefleri_yukle`), 355–505 (`ayarlari_yukle`) | Eşik değerleri (`PING_COUNT`, `MAX_LATENCY_MS`) ve yollar `source`/`eval` kullanmadan güvenli okunur. |
| 10 | Hata kontrolü | `lib/core.sh`, `lib/network_checks.sh`, `lib/gui.sh`, `netdiag.sh` | `lib/core.sh`: 156–258; `lib/network_checks.sh`: 215, 246–257; `lib/gui.sh`: 30–42; `netdiag.sh`: 94–200 | Çıkış kodu (`hata_kontrol`), eksik bağımlılık (`bagimlilik_kontrol`), yetkisiz çalıştırma (`Yetki Gerekli` / yazma hatası), hatalı girdi ve parametre kontrolleri. |

---

## Kod Kalitesi ve Doğrulama

Tüm betikler Debian Bookworm (Pardus 23 tabanı, GNU Bash 5.2) üzerinde sözdizimi ve **ShellCheck** ile sıfır uyarı verecek şekilde doğrulanmıştır:

```bash
bash -n netdiag.sh lib/*.sh
shellcheck netdiag.sh lib/core.sh lib/network_checks.sh lib/cron_manager.sh lib/tui.sh lib/gui.sh
```
