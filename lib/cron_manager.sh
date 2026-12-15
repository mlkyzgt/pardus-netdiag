#!/usr/bin/env bash
# Dosya: lib/cron_manager.sh
# Görev: netdiag raporlama görevinin crontab'a güvenli biçimde eklenmesi,
#        kaldırılması ve mevcut zamanlama durumunun sorgulanması.
# Not  : CLI, TUI (whiptail) ve GUI (Zenity) katmanları tarafından ortak kullanılır.

# Kütüphanenin aynı oturumda birden fazla kez yüklenmesini engelle
if [[ -n "${NETDIAG_CRON_YUKLENDI:-}" ]]; then
    return 0
fi
NETDIAG_CRON_YUKLENDI=1

# Çekirdek kütüphane yüklü değilse mevcut konumdan yükle
if [[ -z "${NETDIAG_CORE_YUKLENDI:-}" ]]; then
    # shellcheck disable=SC1091
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/core.sh"
fi

# Kullanıcının diğer cron görevlerine dokunmamak için benzersiz satır etiketi
CRON_ETIKET="# netdiag-otomatik-rapor"
CRON_VARSAYILAN_IFADE="0 * * * *"

# Sistemde crontab komutunun kurulu olup olmadığını kontrol eder
cron_komutu_hazir_mi() {
    if ! command -v crontab >/dev/null 2>&1; then
        log_islem "ERROR" "crontab komutu bulunamadı. Pardus/Debian kurulumu: sudo apt update && sudo apt install -y cron"
        return 1
    fi
    return 0
}

# Verilen 5 alanlı cron ifadesinin sözdizimini güvenli biçimde doğrular
cron_ifadesi_gecerli_mi() {
    local ifade="${1:-}"
    local -a alanlar=()
    local alan

    if [[ -z "$ifade" ]]; then
        return 1
    fi

    # Komut enjeksiyonunu önlemek için yalnızca cron karakterlerine izin ver
    if [[ ! "$ifade" =~ ^[0-9*,/[[:space:]-]+$ ]]; then
        return 1
    fi

    read -r -a alanlar <<< "$ifade"
    if [[ "${#alanlar[@]}" -ne 5 ]]; then
        return 1
    fi

    for alan in "${alanlar[@]}"; do
        if [[ ! "$alan" =~ ^[0-9*,/-]+$ ]]; then
            return 1
        fi
    done

    return 0
}

# Kısa periyot adlarını (15dk, 30dk, saatlik, gunluk, haftalik) veya 5 alanlı ifadeyi çözümler
cron_ifadesini_cozumle() {
    local girdi
    girdi="$(bosluklari_temizle "${1:-}")"

    case "$girdi" in
        ""|saatlik)
            printf '%s' "$CRON_VARSAYILAN_IFADE"
            return 0
            ;;
        15dk)
            printf '%s' "*/15 * * * *"
            return 0
            ;;
        30dk)
            printf '%s' "*/30 * * * *"
            return 0
            ;;
        gunluk)
            printf '%s' "0 9 * * *"
            return 0
            ;;
        haftalik)
            printf '%s' "0 9 * * 1"
            return 0
            ;;
        *)
            if cron_ifadesi_gecerli_mi "$girdi"; then
                printf '%s' "$girdi"
                return 0
            fi
            return 1
            ;;
    esac
}

# Kullanıcının mevcut crontab içeriğini hata üretmeden okur
mevcut_crontab_al() {
    crontab -l 2>/dev/null || true
}

# netdiag --rapor komutunu kullanıcının crontab'ına ekler veya günceller
# Kullanım: cron_gorevi_ekle [15dk|30dk|saatlik|gunluk|haftalik|"5 alanlı cron ifadesi"]
cron_gorevi_ekle() {
    local girdi="${1:-saatlik}"
    local cron_ifadesi=""
    local mevcut_icerik=""
    local filtrelenmis_icerik=""
    local yeni_satir=""
    local yeni_icerik=""
    local betik_yolu="${BETIK_DIZINI}/netdiag.sh"
    local log_yolu="${LOG_FILE:-${BETIK_DIZINI}/logs/netdiag.log}"

    cron_komutu_hazir_mi || return 1

    if ! cron_ifadesi="$(cron_ifadesini_cozumle "$girdi")"; then
        log_islem "ERROR" "Geçersiz cron periyodu: '${girdi}'. Örnek: saatlik, 30dk, gunluk veya '0 * * * *'"
        return 1
    fi

    mevcut_icerik="$(mevcut_crontab_al)"
    if [[ -n "$mevcut_icerik" ]]; then
        filtrelenmis_icerik="$(printf '%s\n' "$mevcut_icerik" | grep -vF "$CRON_ETIKET" || true)"
    fi

    yeni_satir="${cron_ifadesi} \"${betik_yolu}\" --rapor >/dev/null 2>>\"${log_yolu}\" ${CRON_ETIKET}"

    if [[ -n "$filtrelenmis_icerik" ]]; then
        yeni_icerik="${filtrelenmis_icerik}"$'\n'"${yeni_satir}"
    else
        yeni_icerik="$yeni_satir"
    fi

    if ! printf '%s\n' "$yeni_icerik" | crontab - 2>/dev/null; then
        log_islem "ERROR" "Crontab kaydı güncellenemedi (yetki veya cron servisi hatası)."
        return 1
    fi

    printf 'Cron zamanlaması başarıyla kaydedildi.\n'
    printf 'Periyot : %s\n' "$cron_ifadesi"
    printf 'Görev   : %s\n' "$yeni_satir"
    log_islem "INFO" "Cron zamanlaması eklendi/güncellendi (${cron_ifadesi})."
    return 0
}

# Kullanıcının diğer cron kayıtlarına dokunmadan yalnızca netdiag görevini kaldırır
cron_gorevi_kaldir() {
    local mevcut_icerik=""
    local kalan_icerik=""

    cron_komutu_hazir_mi || return 1

    mevcut_icerik="$(mevcut_crontab_al)"

    if [[ -z "$mevcut_icerik" ]] || ! printf '%s\n' "$mevcut_icerik" | grep -qF "$CRON_ETIKET"; then
        printf 'Kaldırılacak kayıtlı bir netdiag cron görevi bulunamadı.\n'
        log_islem "INFO" "Kaldırılacak netdiag cron görevi bulunamadı."
        return 0
    fi

    kalan_icerik="$(printf '%s\n' "$mevcut_icerik" | grep -vF "$CRON_ETIKET" || true)"

    if [[ -n "$kalan_icerik" ]]; then
        if ! printf '%s\n' "$kalan_icerik" | crontab - 2>/dev/null; then
            log_islem "ERROR" "Crontab güncellenirken hata oluştu; görev kaldırılamadı."
            return 1
        fi
    else
        if ! printf '' | crontab - 2>/dev/null; then
            log_islem "ERROR" "Crontab temizlenirken hata oluştu; görev kaldırılamadı."
            return 1
        fi
    fi

    printf 'netdiag otomatik raporlama cron görevi başarıyla kaldırıldı.\n'
    log_islem "INFO" "netdiag cron zamanlaması kaldırıldı."
    return 0
}

# Sistemde tanımlı netdiag cron zamanlamasının durumunu gösterir
cron_durum_goster() {
    local mevcut_icerik=""
    local eslesen_satirlar=""

    cron_komutu_hazir_mi || return 1

    mevcut_icerik="$(mevcut_crontab_al)"
    if [[ -n "$mevcut_icerik" ]]; then
        eslesen_satirlar="$(printf '%s\n' "$mevcut_icerik" | grep -F "$CRON_ETIKET" || true)"
    fi

    printf '\nCRON ZAMANLAMA DURUMU\n'
    printf '%s\n' "------------------------------------------------------------"
    if [[ -n "$eslesen_satirlar" ]]; then
        printf 'Durum : AKTİF\n'
        printf 'Kayıt : %s\n' "$eslesen_satirlar"
    else
        printf 'Durum : PASİF\n'
        printf 'Bilgi : Tanımlı bir netdiag otomatik raporlama görevi yok.\n'
    fi
    printf '%s\n' "------------------------------------------------------------"
    return 0
}
