#!/usr/bin/env bash
# Dosya: lib/tui.sh
# Görev: whiptail tabanlı Terminal Kullanıcı Arayüzü (TUI).
# Not  : Tüm ağ analiz, sağlık değerlendirme, raporlama ve cron işlemleri
#        lib/core.sh, lib/network_checks.sh ve lib/cron_manager.sh üzerinden çağrılır.

# Kütüphanenin aynı oturumda birden fazla kez yüklenmesini engelle
if [[ -n "${NETDIAG_TUI_YUKLENDI:-}" ]]; then
    return 0
fi
NETDIAG_TUI_YUKLENDI=1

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

TUI_BASLIK="Pardus Ağ Tanılama ve İzleme Aracı (netdiag - TUI)"

# Sistemde whiptail aracının kurulu olup olmadığını kontrol eder
tui_hazir_mi() {
    if ! command -v whiptail >/dev/null 2>&1; then
        log_islem "ERROR" "whiptail komutu bulunamadı. Pardus/Debian kurulumu: sudo apt update && sudo apt install -y whiptail"
        return 1
    fi
    return 0
}

# Terminal boyutuna uyumlu pencere yüksekliği ve genişliği hesaplar
tui_boyut_al() {
    local satir_sayisi=24
    local sutun_sayisi=80
    local yukseklik
    local genislik

    if command -v tput >/dev/null 2>&1; then
        satir_sayisi="$(tput lines 2>/dev/null || printf '24')"
        sutun_sayisi="$(tput cols 2>/dev/null || printf '80')"
    fi

    if [[ ! "$satir_sayisi" =~ ^[0-9]+$ || "$satir_sayisi" -lt 16 ]]; then
        satir_sayisi=24
    fi
    if [[ ! "$sutun_sayisi" =~ ^[0-9]+$ || "$sutun_sayisi" -lt 60 ]]; then
        sutun_sayisi=80
    fi

    yukseklik=$((satir_sayisi - 4))
    genislik=$((sutun_sayisi - 4))
    if [[ "$yukseklik" -gt 28 ]]; then
        yukseklik=28
    fi
    if [[ "$genislik" -gt 116 ]]; then
        genislik=116
    fi

    printf '%s %s' "$yukseklik" "$genislik"
}

# Verilen dosya içeriğini kaydırılabilir whiptail textbox penceresinde gösterir
tui_dosya_goster() {
    local alt_baslik="$1"
    local dosya_yolu="$2"
    local yukseklik
    local genislik

    read -r yukseklik genislik <<< "$(tui_boyut_al)"
    whiptail --title "${TUI_BASLIK} - ${alt_baslik}" \
        --scrolltext --textbox "$dosya_yolu" "$yukseklik" "$genislik"
}

# Kullanıcıya bilgilendirme mesajı gösterir
tui_mesaj_goster() {
    local alt_baslik="$1"
    local mesaj="$2"

    whiptail --title "${TUI_BASLIK} - ${alt_baslik}" --msgbox "$mesaj" 12 72
}

# Uzun süren işlem sırasında bilgi ekranı gösterir
tui_bilgi_goster() {
    local alt_baslik="$1"
    local mesaj="$2"

    whiptail --title "${TUI_BASLIK} - ${alt_baslik}" --infobox "$mesaj" 8 64
}

# 1. Yerel ağ bilgilerini toplar ve TUI penceresinde gösterir
tui_ag_bilgileri() {
    local gecici
    gecici="$(mktemp)"

    tui_bilgi_goster "Yerel Ağ Bilgileri" "Yerel ağ yapılandırması analiz ediliyor, lütfen bekleyin..."
    if ! ag_bilgilerini_getir > "$gecici" 2>&1; then
        rm -f "$gecici"
        tui_mesaj_goster "Hata" "Yerel ağ bilgileri alınırken bir hata oluştu. Ayrıntılar için log dosyasını inceleyin."
        return 1
    fi

    tui_dosya_goster "Yerel Ağ Bilgileri" "$gecici"
    rm -f "$gecici"
    return 0
}

# 2. Hedef taraması ve ağ sağlığı değerlendirmesini çalıştırıp gösterir
tui_hedef_tara() {
    local gecici
    gecici="$(mktemp)"

    tui_bilgi_goster "Hedef Tarama" "Hedef listesi analiz ediliyor ve ağ sağlığı değerlendiriliyor..."
    if ! hedef_analiz_et > "$gecici" 2>&1; then
        rm -f "$gecici"
        tui_mesaj_goster "Hata" "Hedef analizi gerçekleştirilemedi. Hedef dosyasını ve bağlantıyı kontrol edin."
        return 1
    fi

    if ! ag_sagligini_degerlendir >> "$gecici" 2>&1; then
        rm -f "$gecici"
        tui_mesaj_goster "Hata" "Ağ sağlığı değerlendirilemedi."
        return 1
    fi

    tui_dosya_goster "Hedef Analizi ve Ağ Sağlığı" "$gecici"
    rm -f "$gecici"
    return 0
}

# 3. Sistemde dinlenen TCP ve UDP portlarını listeler
tui_dinlenen_portlar() {
    local gecici
    gecici="$(mktemp)"

    tui_bilgi_goster "Dinlenen Portlar" "Dinlenen TCP ve UDP portları taranıyor..."
    if ! dinlenen_portlari_listele > "$gecici" 2>&1; then
        rm -f "$gecici"
        tui_mesaj_goster "Hata" "Dinlenen portlar listelenemedi."
        return 1
    fi

    tui_dosya_goster "Dinlenen Portlar" "$gecici"
    rm -f "$gecici"
    return 0
}

# 4. Tüm kontrolleri çalıştırır, rapor dosyası oluşturur ve içeriğini gösterir
tui_rapor_olustur() {
    local gecici
    gecici="$(mktemp)"

    tui_bilgi_goster "Rapor Oluşturma" "Ağ kontrolleri çalıştırılıyor ve rapor dosyası hazırlanıyor..."

    if ! ag_bilgilerini_getir > "$gecici" 2>&1; then
        rm -f "$gecici"
        tui_mesaj_goster "Hata" "Yerel ağ bilgileri alınamadığı için rapor oluşturulamadı."
        return 1
    fi

    if ! hedef_analiz_et >> "$gecici" 2>&1; then
        rm -f "$gecici"
        tui_mesaj_goster "Hata" "Hedef analizi başarısız olduğu için rapor oluşturulamadı."
        return 1
    fi

    if ! ag_sagligini_degerlendir >> "$gecici" 2>&1; then
        rm -f "$gecici"
        tui_mesaj_goster "Hata" "Ağ sağlığı değerlendirilemedi."
        return 1
    fi

    if ! rapor_olustur >> "$gecici" 2>&1; then
        rm -f "$gecici"
        tui_mesaj_goster "Hata" "Rapor dosyası kaydedilemedi. Yazma yetkilerini kontrol edin."
        return 1
    fi

    rm -f "$gecici"
    tui_mesaj_goster "Rapor Oluşturuldu" "Rapor başarıyla kaydedildi:\n\n${SON_RAPOR_DOSYASI}"

    if [[ -r "${SON_RAPOR_DOSYASI:-}" ]]; then
        tui_dosya_goster "Oluşturulan Rapor" "$SON_RAPOR_DOSYASI"
    fi
    return 0
}

# Cron periyodu seçtirir ve cron_gorevi_ekle fonksiyonunu çağırır
tui_cron_ekle_akisi() {
    local secim=""
    local ozel_ifade=""
    local gecici

    if ! secim="$(
        whiptail --title "${TUI_BASLIK} - Cron Periyot Seçimi" \
            --menu "Otomatik raporlama sıklığını seçin:" 16 68 6 \
            "15dk"     "Her 15 dakikada bir (*/15 * * * *)" \
            "30dk"     "Her 30 dakikada bir (*/30 * * * *)" \
            "saatlik"  "Her saat başı (0 * * * *)" \
            "gunluk"   "Her gün saat 09:00 (0 9 * * *)" \
            "haftalik" "Her Pazartesi 09:00 (0 9 * * 1)" \
            "ozel"     "Özel 5 alanlı cron ifadesi gir" \
            3>&1 1>&2 2>&3
    )"; then
        return 0
    fi

    if [[ "$secim" == "ozel" ]]; then
        if ! ozel_ifade="$(
            whiptail --title "${TUI_BASLIK} - Özel Cron İfadesi" \
                --inputbox "5 alanlı cron ifadesi girin (örnek: */20 * * * *):" \
                10 68 "0 * * * *" 3>&1 1>&2 2>&3
        )"; then
            return 0
        fi
        secim="$ozel_ifade"
    fi

    gecici="$(mktemp)"
    if cron_gorevi_ekle "$secim" > "$gecici" 2>&1; then
        tui_dosya_goster "Cron Zamanlaması Kaydedildi" "$gecici"
    else
        tui_mesaj_goster "Hata" "Cron zamanlaması eklenemedi.\nGirilen ifade geçersiz olabilir veya crontab yetkisi eksik olabilir."
    fi
    rm -f "$gecici"
    return 0
}

# 5. Cron zamanlama alt menüsü
tui_cron_menu() {
    local secim=""
    local gecici

    while true; do
        if ! secim="$(
            whiptail --title "${TUI_BASLIK} - Cron Yönetimi" \
                --menu "Zamanlama işlemini seçin:" 15 66 4 \
                "1" "Aktif Cron Durumunu Göster" \
                "2" "Otomatik Raporlama Ekle / Güncelle" \
                "3" "Otomatik Raporlamayı Kaldır" \
                "4" "Ana Menüye Dön" \
                3>&1 1>&2 2>&3
        )"; then
            break
        fi

        case "$secim" in
            1)
                gecici="$(mktemp)"
                if cron_durum_goster > "$gecici" 2>&1; then
                    tui_dosya_goster "Cron Durumu" "$gecici"
                else
                    tui_mesaj_goster "Hata" "Cron durumu sorgulanamadı."
                fi
                rm -f "$gecici"
                ;;
            2)
                tui_cron_ekle_akisi
                ;;
            3)
                if whiptail --title "${TUI_BASLIK} - Onay" \
                    --yesno "Kayıtlı netdiag otomatik raporlama cron görevi kaldırılsın mı?" 10 66; then
                    gecici="$(mktemp)"
                    if cron_gorevi_kaldir > "$gecici" 2>&1; then
                        tui_dosya_goster "Cron Kaldırma" "$gecici"
                    else
                        tui_mesaj_goster "Hata" "Cron görevi kaldırılırken hata oluştu."
                    fi
                    rm -f "$gecici"
                fi
                ;;
            4)
                break
                ;;
        esac
    done

    return 0
}

# 6. Son 50 log kaydını TUI penceresinde gösterir
tui_loglari_goster() {
    local gecici

    if [[ ! -r "${LOG_FILE:-}" ]]; then
        tui_mesaj_goster "Log Kayıtları" "Henüz okunabilir bir log dosyası bulunamadı:\n${LOG_FILE:-tanımsız}"
        return 0
    fi

    gecici="$(mktemp)"
    tail -n 50 "$LOG_FILE" > "$gecici" 2>/dev/null || true
    tui_dosya_goster "Son Log Kayıtları" "$gecici"
    rm -f "$gecici"
    return 0
}

# TUI ana menü döngüsünü başlatır
tui_baslat() {
    local eski_sessiz="${NETDIAG_LOG_SESSIZ:-0}"
    local secim=""

    tui_hazir_mi || return 1

    NETDIAG_LOG_SESSIZ=1
    log_islem "INFO" "TUI (whiptail) oturumu başlatıldı."

    while true; do
        if ! secim="$(
            whiptail --title "$TUI_BASLIK" \
                --menu "Yapmak istediğiniz işlemi seçin:" 18 72 7 \
                "1" "Yerel Ağ Bilgilerini Göster" \
                "2" "Hedefleri Tara ve Ağ Sağlığını Değerlendir" \
                "3" "Dinlenen TCP/UDP Portlarını Listele" \
                "4" "Tam Rapor Oluştur ve Görüntüle" \
                "5" "Cron Zamanlama Yönetimi" \
                "6" "Son Log Kayıtlarını Görüntüle" \
                "7" "Çıkış" \
                3>&1 1>&2 2>&3
        )"; then
            break
        fi

        case "$secim" in
            1) tui_ag_bilgileri ;;
            2) tui_hedef_tara ;;
            3) tui_dinlenen_portlar ;;
            4) tui_rapor_olustur ;;
            5) tui_cron_menu ;;
            6) tui_loglari_goster ;;
            7) break ;;
        esac
    done

    log_islem "INFO" "TUI (whiptail) oturumu sonlandırıldı."
    NETDIAG_LOG_SESSIZ="$eski_sessiz"
    return 0
}
