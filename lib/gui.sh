#!/usr/bin/env bash
# Dosya: lib/gui.sh
# Görev: Zenity tabanlı Grafik Kullanıcı Arayüzü (GUI).
# Not  : Tüm ağ analiz, sağlık değerlendirme, raporlama ve cron işlemleri
#        lib/core.sh, lib/network_checks.sh ve lib/cron_manager.sh üzerinden çağrılır.

# Kütüphanenin aynı oturumda birden fazla kez yüklenmesini engelle
if [[ -n "${NETDIAG_GUI_YUKLENDI:-}" ]]; then
    return 0
fi
NETDIAG_GUI_YUKLENDI=1

# Gerekli çekirdek kütüphaneler yüklü değilse mevcut konumdan yükle
if [[ -z "${NETDIAG_CORE_YUKLENDI:-}" ]]; then
    # shellcheck disable=SC1091
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/core.sh"
fi
if [[ -z "${NETDIAG_NETWORK_YUKLENDI:-}" ]]; then
    # shellcheck disable=SC1091
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/network_checks.sh"
fi
if [[ -z "${NETDIAG_CRON_YUKLENDI:-}" ]]; then
    # shellcheck disable=SC1091
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/cron_manager.sh"
fi

GUI_BASLIK="Pardus Ağ Tanılama ve İzleme Aracı (netdiag)"

# Sistemde zenity ve masaüstü oturumunun (DISPLAY/WAYLAND_DISPLAY) varlığını doğrular
gui_hazir_mi() {
    if ! command -v zenity >/dev/null 2>&1; then
        log_islem "ERROR" "zenity komutu bulunamadı. Pardus/Debian kurulumu: sudo apt update && sudo apt install -y zenity"
        return 1
    fi

    if [[ -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
        log_islem "ERROR" "Grafik oturumu (DISPLAY/WAYLAND_DISPLAY) bulunamadı. Terminal için --tui veya CLI parametrelerini kullanın."
        return 1
    fi

    return 0
}

# Metin dosyasını sabit genişlikli yazı tipiyle kaydırılabilir Zenity penceresinde gösterir
gui_dosya_goster() {
    local alt_baslik="$1"
    local dosya_yolu="$2"
    local genislik="${3:-960}"
    local yukseklik="${4:-580}"

    zenity --text-info \
        --title="${GUI_BASLIK} - ${alt_baslik}" \
        --filename="$dosya_yolu" \
        --font="Monospace 10" \
        --width="$genislik" \
        --height="$yukseklik" 2>/dev/null || true
}

# Kullanıcıya bilgilendirme penceresi gösterir
gui_bilgi_mesaji() {
    local alt_baslik="$1"
    local mesaj="$2"

    zenity --info \
        --no-markup \
        --title="${GUI_BASLIK} - ${alt_baslik}" \
        --text="$mesaj" \
        --width=460 2>/dev/null || true
}

# Kullanıcıya hata penceresi gösterir
gui_hata_mesaji() {
    local alt_baslik="$1"
    local mesaj="$2"

    zenity --error \
        --no-markup \
        --title="${GUI_BASLIK} - ${alt_baslik}" \
        --text="$mesaj" \
        --width=460 2>/dev/null || true
}

# Arka plandaki işlem tamamlanana kadar Zenity ilerleme çubuğu gösterir ve çıkış kodunu döndürür
# Not: Linux'ta tamamlanan alt süreç zombiye düştüğünde 'kill -0' 0 dönmeye devam ettiği için
#      tamamlanma kontrolü işaret dosyası (bitti_dosyasi) üzerinden yapılır.
gui_ilerleme_ile_bekle() {
    local islem_pid="$1"
    local bitti_dosyasi="$2"
    local alt_baslik="$3"
    local mesaj="$4"

    (
        while [[ ! -f "$bitti_dosyasi" ]]; do
            printf '# %s\n' "$mesaj"
            sleep 0.2
        done
        printf '100\n'
    ) | zenity --progress \
        --title="${GUI_BASLIK} - ${alt_baslik}" \
        --text="$mesaj" \
        --pulsate \
        --auto-close \
        --no-cancel \
        --width=460 2>/dev/null || true

    wait "$islem_pid"
    return $?
}

# 1. Yerel ağ bilgilerini toplar ve GUI penceresinde gösterir
gui_ag_bilgileri() {
    local gecici
    local bitti_dosyasi
    local islem_pid
    gecici="$(mktemp)"
    bitti_dosyasi="$(mktemp)"
    rm -f "$bitti_dosyasi"

    (
        cikis=0
        ag_bilgilerini_getir > "$gecici" 2>&1 || cikis=$?
        printf '%s' "$cikis" > "$bitti_dosyasi"
        exit "$cikis"
    ) &
    islem_pid=$!

    if ! gui_ilerleme_ile_bekle "$islem_pid" "$bitti_dosyasi" "Yerel Ağ Bilgileri" "Yerel ağ yapılandırması analiz ediliyor..."; then
        rm -f "$gecici" "$bitti_dosyasi"
        gui_hata_mesaji "Hata" "Yerel ağ bilgileri alınırken bir hata oluştu. Ayrıntılar için log dosyasını inceleyin."
        return 1
    fi

    rm -f "$bitti_dosyasi"
    gui_dosya_goster "Yerel Ağ Bilgileri" "$gecici" 760 420
    rm -f "$gecici"
    return 0
}

# 2. Hedef taraması ve ağ sağlığı değerlendirmesini çalıştırıp gösterir
gui_hedef_tara() {
    local gecici
    local bitti_dosyasi
    local islem_pid
    gecici="$(mktemp)"
    bitti_dosyasi="$(mktemp)"
    rm -f "$bitti_dosyasi"

    (
        cikis=0
        hedef_analiz_et > "$gecici" 2>&1 || cikis=$?
        if [[ "$cikis" -eq 0 ]]; then
            ag_sagligini_degerlendir >> "$gecici" 2>&1 || cikis=$?
        fi
        printf '%s' "$cikis" > "$bitti_dosyasi"
        exit "$cikis"
    ) &
    islem_pid=$!

    if ! gui_ilerleme_ile_bekle "$islem_pid" "$bitti_dosyasi" "Hedef Tarama" "Hedefler analiz ediliyor ve ağ sağlığı değerlendiriliyor..."; then
        rm -f "$gecici" "$bitti_dosyasi"
        gui_hata_mesaji "Hata" "Hedef analizi veya sağlık değerlendirmesi tamamlanamadı. Log dosyasını kontrol edin."
        return 1
    fi

    rm -f "$bitti_dosyasi"
    gui_dosya_goster "Hedef Analizi ve Ağ Sağlığı" "$gecici" 980 620
    rm -f "$gecici"
    return 0
}

# 3. Sistemde dinlenen TCP ve UDP portlarını listeler
gui_dinlenen_portlar() {
    local gecici
    local bitti_dosyasi
    local islem_pid
    gecici="$(mktemp)"
    bitti_dosyasi="$(mktemp)"
    rm -f "$bitti_dosyasi"

    (
        cikis=0
        dinlenen_portlari_listele > "$gecici" 2>&1 || cikis=$?
        printf '%s' "$cikis" > "$bitti_dosyasi"
        exit "$cikis"
    ) &
    islem_pid=$!

    if ! gui_ilerleme_ile_bekle "$islem_pid" "$bitti_dosyasi" "Dinlenen Portlar" "Dinlenen TCP ve UDP portları taranıyor..."; then
        rm -f "$gecici" "$bitti_dosyasi"
        gui_hata_mesaji "Hata" "Dinlenen portlar listelenemedi."
        return 1
    fi

    rm -f "$bitti_dosyasi"
    gui_dosya_goster "Dinlenen TCP ve UDP Portları" "$gecici" 720 480
    rm -f "$gecici"
    return 0
}

# 4. Tüm kontrolleri çalıştırır, rapor dosyası oluşturur ve içeriğini gösterir
gui_rapor_olustur() {
    local gecici
    local bitti_dosyasi
    local rapor_yolu_dosyasi
    local rapor_dosyasi=""
    local islem_pid

    gecici="$(mktemp)"
    bitti_dosyasi="$(mktemp)"
    rm -f "$bitti_dosyasi"
    rapor_yolu_dosyasi="$(mktemp)"

    (
        cikis=0
        ag_bilgilerini_getir > "$gecici" 2>&1 || cikis=$?
        if [[ "$cikis" -eq 0 ]]; then
            hedef_analiz_et >> "$gecici" 2>&1 || cikis=$?
        fi
        if [[ "$cikis" -eq 0 ]]; then
            ag_sagligini_degerlendir >> "$gecici" 2>&1 || cikis=$?
        fi
        if [[ "$cikis" -eq 0 ]]; then
            rapor_olustur >> "$gecici" 2>&1 || cikis=$?
        fi
        if [[ "$cikis" -eq 0 ]]; then
            printf '%s' "${SON_RAPOR_DOSYASI:-}" > "$rapor_yolu_dosyasi"
        fi
        printf '%s' "$cikis" > "$bitti_dosyasi"
        exit "$cikis"
    ) &
    islem_pid=$!

    if ! gui_ilerleme_ile_bekle "$islem_pid" "$bitti_dosyasi" "Rapor Oluşturma" "Ağ kontrolleri çalıştırılıyor ve rapor kaydediliyor..."; then
        rm -f "$gecici" "$bitti_dosyasi" "$rapor_yolu_dosyasi"
        gui_hata_mesaji "Hata" "Rapor oluşturulamadı. Bağımlılıkları ve reports/ yazma yetkisini kontrol edin."
        return 1
    fi

    rapor_dosyasi="$(cat "$rapor_yolu_dosyasi" 2>/dev/null || true)"
    rm -f "$gecici" "$bitti_dosyasi" "$rapor_yolu_dosyasi"

    if [[ -n "$rapor_dosyasi" && -r "$rapor_dosyasi" ]]; then
        SON_RAPOR_DOSYASI="$rapor_dosyasi"
        export SON_RAPOR_DOSYASI
        gui_bilgi_mesaji "Rapor Oluşturuldu" "Rapor başarıyla kaydedildi: ${rapor_dosyasi}"
        gui_dosya_goster "Oluşturulan Rapor" "$rapor_dosyasi" 980 640
    else
        gui_hata_mesaji "Hata" "Rapor dosyası okunamadı."
        return 1
    fi

    return 0
}

# Cron periyodu seçtirir ve cron_gorevi_ekle fonksiyonunu çağırır
gui_cron_ekle_akisi() {
    local secim=""
    local ozel_ifade=""
    local gecici

    if ! secim="$(
        zenity --list \
            --title="${GUI_BASLIK} - Cron Periyot Seçimi" \
            --text="Otomatik raporlama sıklığını seçin:" \
            --hide-column=1 \
            --print-column=1 \
            --column="Kod" \
            --column="Periyot" \
            --column="Cron İfadesi" \
            --width=560 \
            --height=340 \
            "15dk"     "Her 15 dakikada bir"  "*/15 * * * *" \
            "30dk"     "Her 30 dakikada bir"  "*/30 * * * *" \
            "saatlik"  "Her saat başı"        "0 * * * *" \
            "gunluk"   "Her gün saat 09:00"   "0 9 * * *" \
            "haftalik" "Her Pazartesi 09:00"  "0 9 * * 1" \
            "ozel"     "Özel ifade gir"       "5 alanlı cron" \
            2>/dev/null
    )"; then
        return 0
    fi

    [[ -z "$secim" ]] && return 0

    if [[ "$secim" == "ozel" ]]; then
        if ! ozel_ifade="$(
            zenity --entry \
                --title="${GUI_BASLIK} - Özel Cron İfadesi" \
                --text="5 alanlı cron ifadesi girin (örnek: */20 * * * *):" \
                --entry-text="0 * * * *" \
                --width=460 2>/dev/null
        )"; then
            return 0
        fi
        secim="$ozel_ifade"
    fi

    gecici="$(mktemp)"
    if cron_gorevi_ekle "$secim" > "$gecici" 2>&1; then
        gui_dosya_goster "Cron Zamanlaması Kaydedildi" "$gecici" 760 300
    else
        gui_hata_mesaji "Hata" "Cron zamanlaması eklenemedi. İfade geçersiz veya crontab yetkisi eksik olabilir."
    fi
    rm -f "$gecici"
    return 0
}

# 5. Cron zamanlama alt menüsü
gui_cron_menu() {
    local secim=""
    local gecici

    while true; do
        if ! secim="$(
            zenity --list \
                --title="${GUI_BASLIK} - Cron Yönetimi" \
                --text="Zamanlama işlemini seçin:" \
                --hide-column=1 \
                --print-column=1 \
                --column="Kod" \
                --column="İşlem" \
                --width=500 \
                --height=300 \
                "1" "Aktif Cron Durumunu Göster" \
                "2" "Otomatik Raporlama Ekle / Güncelle" \
                "3" "Otomatik Raporlamayı Kaldır" \
                "4" "Ana Menüye Dön" \
                2>/dev/null
        )"; then
            break
        fi

        case "$secim" in
            1)
                gecici="$(mktemp)"
                if cron_durum_goster > "$gecici" 2>&1; then
                    gui_dosya_goster "Cron Durumu" "$gecici" 760 280
                else
                    gui_hata_mesaji "Hata" "Cron durumu sorgulanamadı."
                fi
                rm -f "$gecici"
                ;;
            2)
                gui_cron_ekle_akisi
                ;;
            3)
                if zenity --question \
                    --no-markup \
                    --title="${GUI_BASLIK} - Onay" \
                    --text="Kayıtlı netdiag otomatik raporlama cron görevi kaldırılsın mı?" \
                    --width=460 2>/dev/null; then
                    gecici="$(mktemp)"
                    if cron_gorevi_kaldir > "$gecici" 2>&1; then
                        gui_dosya_goster "Cron Kaldırma" "$gecici" 680 260
                    else
                        gui_hata_mesaji "Hata" "Cron görevi kaldırılırken hata oluştu."
                    fi
                    rm -f "$gecici"
                fi
                ;;
            4|"")
                break
                ;;
        esac
    done

    return 0
}

# 6. Aktif yapılandırma ve hedef listesini gösterir
gui_ayarlari_goster() {
    local gecici
    local hedef
    gecici="$(mktemp)"

    {
        printf 'YAPILANDIRMA AYARLARI\n'
        printf '%s\n' "------------------------------------------------------------"
        printf 'Log Dosyası     : %s\n' "${LOG_FILE:-}"
        printf 'Rapor Dizini    : %s\n' "${REPORT_DIR:-}"
        printf 'Ping Sayısı     : %s\n' "${PING_COUNT:-}"
        printf 'Gecikme Eşiği   : %s ms\n' "${MAX_LATENCY_MS:-}"
        printf 'Hedef Dosyası   : %s\n' "${TARGETS_FILE:-}"
        printf '\nYÜKLÜ HEDEFLER (%s adet)\n' "${#TARGETS_ARRAY[@]}"
        printf '%s\n' "------------------------------------------------------------"
        if [[ "${#TARGETS_ARRAY[@]}" -gt 0 ]]; then
            for hedef in "${TARGETS_ARRAY[@]}"; do
                printf '  - %s\n' "$hedef"
            done
        fi
    } > "$gecici"

    gui_dosya_goster "Yapılandırma ve Hedefler" "$gecici" 760 440
    rm -f "$gecici"
    return 0
}

# 7. Son 50 log kaydını gösterir
gui_loglari_goster() {
    local gecici

    if [[ ! -r "${LOG_FILE:-}" ]]; then
        gui_bilgi_mesaji "Log Kayıtları" "Henüz okunabilir bir log dosyası bulunamadı: ${LOG_FILE:-tanımsız}"
        return 0
    fi

    gecici="$(mktemp)"
    tail -n 50 "$LOG_FILE" > "$gecici" 2>/dev/null || true
    gui_dosya_goster "Son Log Kayıtları" "$gecici" 880 520
    rm -f "$gecici"
    return 0
}

# GUI ana menü döngüsünü başlatır
gui_baslat() {
    local eski_sessiz="${NETDIAG_LOG_SESSIZ:-0}"
    local secim=""

    gui_hazir_mi || return 1

    NETDIAG_LOG_SESSIZ=1
    log_islem "INFO" "GUI (Zenity) oturumu başlatıldı."

    while true; do
        if ! secim="$(
            zenity --list \
                --title="$GUI_BASLIK" \
                --text="Gerçekleştirmek istediğiniz tanılama işlemini seçin:" \
                --hide-column=1 \
                --print-column=1 \
                --column="Kod" \
                --column="İşlem" \
                --column="Açıklama" \
                --width=720 \
                --height=420 \
                "1" "Yerel Ağ Bilgileri"        "Aktif arayüz, IPv4, ağ geçidi ve DNS sunucuları" \
                "2" "Hedef Tarama ve Ağ Sağlığı" "Hedef analizi ve ağ sağlığı değerlendirmesi" \
                "3" "Dinlenen Portlar"          "Sistemde dinlenen TCP/UDP portları ve programlar" \
                "4" "Tam Rapor Oluştur"         "Tüm kontrolleri çalıştır ve metin raporu kaydet" \
                "5" "Cron Zamanlama Yönetimi"   "Otomatik raporlama görevini ekle/sorgula/kaldır" \
                "6" "Yapılandırma ve Hedefler"  "Mevcut ayar ve hedef listesini görüntüle" \
                "7" "Son Log Kayıtları"         "İşlem ve hata kayıtlarının son 50 satırı" \
                "8" "Çıkış"                     "Uygulamadan çık" \
                2>/dev/null
        )"; then
            break
        fi

        case "$secim" in
            1) gui_ag_bilgileri ;;
            2) gui_hedef_tara ;;
            3) gui_dinlenen_portlar ;;
            4) gui_rapor_olustur ;;
            5) gui_cron_menu ;;
            6) gui_ayarlari_goster ;;
            7) gui_loglari_goster ;;
            8|"") break ;;
        esac
    done

    log_islem "INFO" "GUI (Zenity) oturumu sonlandırıldı."
    NETDIAG_LOG_SESSIZ="$eski_sessiz"
    return 0
}
