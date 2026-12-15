#!/usr/bin/env bash
# Dosya: lib/core.sh
# Görev: Loglama, güvenli ayar/hedef okuma, bağımlılık ve hata kontrolü.
# Not  : Bu kütüphane CLI, TUI, GUI ve cron katmanları tarafından ortak
#        kullanılmak üzere tasarlanmıştır; fonksiyonlar doğrudan exit yerine
#        uygun dönüş kodları üretir.

# Kütüphanenin aynı oturumda birden fazla kez yüklenmesini engelle
if [[ -n "${NETDIAG_CORE_YUKLENDI:-}" ]]; then
    return 0
fi
NETDIAG_CORE_YUKLENDI=1

# Betik kök dizini dışarıdan verilmediyse bu dosyanın konumuna göre belirle
if [[ -z "${BETIK_DIZINI:-}" ]]; then
    BETIK_DIZINI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    export BETIK_DIZINI
fi

# Varsayılan küresel yapılandırma değişkenleri
LOG_FILE="${LOG_FILE:-${BETIK_DIZINI}/logs/netdiag.log}"
REPORT_DIR="${REPORT_DIR:-${BETIK_DIZINI}/reports}"
PING_COUNT="${PING_COUNT:-3}"
MAX_LATENCY_MS="${MAX_LATENCY_MS:-150}"
TARGETS_FILE="${TARGETS_FILE:-${BETIK_DIZINI}/config/targets.conf}"
export LOG_FILE REPORT_DIR PING_COUNT MAX_LATENCY_MS TARGETS_FILE

# İleride TUI/GUI entegrasyonunda terminal çıktısını susturmak için isteğe bağlı bayrak
NETDIAG_LOG_SESSIZ="${NETDIAG_LOG_SESSIZ:-0}"

# Yüklenen hedeflerin tutulacağı küresel dizi (Etiket|Adres|Port|KritikMi)
TARGETS_ARRAY=()

# Metnin başındaki ve sonundaki boşluklar ile CR (\r) karakterini temizler
bosluklari_temizle() {
    local metin="$1"
    metin="${metin//$'\r'/}"
    metin="${metin#"${metin%%[![:space:]]*}"}"
    metin="${metin%"${metin##*[![:space:]]}"}"
    printf '%s' "$metin"
}

# Göreli dosya yollarını BETIK_DIZINI temel alarak tam yola dönüştürür
yol_cozumle() {
    local yol="$1"
    if [[ "$yol" == /* ]]; then
        printf '%s' "$yol"
    else
        printf '%s/%s' "$BETIK_DIZINI" "$yol"
    fi
}

# Verilen değerin geçerli bir IPv4 adresi olup olmadığını kontrol eder
ipv4_gecerli_mi() {
    local adres="$1"
    local -a oktetler
    local oktet

    if [[ ! "$adres" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        return 1
    fi

    IFS='.' read -r -a oktetler <<< "$adres"
    if [[ "${#oktetler[@]}" -ne 4 ]]; then
        return 1
    fi

    for oktet in "${oktetler[@]}"; do
        # Tek başına 0 dışındaki baştan sıfırlı değerleri reddet
        if [[ "$oktet" =~ ^0[0-9]+$ ]]; then
            return 1
        fi
        if (( oktet < 0 || oktet > 255 )); then
            return 1
        fi
    done

    return 0
}

# Verilen değerin geçerli bir alan adı (veya localhost) olup olmadığını kontrol eder
alan_adi_gecerli_mi() {
    local alan_adi="$1"
    local -a etiketler
    local etiket
    local son_etiket

    # Toplam uzunluk kontrolü (RFC 1035: en fazla 253 karakter)
    if [[ -z "$alan_adi" || "${#alan_adi}" -gt 253 ]]; then
        return 1
    fi

    if [[ "$alan_adi" == "localhost" ]]; then
        return 0
    fi

    # En az bir nokta içermeli ve nokta ile başlayıp bitmemeli
    if [[ "$alan_adi" != *.* || "$alan_adi" == .* || "$alan_adi" == *. ]]; then
        return 1
    fi

    IFS='.' read -r -a etiketler <<< "$alan_adi"
    for etiket in "${etiketler[@]}"; do
        if [[ -z "$etiket" || "${#etiket}" -gt 63 ]]; then
            return 1
        fi
        if [[ ! "$etiket" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]]; then
            return 1
        fi
    done

    # Geçersiz IP adreslerinin (ör. 999.999.999.999) alan adı sayılmasını engelle
    son_etiket="${etiketler[${#etiketler[@]}-1]}"
    if [[ "$son_etiket" =~ ^[0-9]+$ ]]; then
        return 1
    fi

    return 0
}

# İşlem ve hata kayıtlarını tarih-saat damgasıyla terminale ve log dosyasına yazar
# Kullanım: log_islem <INFO|ERROR> <mesaj>
log_islem() {
    local seviye="${1:-INFO}"
    local mesaj="${2:-}"
    local zaman_damgasi
    local kayit
    local log_dosyasi
    local log_dizini

    case "$seviye" in
        INFO|ERROR)
            ;;
        *)
            seviye="INFO"
            ;;
    esac

    zaman_damgasi="$(date '+%Y-%m-%d %H:%M:%S')"
    kayit="[${zaman_damgasi}] [${seviye}] ${mesaj}"

    # Terminal çıktısı (ERROR stderr'e, INFO stdout'a yazılır)
    if [[ "${NETDIAG_LOG_SESSIZ:-0}" -eq 0 ]]; then
        if [[ "$seviye" == "ERROR" ]]; then
            printf '%s\n' "$kayit" >&2
        else
            printf '%s\n' "$kayit"
        fi
    fi

    log_dosyasi="${LOG_FILE:-${BETIK_DIZINI}/logs/netdiag.log}"
    log_dizini="$(dirname "$log_dosyasi")"

    # Log dizini yoksa oluştur, yetki hatası olursa programı çökertmeden bildir
    if [[ ! -d "$log_dizini" ]]; then
        if ! mkdir -p "$log_dizini" 2>/dev/null; then
            printf '[%s] [ERROR] Log dizini oluşturulamadı (yetki hatası): %s\n' \
                "$zaman_damgasi" "$log_dizini" >&2
            return 1
        fi
    fi

    # Log dosyasına yazma kontrolü (INFO için '>>', ERROR için '2>>' yönlendirmesi)
    if [[ "$seviye" == "ERROR" ]]; then
        if ! { { printf '%s\n' "$kayit" >&2; } 2>> "$log_dosyasi"; } 2>/dev/null; then
            printf '[%s] [ERROR] Log dosyasına yazılamadı (yetki hatası): %s\n' \
                "$zaman_damgasi" "$log_dosyasi" >&2
            return 1
        fi
    else
        if ! { printf '%s\n' "$kayit" >> "$log_dosyasi"; } 2>/dev/null; then
            printf '[%s] [ERROR] Log dosyasına yazılamadı (yetki hatası): %s\n' \
                "$zaman_damgasi" "$log_dosyasi" >&2
            return 1
        fi
    fi

    return 0
}

# Komut ve fonksiyonların çıkış kodlarını merkezi olarak değerlendirir ve loglar
# Kullanım: hata_kontrol <cikis_kodu> <hata_mesaji> [basari_mesaji]
hata_kontrol() {
    local cikis_kodu="${1:-1}"
    local hata_mesaji="${2:-Bilinmeyen bir hata oluştu.}"
    local basari_mesaji="${3:-}"

    if [[ ! "$cikis_kodu" =~ ^[0-9]+$ ]]; then
        log_islem "ERROR" "Geçersiz çıkış kodu bildirildi: ${cikis_kodu} (${hata_mesaji})"
        return 1
    fi

    if [[ "$cikis_kodu" -ne 0 ]]; then
        log_islem "ERROR" "${hata_mesaji} (Çıkış kodu: ${cikis_kodu})"
        return "$cikis_kodu"
    fi

    if [[ -n "$basari_mesaji" ]]; then
        log_islem "INFO" "$basari_mesaji"
    fi

    return 0
}

# Sistemde gerekli komutların varlığını denetler; eksiklerde Pardus paketini bildirir
bagimlilik_kontrol() {
    local -a gerekli_komutlar=("ip" "ping" "dig" "nc" "ss" "awk" "grep" "sed" "sort")
    local -a eksik_komutlar=()
    local -a eksik_paketler=()
    local komut
    local paket
    local mevcut_paket
    local paket_ekli
    local eksik_metni=""

    for komut in "${gerekli_komutlar[@]}"; do
        if ! command -v "$komut" >/dev/null 2>&1; then
            case "$komut" in
                ip|ss)  paket="iproute2" ;;
                ping)   paket="iputils-ping" ;;
                dig)    paket="dnsutils" ;;
                nc)     paket="netcat-openbsd" ;;
                awk)    paket="gawk" ;;
                grep)   paket="grep" ;;
                sed)    paket="sed" ;;
                sort)   paket="coreutils" ;;
                *)      paket="$komut" ;;
            esac

            eksik_komutlar+=("${komut} (paket: ${paket})")

            # Önerilecek kurulum komutunda aynı paketi tekrar etme
            paket_ekli=0
            if [[ "${#eksik_paketler[@]}" -gt 0 ]]; then
                for mevcut_paket in "${eksik_paketler[@]}"; do
                    if [[ "$mevcut_paket" == "$paket" ]]; then
                        paket_ekli=1
                        break
                    fi
                done
            fi
            if [[ "$paket_ekli" -eq 0 ]]; then
                eksik_paketler+=("$paket")
            fi
        fi
    done

    if [[ "${#eksik_komutlar[@]}" -gt 0 ]]; then
        eksik_metni="$(printf '%s, ' "${eksik_komutlar[@]}")"
        eksik_metni="${eksik_metni%, }"
        log_islem "ERROR" "Eksik sistem bağımlılıkları tespit edildi: ${eksik_metni}"
        log_islem "ERROR" "Pardus/Debian kurulum komutu: sudo apt update && sudo apt install -y ${eksik_paketler[*]}"
        return 1
    fi

    log_islem "INFO" "Tüm sistem bağımlılıkları doğrulandı."
    return 0
}

# targets.conf dosyasını doğrulayarak okuyup TARGETS_ARRAY dizisine aktarır
# Kullanım: hedefleri_yukle [hedef_dosyasi]
hedefleri_yukle() {
    local hedef_dosyasi="${1:-${TARGETS_FILE}}"
    local satir
    local temiz_satir
    local satir_no=0
    local ayiraclar
    local etiket
    local adres
    local port
    local kritik_mi
    local hatali_satir_sayisi=0

    TARGETS_ARRAY=()

    if [[ ! -f "$hedef_dosyasi" ]]; then
        log_islem "ERROR" "Hedef dosyası bulunamadı: ${hedef_dosyasi}"
        return 1
    fi

    if [[ ! -r "$hedef_dosyasi" ]]; then
        log_islem "ERROR" "Hedef dosyası okunamıyor (yetki hatası): ${hedef_dosyasi}"
        return 1
    fi

    while IFS= read -r satir || [[ -n "$satir" ]]; do
        satir_no=$((satir_no + 1))
        temiz_satir="$(bosluklari_temizle "$satir")"

        # Boş satırları ve yorum satırlarını atla
        if [[ -z "$temiz_satir" || "$temiz_satir" == \#* ]]; then
            continue
        fi

        # Tam olarak 4 alan (3 adet '|' ayırıcısı) olmalı
        ayiraclar="${temiz_satir//[^|]/}"
        if [[ "$ayiraclar" != "|||" ]]; then
            log_islem "ERROR" "Hedef satırı hatalı formatta (Satır ${satir_no}): Etiket|Adres|Port|KritikMi bekleniyor."
            hatali_satir_sayisi=$((hatali_satir_sayisi + 1))
            continue
        fi

        IFS='|' read -r etiket adres port kritik_mi <<< "$temiz_satir"
        etiket="$(bosluklari_temizle "$etiket")"
        adres="$(bosluklari_temizle "$adres")"
        port="$(bosluklari_temizle "$port")"
        kritik_mi="$(bosluklari_temizle "$kritik_mi")"

        # Etiket kontrolü: boş olamaz ve boşluk içeremez
        if [[ -z "$etiket" || "$etiket" =~ [[:space:]] ]]; then
            log_islem "ERROR" "Geçersiz hedef etiketi (Satır ${satir_no}): '${etiket}'"
            hatali_satir_sayisi=$((hatali_satir_sayisi + 1))
            continue
        fi

        # Adres kontrolü: GATEWAY, geçerli IPv4 veya geçerli alan adı olmalı
        if [[ "$adres" != "GATEWAY" ]] && ! ipv4_gecerli_mi "$adres" && ! alan_adi_gecerli_mi "$adres"; then
            log_islem "ERROR" "Geçersiz hedef adresi (Satır ${satir_no}): '${adres}'"
            hatali_satir_sayisi=$((hatali_satir_sayisi + 1))
            continue
        fi

        # Port kontrolü: 0 veya 1-65535 aralığında tam sayı olmalı
        if [[ ! "$port" =~ ^(0|[1-9][0-9]*)$ ]] || (( port < 0 || port > 65535 )); then
            log_islem "ERROR" "Geçersiz port değeri (Satır ${satir_no}): '${port}' (0-65535 aralığında olmalı)"
            hatali_satir_sayisi=$((hatali_satir_sayisi + 1))
            continue
        fi

        # KritikMi kontrolü: yalnızca EVET veya HAYIR kabul edilir
        if [[ "$kritik_mi" != "EVET" && "$kritik_mi" != "HAYIR" ]]; then
            log_islem "ERROR" "Geçersiz KritikMi değeri (Satır ${satir_no}): '${kritik_mi}' (EVET veya HAYIR olmalı)"
            hatali_satir_sayisi=$((hatali_satir_sayisi + 1))
            continue
        fi

        TARGETS_ARRAY+=("${etiket}|${adres}|${port}|${kritik_mi}")
    done < "$hedef_dosyasi"

    if [[ "$hatali_satir_sayisi" -gt 0 ]]; then
        log_islem "ERROR" "Hedef dosyasında ${hatali_satir_sayisi} hatalı satır bulundu: ${hedef_dosyasi}"
        return 1
    fi

    if [[ "${#TARGETS_ARRAY[@]}" -eq 0 ]]; then
        log_islem "ERROR" "Hedef listesi boş, kontrol edilecek hedef bulunamadı: ${hedef_dosyasi}"
        return 1
    fi

    return 0
}

# netdiag.conf dosyasını source/eval kullanmadan güvenli biçimde okur ve hedefleri yükler
# Kullanım: ayarlari_yukle [ayar_dosyasi]
ayarlari_yukle() {
    local ayar_dosyasi="${1:-${BETIK_DIZINI}/config/netdiag.conf}"
    local satir
    local temiz_satir
    local satir_no=0
    local anahtar
    local deger
    local hata_sayisi=0

    local yeni_log_file=""
    local yeni_report_dir=""
    local yeni_ping_count=""
    local yeni_max_latency_ms=""
    local yeni_targets_file=""
    local goruldu_log_file=0
    local goruldu_report_dir=0
    local goruldu_ping_count=0
    local goruldu_max_latency_ms=0
    local goruldu_targets_file=0

    if [[ ! -f "$ayar_dosyasi" ]]; then
        log_islem "ERROR" "Yapılandırma dosyası bulunamadı: ${ayar_dosyasi}"
        return 1
    fi

    if [[ ! -r "$ayar_dosyasi" ]]; then
        log_islem "ERROR" "Yapılandırma dosyası okunamıyor (yetki hatası): ${ayar_dosyasi}"
        return 1
    fi

    while IFS= read -r satir || [[ -n "$satir" ]]; do
        satir_no=$((satir_no + 1))
        temiz_satir="$(bosluklari_temizle "$satir")"

        # Boş satırları ve yorum satırlarını atla
        if [[ -z "$temiz_satir" || "$temiz_satir" == \#* ]]; then
            continue
        fi

        # Satır anahtar=deger biçiminde olmalı
        if [[ "$temiz_satir" != *"="* ]]; then
            log_islem "ERROR" "Yapılandırma satırı hatalı (Satır ${satir_no}): '=' ayırıcısı eksik."
            hata_sayisi=$((hata_sayisi + 1))
            continue
        fi

        anahtar="$(bosluklari_temizle "${temiz_satir%%=*}")"
        deger="$(bosluklari_temizle "${temiz_satir#*=}")"

        # Çift veya tek tırnakla sarılı değerleri güvenli biçimde aç
        if [[ "$deger" == \"*\" && "${#deger}" -ge 2 ]]; then
            deger="${deger#\"}"
            deger="${deger%\"}"
        elif [[ "$deger" == \'*\' && "${#deger}" -ge 2 ]]; then
            deger="${deger#\'}"
            deger="${deger%\'}"
        elif [[ "$deger" == \"* || "$deger" == *\" || "$deger" == \'* || "$deger" == *\' ]]; then
            log_islem "ERROR" "Yapılandırma değerinde eşleşmeyen tırnak (Satır ${satir_no}): ${anahtar}"
            hata_sayisi=$((hata_sayisi + 1))
            continue
        fi

        case "$anahtar" in
            LOG_FILE)
                goruldu_log_file=1
                if [[ -z "$deger" ]]; then
                    log_islem "ERROR" "LOG_FILE boş olamaz (Satır ${satir_no})."
                    hata_sayisi=$((hata_sayisi + 1))
                else
                    yeni_log_file="$deger"
                fi
                ;;
            REPORT_DIR)
                goruldu_report_dir=1
                if [[ -z "$deger" ]]; then
                    log_islem "ERROR" "REPORT_DIR boş olamaz (Satır ${satir_no})."
                    hata_sayisi=$((hata_sayisi + 1))
                else
                    yeni_report_dir="$deger"
                fi
                ;;
            PING_COUNT)
                goruldu_ping_count=1
                if [[ ! "$deger" =~ ^[1-9][0-9]*$ ]]; then
                    log_islem "ERROR" "PING_COUNT pozitif tam sayı olmalıdır (Satır ${satir_no}): '${deger}'"
                    hata_sayisi=$((hata_sayisi + 1))
                else
                    yeni_ping_count="$deger"
                fi
                ;;
            MAX_LATENCY_MS)
                goruldu_max_latency_ms=1
                if [[ ! "$deger" =~ ^[1-9][0-9]*$ ]]; then
                    log_islem "ERROR" "MAX_LATENCY_MS pozitif tam sayı olmalıdır (Satır ${satir_no}): '${deger}'"
                    hata_sayisi=$((hata_sayisi + 1))
                else
                    yeni_max_latency_ms="$deger"
                fi
                ;;
            TARGETS_FILE)
                goruldu_targets_file=1
                if [[ -z "$deger" ]]; then
                    log_islem "ERROR" "TARGETS_FILE boş olamaz (Satır ${satir_no})."
                    hata_sayisi=$((hata_sayisi + 1))
                else
                    yeni_targets_file="$deger"
                fi
                ;;
            *)
                log_islem "ERROR" "Tanımsız yapılandırma anahtarı (Satır ${satir_no}): '${anahtar}'"
                hata_sayisi=$((hata_sayisi + 1))
                ;;
        esac
    done < "$ayar_dosyasi"

    # Zorunlu ayarların dosyada tanımlı olduğunu doğrula
    if [[ "$goruldu_log_file" -eq 0 ]]; then
        log_islem "ERROR" "Yapılandırma dosyasında LOG_FILE ayarı eksik."
        hata_sayisi=$((hata_sayisi + 1))
    fi
    if [[ "$goruldu_report_dir" -eq 0 ]]; then
        log_islem "ERROR" "Yapılandırma dosyasında REPORT_DIR ayarı eksik."
        hata_sayisi=$((hata_sayisi + 1))
    fi
    if [[ "$goruldu_ping_count" -eq 0 ]]; then
        log_islem "ERROR" "Yapılandırma dosyasında PING_COUNT ayarı eksik."
        hata_sayisi=$((hata_sayisi + 1))
    fi
    if [[ "$goruldu_max_latency_ms" -eq 0 ]]; then
        log_islem "ERROR" "Yapılandırma dosyasında MAX_LATENCY_MS ayarı eksik."
        hata_sayisi=$((hata_sayisi + 1))
    fi
    if [[ "$goruldu_targets_file" -eq 0 ]]; then
        log_islem "ERROR" "Yapılandırma dosyasında TARGETS_FILE ayarı eksik."
        hata_sayisi=$((hata_sayisi + 1))
    fi

    if [[ "$hata_sayisi" -gt 0 ]]; then
        log_islem "ERROR" "Yapılandırma dosyası geçersiz (${hata_sayisi} hata): ${ayar_dosyasi}"
        return 1
    fi

    # Doğrulanmış ayarları küresel değişkenlere aktar
    LOG_FILE="$(yol_cozumle "$yeni_log_file")"
    REPORT_DIR="$(yol_cozumle "$yeni_report_dir")"
    PING_COUNT="$yeni_ping_count"
    MAX_LATENCY_MS="$yeni_max_latency_ms"
    TARGETS_FILE="$(yol_cozumle "$yeni_targets_file")"
    export LOG_FILE REPORT_DIR PING_COUNT MAX_LATENCY_MS TARGETS_FILE

    # Hedef listesini yükle ve doğrula
    if ! hedefleri_yukle "$TARGETS_FILE"; then
        return 1
    fi

    log_islem "INFO" "Yapılandırma ve hedef listesi yüklendi (${#TARGETS_ARRAY[@]} hedef)."
    return 0
}
