#!/usr/bin/env bash
# Dosya: lib/network_checks.sh
# Görev: Ağ bilgisi toplama, dinlenen portları listeleme, hedef analizi,
#        ağ sağlığı değerlendirmesi ve raporlama fonksiyonları.
# Not  : Bu kütüphane CLI, TUI, GUI ve cron katmanları tarafından ortak
#        kullanılmak üzere tasarlanmıştır.

# Kütüphanenin aynı oturumda birden fazla kez yüklenmesini engelle
if [[ -n "${NETDIAG_NETWORK_YUKLENDI:-}" ]]; then
    return 0
fi
NETDIAG_NETWORK_YUKLENDI=1

# Çekirdek kütüphane yüklü değilse mevcut konumdan yükle
if [[ -z "${NETDIAG_CORE_YUKLENDI:-}" ]]; then
    # shellcheck disable=SC1091
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/core.sh"
fi

# Test edilebilirlik için varsayılan DNS yapılandırma dosyası yolu
RESOLV_CONF_YOLU="${RESOLV_CONF_YOLU:-/etc/resolv.conf}"

# Sonraki fonksiyonların (hedef analizi, raporlama) tekrar kullanacağı ağ bilgileri
AG_ARAYUZU="${AG_ARAYUZU:-}"
AG_YEREL_IP="${AG_YEREL_IP:-}"
AG_VARSAYILAN_GATEWAY="${AG_VARSAYILAN_GATEWAY:-}"
AG_DNS_SUNUCULARI="${AG_DNS_SUNUCULARI:-}"
AG_BILGISI_TOPLANDI="${AG_BILGISI_TOPLANDI:-0}"
export AG_ARAYUZU AG_YEREL_IP AG_VARSAYILAN_GATEWAY AG_DNS_SUNUCULARI AG_BILGISI_TOPLANDI

# Hedef analizi sonuçlarının merkezi veri yapısı (sağlık değerlendirmesi ve raporlama için)
# Kayıt formatı (11 alan):
# etiket|ham_adres|cozumlenen_adres|port|kritik_mi|dns_durum|ping_durum|paket_kaybi|ortalama_gecikme|gecikme_uyarisi|port_durum
HEDEF_SONUCLARI=()
HEDEF_ANALIZI_YAPILDI="${HEDEF_ANALIZI_YAPILDI:-0}"
export HEDEF_ANALIZI_YAPILDI

# Ağ sağlığı değerlendirmesi sonuçları (raporlama, TUI ve GUI için merkezi veri yapısı)
# SAGLIK_SONUCLARI kayıt formatı: etiket|durum|kritik_mi|aciklama
SAGLIK_SONUCLARI=()
TESPIT_EDILEN_SORUNLAR=()
GENEL_AG_DURUMU="${GENEL_AG_DURUMU:-DEĞERLENDİRİLMEDİ}"
GENEL_DEGERLENDIRME="${GENEL_DEGERLENDIRME:-}"
BASARILI_HEDEF_SAYISI="${BASARILI_HEDEF_SAYISI:-0}"
BASARISIZ_HEDEF_SAYISI="${BASARISIZ_HEDEF_SAYISI:-0}"
SAGLIK_DEGERLENDIRILDI="${SAGLIK_DEGERLENDIRILDI:-0}"
SON_RAPOR_DOSYASI="${SON_RAPOR_DOSYASI:-}"
export GENEL_AG_DURUMU GENEL_DEGERLENDIRME BASARILI_HEDEF_SAYISI BASARISIZ_HEDEF_SAYISI SAGLIK_DEGERLENDIRILDI SON_RAPOR_DOSYASI

# Sistemdeki varsayılan ağ geçidi IPv4 adresini döndürür (yoksa boş döner)
varsayilan_gateway_getir() {
    local gateway=""

    if ! command -v ip >/dev/null 2>&1; then
        return 1
    fi

    gateway="$(
        ip route show default 2>/dev/null \
            | awk '/^default/ { for (i = 1; i <= NF; i++) if ($i == "via") { print $(i + 1); exit } }'
    )" || true

    printf '%s' "$gateway"
    return 0
}

# Aktif ağ arayüzünü varsayılan rota veya global IPv4 üzerinden tespit eder
aktif_arayuz_getir() {
    local arayuz=""

    if ! command -v ip >/dev/null 2>&1; then
        return 1
    fi

    # Öncelikle varsayılan rotadaki arayüzü bul
    arayuz="$(
        ip route show default 2>/dev/null \
            | awk '/^default/ { for (i = 1; i <= NF; i++) if ($i == "dev") { print $(i + 1); exit } }'
    )" || true

    # Varsayılan rota yoksa global IPv4 adresine sahip ilk arayüzü dene
    if [[ -z "$arayuz" ]]; then
        arayuz="$(
            ip -4 -o addr show scope global 2>/dev/null \
                | awk '{ print $2; exit }'
        )" || true
    fi

    printf '%s' "$arayuz"
    return 0
}

# Verilen arayüze (veya ilk global arayüze) ait yerel IPv4 adresini döndürür
yerel_ipv4_getir() {
    local arayuz="${1:-}"
    local yerel_ip=""

    if ! command -v ip >/dev/null 2>&1; then
        return 1
    fi

    if [[ -n "$arayuz" ]]; then
        yerel_ip="$(
            ip -4 -o addr show dev "$arayuz" scope global 2>/dev/null \
                | awk '{ split($4, parcalar, "/"); print parcalar[1]; exit }'
        )" || true
    fi

    if [[ -z "$yerel_ip" ]]; then
        yerel_ip="$(
            ip -4 -o addr show scope global 2>/dev/null \
                | awk '{ split($4, parcalar, "/"); print parcalar[1]; exit }'
        )" || true
    fi

    printf '%s' "$yerel_ip"
    return 0
}

# /etc/resolv.conf dosyasından DNS sunucularını virgülle ayrılmış biçimde okur
dns_sunucularini_getir() {
    local resolv_dosyasi="${RESOLV_CONF_YOLU:-/etc/resolv.conf}"
    local dns_listesi=""

    if [[ ! -r "$resolv_dosyasi" ]]; then
        return 0
    fi

    dns_listesi="$(
        grep -E '^[[:space:]]*nameserver[[:space:]]+' "$resolv_dosyasi" 2>/dev/null \
            | awk 'NF >= 2 { printf "%s%s", (sayac++ ? ", " : ""), $2 }'
    )" || true

    printf '%s' "$dns_listesi"
    return 0
}

# Toplanmış yerel ağ yapılandırmasını okunabilir bir tablo halinde yazdırır
ag_bilgisi_tablosu_yazdir() {
    local arayuz_gosterim="${AG_ARAYUZU:-Bulunamadı (Aktif ağ arayüzü yok)}"
    local ip_gosterim="${AG_YEREL_IP:-Bulunamadı (IPv4 adresi atanmamış)}"
    local gateway_gosterim="${AG_VARSAYILAN_GATEWAY:-Bulunamadı (Varsayılan ağ geçidi yok)}"
    local dns_gosterim="${AG_DNS_SUNUCULARI:-Bulunamadı (/etc/resolv.conf içinde tanımlı değil)}"

    printf '\nYEREL AĞ YAPILANDIRMASI\n'
    printf '%s\n' "------------------------------------------------------------"
    printf 'BİLGİ                 | DEĞER\n'
    printf '%s\n' "------------------------------------------------------------"
    printf 'Aktif Ağ Arayüzü      | %s\n' "$arayuz_gosterim"
    printf 'Yerel IPv4 Adresi     | %s\n' "$ip_gosterim"
    printf 'Varsayılan Ağ Geçidi  | %s\n' "$gateway_gosterim"
    printf 'DNS Sunucuları        | %s\n' "$dns_gosterim"
    printf '%s\n' "------------------------------------------------------------"
}

# Bilgisayarın mevcut ağ yapılandırmasını analiz eder, saklar ve tablo olarak sunar
ag_bilgilerini_getir() {
    if ! command -v ip >/dev/null 2>&1; then
        log_islem "ERROR" "ip komutu bulunamadı; yerel ağ bilgileri toplanamadı."
        return 1
    fi

    log_islem "INFO" "Yerel ağ yapılandırması analiz ediliyor."

    AG_ARAYUZU="$(aktif_arayuz_getir)" || AG_ARAYUZU=""
    AG_YEREL_IP="$(yerel_ipv4_getir "$AG_ARAYUZU")" || AG_YEREL_IP=""
    AG_VARSAYILAN_GATEWAY="$(varsayilan_gateway_getir)" || AG_VARSAYILAN_GATEWAY=""
    AG_DNS_SUNUCULARI="$(dns_sunucularini_getir)" || AG_DNS_SUNUCULARI=""
    AG_BILGISI_TOPLANDI=1
    export AG_ARAYUZU AG_YEREL_IP AG_VARSAYILAN_GATEWAY AG_DNS_SUNUCULARI AG_BILGISI_TOPLANDI

    # Eksik bilgiler hata üretmez; açıklayıcı notlarla tablo olarak gösterilir
    ag_bilgisi_tablosu_yazdir

    if [[ -z "$AG_ARAYUZU" ]]; then
        log_islem "INFO" "Uyarı: Aktif ağ arayüzü tespit edilemedi."
    fi
    if [[ -z "$AG_VARSAYILAN_GATEWAY" ]]; then
        log_islem "INFO" "Uyarı: Varsayılan ağ geçidi tespit edilemedi."
    fi

    log_islem "INFO" "Yerel ağ yapılandırması analizi tamamlandı."
    return 0
}

# Sistemde dinlenen TCP ve UDP portlarını ss, grep, awk ve sort pipe zinciriyle listeler
dinlenen_portlari_listele() {
    local port_satirlari=""
    local protokol
    local port
    local program
    local yetki_eksik=0
    local kayit_sayisi=0

    if ! command -v ss >/dev/null 2>&1; then
        log_islem "ERROR" "ss komutu bulunamadı; dinlenen portlar listelenemedi."
        return 1
    fi

    log_islem "INFO" "Dinlenen TCP ve UDP portları taranıyor."

    # En az üç komuttan oluşan pipe zinciri: ss -> grep -> awk -> sort
    port_satirlari="$(
        ss -tulnp 2>/dev/null \
            | grep -E '^(tcp|udp)[[:space:]]' \
            | awk '
                {
                    protokol = toupper($1)
                    parca_sayisi = split($5, adres_parcalari, ":")
                    port = adres_parcalari[parca_sayisi]
                    if (port == "" || port == "*") {
                        next
                    }

                    program = "Yetki Gerekli"
                    if (match($0, /users:\(\("[^"]+"/)) {
                        ham = substr($0, RSTART, RLENGTH)
                        sub(/^users:\(\("/, "", ham)
                        sub(/"$/, "", ham)
                        if (ham != "") {
                            program = ham
                        }
                    }

                    printf "%s|%s|%s\n", protokol, port, program
                }
            ' \
            | sort -t '|' -k1,1 -k2,2n -u
    )" || true

    printf '\nDİNLENEN TCP VE UDP PORTLARI\n'
    printf '%s\n' "------------------------------------------------"
    printf 'PROTOKOL | PORT   | PROGRAM\n'
    printf '%s\n' "------------------------------------------------"

    if [[ -z "$port_satirlari" ]]; then
        printf 'Sistemde dinlenen TCP veya UDP portu bulunamadı.\n'
        printf '%s\n' "------------------------------------------------"
        log_islem "INFO" "Dinlenen TCP veya UDP portu bulunamadı."
        return 0
    fi

    while IFS='|' read -r protokol port program; do
        [[ -z "$protokol" ]] && continue
        kayit_sayisi=$((kayit_sayisi + 1))
        if [[ "$program" == "Yetki Gerekli" ]]; then
            yetki_eksik=1
        fi
        printf '%-8s | %-6s | %s\n' "$protokol" "$port" "$program"
    done <<< "$port_satirlari"

    printf '%s\n' "------------------------------------------------"

    if [[ "$yetki_eksik" -eq 1 ]]; then
        printf 'Not: Bazı portların program adları yetki gerektirdiği için görüntülenemedi.\n'
        printf '     Tüm program adlarını görmek için komutu root (sudo) yetkisiyle çalıştırın.\n'
    fi

    log_islem "INFO" "Dinlenen port taraması tamamlandı (${kayit_sayisi} kayıt)."
    return 0
}

# Alan adını dig ile IPv4 adresine çözümler; çıktı: BASARILI|<ip> veya BASARISIZ|BULUNAMADI
dns_kontrol_et() {
    local alan_adi="${1:-}"
    local dig_cikti=""
    local satir
    local temiz_satir
    local bulunan_ip=""

    if [[ -z "$alan_adi" ]]; then
        printf 'BASARISIZ|BULUNAMADI'
        return 1
    fi

    if ! command -v dig >/dev/null 2>&1; then
        log_islem "ERROR" "dig komutu bulunamadı; DNS çözümlemesi yapılamadı: ${alan_adi}"
        printf 'BASARISIZ|BULUNAMADI'
        return 1
    fi

    dig_cikti="$(LC_ALL=C dig +short +time=2 +tries=1 A "$alan_adi" 2>/dev/null)" || true

    while IFS= read -r satir; do
        temiz_satir="$(bosluklari_temizle "$satir")"
        if ipv4_gecerli_mi "$temiz_satir"; then
            bulunan_ip="$temiz_satir"
            break
        fi
    done <<< "$dig_cikti"

    if [[ -n "$bulunan_ip" ]]; then
        printf 'BASARILI|%s' "$bulunan_ip"
        return 0
    fi

    printf 'BASARISIZ|BULUNAMADI'
    return 1
}

# Hedef IP adresine PING_COUNT kadar ping atar; yerel dilden bağımsız kayıp ve gecikme hesaplar
# Çıktı: <ping_durum>|<paket_kaybi>|<ortalama_gecikme>|<gecikme_uyarisi>
ping_kontrol_et() {
    local hedef_ip="${1:-}"
    local ping_sayisi="${PING_COUNT:-3}"
    local gecikme_esigi="${MAX_LATENCY_MS:-150}"
    local ping_cikti=""
    local paket_kaybi=""
    local ortalama_gecikme=""
    local ping_durum="BASARISIZ"
    local gecikme_uyarisi="HAYIR"

    if [[ -z "$hedef_ip" || "$hedef_ip" == "BULUNAMADI" ]]; then
        printf 'BASARISIZ|100|YOK|HAYIR'
        return 1
    fi

    if ! command -v ping >/dev/null 2>&1; then
        log_islem "ERROR" "ping komutu bulunamadı; erişilebilirlik kontrolü yapılamadı: ${hedef_ip}"
        printf 'BASARISIZ|100|YOK|HAYIR'
        return 1
    fi

    # Yerel dil ayarlarından bağımsız çıktı için LC_ALL=C kullan
    ping_cikti="$(LC_ALL=C ping -c "$ping_sayisi" -W 2 -n "$hedef_ip" 2>&1)" || true

    # Paket kaybı yüzdesini çıkar (ör. "0% packet loss", "33.3333% packet loss", "100% packet loss")
    paket_kaybi="$(
        printf '%s\n' "$ping_cikti" \
            | awk '
                {
                    for (i = 1; i <= NF; i++) {
                        if ($i ~ /^[0-9]+(\.[0-9]+)?%$/ && $(i + 1) == "packet") {
                            gsub(/%/, "", $i)
                            deger = sprintf("%.1f", $i + 0)
                            sub(/\.0$/, "", deger)
                            printf "%s", deger
                            exit
                        }
                    }
                }
            '
    )" || true

    if [[ -z "$paket_kaybi" ]]; then
        paket_kaybi="100"
    fi

    # Ortalama gecikmeyi milisaniye cinsinden çıkar (rtt/round-trip min/avg/max satırından)
    ortalama_gecikme="$(
        printf '%s\n' "$ping_cikti" \
            | awk '
                /min\/avg\/max/ {
                    split($0, bolum, "=")
                    if (length(bolum[2]) > 0) {
                        gsub(/^[[:space:]]+/, "", bolum[2])
                        split(bolum[2], degerler, "/")
                        if (degerler[2] ~ /^[0-9]+(\.[0-9]+)?$/) {
                            printf "%.2f", degerler[2] + 0
                            exit
                        }
                    }
                }
            '
    )" || true

    if [[ -z "$ortalama_gecikme" ]]; then
        ortalama_gecikme="YOK"
    fi

    # En az bir paket yanıt döndüyse (%100'den az kayıp) ping erişilebilir kabul edilir
    if awk -v kayip="$paket_kaybi" 'BEGIN { exit !(kayip + 0 < 100) }'; then
        ping_durum="BASARILI"
    else
        ping_durum="BASARISIZ"
        ortalama_gecikme="YOK"
    fi

    # Ortalama gecikme MAX_LATENCY_MS değerini aşıyorsa uyarı işareti koy
    if [[ "$ping_durum" == "BASARILI" && "$ortalama_gecikme" != "YOK" ]]; then
        if awk -v gecikme="$ortalama_gecikme" -v esik="$gecikme_esigi" 'BEGIN { exit !(gecikme + 0 > esik + 0) }'; then
            gecikme_uyarisi="EVET"
        fi
    fi

    printf '%s|%s|%s|%s' "$ping_durum" "$paket_kaybi" "$ortalama_gecikme" "$gecikme_uyarisi"

    if [[ "$ping_durum" == "BASARILI" ]]; then
        return 0
    fi
    return 1
}

# Port değeri 0 değilse nc -z -w 2 ile TCP port erişilebilirliğini kontrol eder
# Çıktı: ACIK, KAPALI veya KONTROL_YOK
port_kontrol_et() {
    local hedef_ip="${1:-}"
    local port="${2:-0}"

    if [[ "$port" -eq 0 ]]; then
        printf 'KONTROL_YOK'
        return 0
    fi

    if [[ -z "$hedef_ip" || "$hedef_ip" == "BULUNAMADI" ]]; then
        printf 'KAPALI'
        return 1
    fi

    if ! command -v nc >/dev/null 2>&1; then
        log_islem "ERROR" "nc komutu bulunamadı; port kontrolü yapılamadı: ${hedef_ip}:${port}"
        printf 'KAPALI'
        return 1
    fi

    if nc -z -w 2 "$hedef_ip" "$port" >/dev/null 2>&1; then
        printf 'ACIK'
        return 0
    fi

    printf 'KAPALI'
    return 1
}

# HEDEF_SONUCLARI dizisindeki analiz sonuçlarını okunabilir tablo halinde yazdırır
hedef_analiz_tablosu_yazdir() {
    local kayit
    local etiket
    local ham_adres
    local cozumlenen_adres
    local port
    local kritik_mi
    local dns_durum
    local ping_durum
    local paket_kaybi
    local ortalama_gecikme
    local gecikme_uyarisi
    local port_durum
    local adres_gosterim
    local dns_gosterim
    local ping_gosterim
    local gecikme_gosterim
    local port_gosterim

    printf '\nHEDEF ANALİZ SONUÇLARI\n'
    printf '%s\n' "----------------------------------------------------------------------------------------------------------------"
    printf '%-15s | %-20s | %-18s | %-9s | %-7s | %-12s | %-12s | %s\n' \
        "HEDEF" "ADRES" "DNS" "PING" "KAYIP" "GECIKME" "PORT" "KRITIK"
    printf '%s\n' "----------------------------------------------------------------------------------------------------------------"

    if [[ "${#HEDEF_SONUCLARI[@]}" -eq 0 ]]; then
        printf 'Gösterilecek hedef analiz sonucu bulunamadı.\n'
        printf '%s\n' "----------------------------------------------------------------------------------------------------------------"
        return 0
    fi

    for kayit in "${HEDEF_SONUCLARI[@]}"; do
        IFS='|' read -r etiket ham_adres cozumlenen_adres port kritik_mi \
            dns_durum ping_durum paket_kaybi ortalama_gecikme \
            gecikme_uyarisi port_durum <<< "$kayit"

        if [[ "$ham_adres" == "GATEWAY" ]]; then
            adres_gosterim="GW(${cozumlenen_adres})"
        else
            adres_gosterim="$ham_adres"
        fi

        case "$dns_durum" in
            BASARILI)               dns_gosterim="Basarili" ;;
            BASARISIZ)              dns_gosterim="Basarisiz" ;;
            "IP Doğrudan Verildi")  dns_gosterim="IP Dogrudan" ;;
            "Gateway Bulunamadı")   dns_gosterim="GW Yok" ;;
            *)                      dns_gosterim="$dns_durum" ;;
        esac

        if [[ "$ping_durum" == "BASARILI" ]]; then
            ping_gosterim="Erisildi"
        else
            ping_gosterim="Basarisiz"
        fi

        if [[ "$ortalama_gecikme" == "YOK" ]]; then
            gecikme_gosterim="-"
        elif [[ "$gecikme_uyarisi" == "EVET" ]]; then
            gecikme_gosterim="${ortalama_gecikme}ms (!)"
        else
            gecikme_gosterim="${ortalama_gecikme}ms"
        fi

        case "$port_durum" in
            ACIK)        port_gosterim="${port}/Acik" ;;
            KAPALI)      port_gosterim="${port}/Kapali" ;;
            KONTROL_YOK) port_gosterim="-" ;;
            *)           port_gosterim="$port_durum" ;;
        esac

        printf '%-15s | %-20s | %-18s | %-9s | %-7s | %-12s | %-12s | %s\n' \
            "$etiket" "$adres_gosterim" "$dns_gosterim" "$ping_gosterim" \
            "%${paket_kaybi}" "$gecikme_gosterim" "$port_gosterim" "$kritik_mi"
    done

    printf '%s\n' "----------------------------------------------------------------------------------------------------------------"
}

# TARGETS_ARRAY içindeki tüm hedefler için adres, DNS, ping ve port analizi yapar
# Sonuçları sonraki aşamaların tekrar kullanması için HEDEF_SONUCLARI dizisinde saklar
hedef_analiz_et() {
    local hedef_satiri
    local etiket
    local ham_adres
    local port
    local kritik_mi
    local cozumlenen_adres
    local dns_sonuc
    local dns_durum
    local ping_sonuc
    local ping_durum
    local paket_kaybi
    local ortalama_gecikme
    local gecikme_uyarisi
    local port_durum
    local gw_ip

    if [[ "${#TARGETS_ARRAY[@]}" -eq 0 ]]; then
        log_islem "ERROR" "Analiz edilecek hedef listesi boş. Önce ayarlari_yukle çalıştırılmalıdır."
        return 1
    fi

    HEDEF_SONUCLARI=()
    HEDEF_ANALIZI_YAPILDI=0

    log_islem "INFO" "Hedef analizi başlatıldı (${#TARGETS_ARRAY[@]} hedef)."

    for hedef_satiri in "${TARGETS_ARRAY[@]}"; do
        IFS='|' read -r etiket ham_adres port kritik_mi <<< "$hedef_satiri"

        cozumlenen_adres="BULUNAMADI"
        dns_durum="BASARISIZ"
        ping_durum="BASARISIZ"
        paket_kaybi="100"
        ortalama_gecikme="YOK"
        gecikme_uyarisi="HAYIR"
        port_durum="KONTROL_YOK"

        # A. Adres ve DNS kontrolü
        if [[ "$ham_adres" == "GATEWAY" ]]; then
            gw_ip="$(varsayilan_gateway_getir)" || gw_ip=""
            if [[ -n "$gw_ip" ]] && ipv4_gecerli_mi "$gw_ip"; then
                cozumlenen_adres="$gw_ip"
                dns_durum="IP Doğrudan Verildi"
            else
                cozumlenen_adres="BULUNAMADI"
                dns_durum="Gateway Bulunamadı"
                log_islem "ERROR" "${etiket}: Varsayılan ağ geçidi (GATEWAY) bulunamadı."
            fi
        elif ipv4_gecerli_mi "$ham_adres"; then
            # IP adresi doğrudan verilmişse gereksiz DNS sorgusu yapma
            cozumlenen_adres="$ham_adres"
            dns_durum="IP Doğrudan Verildi"
        else
            # Alan adı için dig ile DNS çözümleme kontrolü
            dns_sonuc="$(dns_kontrol_et "$ham_adres")" || true
            IFS='|' read -r dns_durum cozumlenen_adres <<< "$dns_sonuc"
            if [[ "$dns_durum" != "BASARILI" ]]; then
                log_islem "ERROR" "${etiket} (${ham_adres}): DNS çözümlemesi başarısız."
            fi
        fi

        # B. Ping ve D. Port kontrolleri (adres çözümlenebildiyse çalıştır)
        if [[ "$cozumlenen_adres" != "BULUNAMADI" ]]; then
            ping_sonuc="$(ping_kontrol_et "$cozumlenen_adres")" || true
            IFS='|' read -r ping_durum paket_kaybi ortalama_gecikme gecikme_uyarisi <<< "$ping_sonuc"

            if [[ "$gecikme_uyarisi" == "EVET" ]]; then
                log_islem "INFO" "Uyarı: ${etiket} hedefinde ortalama gecikme (${ortalama_gecikme} ms) eşiği (${MAX_LATENCY_MS} ms) aşıyor."
            fi

            # ICMP engelli olsa bile servis erişilebilirliğini doğrulamak için port kontrolü yap
            port_durum="$(port_kontrol_et "$cozumlenen_adres" "$port")" || true
            if [[ "$port_durum" == "KAPALI" ]]; then
                log_islem "ERROR" "${etiket} (${cozumlenen_adres}:${port}): Port erişilemiyor veya kapalı."
            fi
        else
            if [[ "$port" -ne 0 ]]; then
                port_durum="KAPALI"
            else
                port_durum="KONTROL_YOK"
            fi
        fi

        # E. Sonucu merkezi veri yapısına kaydet (bir hedef hatası diğerlerini durdurmaz)
        HEDEF_SONUCLARI+=(
            "${etiket}|${ham_adres}|${cozumlenen_adres}|${port}|${kritik_mi}|${dns_durum}|${ping_durum}|${paket_kaybi}|${ortalama_gecikme}|${gecikme_uyarisi}|${port_durum}"
        )
    done

    HEDEF_ANALIZI_YAPILDI=1
    export HEDEF_ANALIZI_YAPILDI

    hedef_analiz_tablosu_yazdir
    log_islem "INFO" "Hedef analizi tamamlandı (${#HEDEF_SONUCLARI[@]} hedef işlendi)."
    return 0
}

# Ağ sağlık durumlarının merkezi öncelik puanını döndürür (büyük sayı = daha ciddi)
# Öncelik: YEREL AĞ SORUNU > DNS SORUNU > ERİŞİLEMİYOR > KARARSIZ > YAVAŞ > SAĞLIKLI
durum_oncelik_puani() {
    local durum="${1:-SAĞLIKLI}"

    case "$durum" in
        "YEREL AĞ SORUNU") printf '6' ;;
        "DNS SORUNU")      printf '5' ;;
        "ERİŞİLEMİYOR")    printf '4' ;;
        "KARARSIZ")        printf '3' ;;
        "YAVAŞ")           printf '2' ;;
        "SAĞLIKLI")        printf '1' ;;
        *)                 printf '0' ;;
    esac
}

# Tek bir hedef için mevcut analiz verilerinden sağlık durumu ve bulguları belirler
# Çıktı: <ana_durum>|<aciklamalar_noktali_virgul_ayrili>
hedef_durumunu_siniflandir() {
    local etiket="$1"
    local ham_adres="$2"
    local cozumlenen_adres="$3"
    local port="$4"
    local dns_durum="$5"
    local ping_durum="$6"
    local paket_kaybi="$7"
    local ortalama_gecikme="$8"
    local gecikme_uyarisi="$9"
    local port_durum="${10}"
    local yerel_ag_sorunu_var="${11}"

    local ana_durum="SAĞLIKLI"
    local ana_puan=1
    local aday_durum
    local aday_puan
    local -a bulgular=()
    local aciklama_metni=""
    local kayip_var=0

    # Ondalık paket kaybı kontrolü (0'dan büyükse paket kaybı mevcut)
    if awk -v k="$paket_kaybi" 'BEGIN { exit !(k + 0 > 0) }'; then
        kayip_var=1
    fi

    # 1. Yerel ağ geçidi (GATEWAY) hedefi kontrolü
    if [[ "$ham_adres" == "GATEWAY" ]]; then
        if [[ "$cozumlenen_adres" == "BULUNAMADI" ]]; then
            ana_durum="YEREL AĞ SORUNU"
            ana_puan="$(durum_oncelik_puani "$ana_durum")"
            bulgular+=("${etiket} hedefinde varsayılan ağ geçidi bulunamadı.")
        elif [[ "$ping_durum" != "BASARILI" && "$port_durum" != "ACIK" ]]; then
            ana_durum="YEREL AĞ SORUNU"
            ana_puan="$(durum_oncelik_puani "$ana_durum")"
            bulgular+=("${etiket} (${cozumlenen_adres}) varsayılan ağ geçidine erişilemiyor.")
        fi
    fi

    # 2. Harici hedefte yerel ağ geçidi kesintisi varsa ve hedef başarısızsa kök neden yerel ağdır
    if [[ "$ham_adres" != "GATEWAY" && "$yerel_ag_sorunu_var" -eq 1 ]]; then
        if [[ "$dns_durum" == "BASARISIZ" || ( "$ping_durum" != "BASARILI" && "$port_durum" != "ACIK" ) ]]; then
            aday_durum="YEREL AĞ SORUNU"
            aday_puan="$(durum_oncelik_puani "$aday_durum")"
            if [[ "$aday_puan" -gt "$ana_puan" ]]; then
                ana_durum="$aday_durum"
                ana_puan="$aday_puan"
            fi
            bulgular+=("${etiket} hedefine varsayılan ağ geçidi erişilemediği için ulaşılamıyor.")
        fi
    fi

    # 3. DNS çözümleme hatası kontrolü
    if [[ "$dns_durum" == "BASARISIZ" ]]; then
        aday_durum="DNS SORUNU"
        aday_puan="$(durum_oncelik_puani "$aday_durum")"
        if [[ "$aday_puan" -gt "$ana_puan" ]]; then
            ana_durum="$aday_durum"
            ana_puan="$aday_puan"
        fi
        bulgular+=("${etiket} (${ham_adres}) alan adı DNS üzerinden çözümlenemedi.")
    fi

    # 4. Ping ve port erişilebilirliği birlikte değerlendirmesi (ICMP engeli dikkate alınır)
    if [[ "$dns_durum" != "BASARISIZ" && "$cozumlenen_adres" != "BULUNAMADI" ]]; then
        if [[ "$ping_durum" != "BASARILI" ]]; then
            if [[ "$port_durum" == "ACIK" ]]; then
                # ICMP güvenlik duvarı tarafından engellenmiş ancak hedef servis portu açık
                bulgular+=("${etiket} hedefinde ICMP (ping) yanıt vermiyor ancak ${port} numaralı port açık (güvenlik duvarı ICMP engelliyor olabilir).")
            else
                if [[ "$ham_adres" != "GATEWAY" ]]; then
                    aday_durum="ERİŞİLEMİYOR"
                    aday_puan="$(durum_oncelik_puani "$aday_durum")"
                    if [[ "$aday_puan" -gt "$ana_puan" ]]; then
                        ana_durum="$aday_durum"
                        ana_puan="$aday_puan"
                    fi
                    if [[ "$port" -ne 0 && "$port_durum" == "KAPALI" ]]; then
                        bulgular+=("${etiket} hedefine ping ile erişilemiyor ve ${port} numaralı port kapalı.")
                    else
                        bulgular+=("${etiket} hedefine ping ile erişilemiyor.")
                    fi
                fi
            fi
        else
            # Ping erişimi mevcut: paket kaybı, port durumu ve gecikme kontrolleri
            if [[ "$kayip_var" -eq 1 ]]; then
                aday_durum="KARARSIZ"
                aday_puan="$(durum_oncelik_puani "$aday_durum")"
                if [[ "$aday_puan" -gt "$ana_puan" ]]; then
                    ana_durum="$aday_durum"
                    ana_puan="$aday_puan"
                fi
                bulgular+=("${etiket} hedefinde %${paket_kaybi} oranında paket kaybı tespit edildi.")
            fi

            if [[ "$port" -ne 0 && "$port_durum" == "KAPALI" ]]; then
                aday_durum="KARARSIZ"
                aday_puan="$(durum_oncelik_puani "$aday_durum")"
                if [[ "$aday_puan" -gt "$ana_puan" ]]; then
                    ana_durum="$aday_durum"
                    ana_puan="$aday_puan"
                fi
                bulgular+=("${etiket} hedefine ping ile erişiliyor ancak ${port} numaralı TCP portu kapalı.")
            fi

            if [[ "$gecikme_uyarisi" == "EVET" ]]; then
                aday_durum="YAVAŞ"
                aday_puan="$(durum_oncelik_puani "$aday_durum")"
                if [[ "$aday_puan" -gt "$ana_puan" ]]; then
                    ana_durum="$aday_durum"
                    ana_puan="$aday_puan"
                fi
                bulgular+=("${etiket} hedefinde ortalama gecikme (${ortalama_gecikme} ms) sınırın (${MAX_LATENCY_MS} ms) üzerinde.")
            fi
        fi
    fi

    if [[ "${#bulgular[@]}" -gt 0 ]]; then
        local bulgu
        for bulgu in "${bulgular[@]}"; do
            if [[ -z "$aciklama_metni" ]]; then
                aciklama_metni="$bulgu"
            else
                aciklama_metni="${aciklama_metni}; ${bulgu}"
            fi
        done
    else
        aciklama_metni="Tüm kontroller normal."
    fi

    printf '%s|%s' "$ana_durum" "$aciklama_metni"
    return 0
}

# Ağ sağlığı değerlendirme özetini okunabilir biçimde yazdırır (ekran ve rapor için ortak)
ag_sagligi_raporu_yazdir() {
    local kayit
    local etiket
    local durum
    local kritik_mi
    local aciklama
    local sorun

    printf '\nAĞ SAĞLIĞI RAPORU\n'
    printf '%s\n' "------------------------------------------------------------"
    printf 'Genel Durum: %s\n' "$GENEL_AG_DURUMU"
    printf '%s\n' "------------------------------------------------------------"

    if [[ "${#SAGLIK_SONUCLARI[@]}" -gt 0 ]]; then
        for kayit in "${SAGLIK_SONUCLARI[@]}"; do
            IFS='|' read -r etiket durum kritik_mi aciklama <<< "$kayit"
            if [[ "$kritik_mi" == "EVET" ]]; then
                printf '%-16s : %s (Kritik)\n' "$etiket" "$durum"
            else
                printf '%-16s : %s\n' "$etiket" "$durum"
            fi
        done
    fi

    printf '\nTespit Edilen Sorunlar:\n'
    if [[ "${#TESPIT_EDILEN_SORUNLAR[@]}" -gt 0 ]]; then
        for sorun in "${TESPIT_EDILEN_SORUNLAR[@]}"; do
            printf '  - %s\n' "$sorun"
        done
    else
        printf '  - Herhangi bir ağ sorunu tespit edilmedi.\n'
    fi

    printf '\nGenel Değerlendirme:\n'
    printf '  %s\n' "$GENEL_DEGERLENDIRME"
    printf '  (Başarılı hedef: %s | Sorunlu hedef: %s)\n' \
        "$BASARILI_HEDEF_SAYISI" "$BASARISIZ_HEDEF_SAYISI"
    printf '%s\n' "------------------------------------------------------------"
}

# Mevcut HEDEF_SONUCLARI verilerini yorumlayarak hedef bazlı ve genel ağ sağlığını değerlendirir
# Yeniden ping, DNS veya port kontrolü çalıştırmaz
ag_sagligini_degerlendir() {
    local kayit
    local etiket
    local ham_adres
    local cozumlenen_adres
    local port
    local kritik_mi
    local dns_durum
    local ping_durum
    local paket_kaybi
    local ortalama_gecikme
    local gecikme_uyarisi
    local port_durum

    local yerel_ag_sorunu_var=0
    local harici_erisim_var=0
    local gateway_hedefi_var=0

    local sinif_sonuc
    local hedef_durum
    local hedef_aciklama
    local hedef_puan

    local kritik_hedef_sayisi=0
    local en_ciddi_kritik_durum="SAĞLIKLI"
    local en_ciddi_kritik_puan=1
    local en_ciddi_kritik_olmayan_durum="SAĞLIKLI"
    local en_ciddi_kritik_olmayan_puan=1
    local kritik_olmayan_sorun_var=0
    local bulgu_parca
    local -a parcalar=()

    if [[ "${HEDEF_ANALIZI_YAPILDI:-0}" -ne 1 || "${#HEDEF_SONUCLARI[@]}" -eq 0 ]]; then
        log_islem "ERROR" "Ağ sağlığı değerlendirilemedi: Önce hedef_analiz_et çalıştırılmalıdır."
        return 1
    fi

    SAGLIK_SONUCLARI=()
    TESPIT_EDILEN_SORUNLAR=()
    BASARILI_HEDEF_SAYISI=0
    BASARISIZ_HEDEF_SAYISI=0
    SAGLIK_DEGERLENDIRILDI=0

    log_islem "INFO" "Ağ sağlığı değerlendirmesi başlatıldı."

    # Ön tarama: Gateway erişilebilirliği ve harici erişim durumunu mevcut sonuçlardan tespit et
    for kayit in "${HEDEF_SONUCLARI[@]}"; do
        IFS='|' read -r etiket ham_adres cozumlenen_adres port kritik_mi \
            dns_durum ping_durum paket_kaybi ortalama_gecikme \
            gecikme_uyarisi port_durum <<< "$kayit"

        if [[ "$ham_adres" == "GATEWAY" ]]; then
            gateway_hedefi_var=1
            if [[ "$cozumlenen_adres" == "BULUNAMADI" || ( "$ping_durum" != "BASARILI" && "$port_durum" != "ACIK" ) ]]; then
                yerel_ag_sorunu_var=1
            fi
        else
            if [[ "$ping_durum" == "BASARILI" || "$port_durum" == "ACIK" ]]; then
                harici_erisim_var=1
            fi
        fi
    done

    # Hedef listesinde GATEWAY yoksa ama yerel ağ taramasında gateway boş bulunduysa ve harici erişim yoksa
    if [[ "$gateway_hedefi_var" -eq 0 && "${AG_BILGISI_TOPLANDI:-0}" -eq 1 && -z "${AG_VARSAYILAN_GATEWAY:-}" && "$harici_erisim_var" -eq 0 ]]; then
        yerel_ag_sorunu_var=1
    fi

    # Her hedefi merkezi kurallarla sınıflandır
    for kayit in "${HEDEF_SONUCLARI[@]}"; do
        IFS='|' read -r etiket ham_adres cozumlenen_adres port kritik_mi \
            dns_durum ping_durum paket_kaybi ortalama_gecikme \
            gecikme_uyarisi port_durum <<< "$kayit"

        sinif_sonuc="$(
            hedef_durumunu_siniflandir \
                "$etiket" "$ham_adres" "$cozumlenen_adres" "$port" \
                "$dns_durum" "$ping_durum" "$paket_kaybi" "$ortalama_gecikme" \
                "$gecikme_uyarisi" "$port_durum" "$yerel_ag_sorunu_var"
        )"
        IFS='|' read -r hedef_durum hedef_aciklama <<< "$sinif_sonuc"
        hedef_puan="$(durum_oncelik_puani "$hedef_durum")"

        SAGLIK_SONUCLARI+=("${etiket}|${hedef_durum}|${kritik_mi}|${hedef_aciklama}")

        if [[ "$hedef_durum" == "SAĞLIKLI" ]]; then
            BASARILI_HEDEF_SAYISI=$((BASARILI_HEDEF_SAYISI + 1))
        else
            BASARISIZ_HEDEF_SAYISI=$((BASARISIZ_HEDEF_SAYISI + 1))
        fi

        # Tüm tespit edilen bulguları (ikincil sorunlar dahil) sakla
        if [[ "$hedef_aciklama" != "Tüm kontroller normal." ]]; then
            IFS=';' read -r -a parcalar <<< "$hedef_aciklama"
            for bulgu_parca in "${parcalar[@]}"; do
                bulgu_parca="$(bosluklari_temizle "$bulgu_parca")"
                if [[ -n "$bulgu_parca" ]]; then
                    TESPIT_EDILEN_SORUNLAR+=("$bulgu_parca")
                fi
            done
        fi

        # Kritik ve kritik olmayan hedeflerin en ciddi durumlarını ayrı takip et
        if [[ "$kritik_mi" == "EVET" ]]; then
            kritik_hedef_sayisi=$((kritik_hedef_sayisi + 1))
            if [[ "$hedef_puan" -gt "$en_ciddi_kritik_puan" ]]; then
                en_ciddi_kritik_puan="$hedef_puan"
                en_ciddi_kritik_durum="$hedef_durum"
            fi
        else
            if [[ "$hedef_puan" -gt "$en_ciddi_kritik_olmayan_puan" ]]; then
                en_ciddi_kritik_olmayan_puan="$hedef_puan"
                en_ciddi_kritik_olmayan_durum="$hedef_durum"
            fi
            if [[ "$hedef_puan" -gt 1 ]]; then
                kritik_olmayan_sorun_var=1
            fi
        fi
    done

    # Genel ağ durumunu belirle: kritik olmayan hedef arızası genel durumu kritik seviyeye çıkarmasın
    if [[ "$kritik_hedef_sayisi" -gt 0 ]]; then
        GENEL_AG_DURUMU="$en_ciddi_kritik_durum"
        if [[ "$en_ciddi_kritik_puan" -le 2 && "$en_ciddi_kritik_olmayan_puan" -gt "$en_ciddi_kritik_puan" ]]; then
            if [[ "$en_ciddi_kritik_olmayan_durum" == "YAVAŞ" ]]; then
                GENEL_AG_DURUMU="YAVAŞ"
            else
                GENEL_AG_DURUMU="KARARSIZ"
            fi
        fi
    else
        GENEL_AG_DURUMU="$en_ciddi_kritik_olmayan_durum"
    fi

    # Genel değerlendirme özet cümlesini üret
    case "$GENEL_AG_DURUMU" in
        "SAĞLIKLI")
            GENEL_DEGERLENDIRME="Ağ bağlantısı ve kontrol edilen tüm hedefler sağlıklı çalışıyor."
            ;;
        "YAVAŞ")
            GENEL_DEGERLENDIRME="Ağ bağlantısı aktif ancak en az bir hedefte ortalama gecikme eşik değerin üzerinde."
            ;;
        "KARARSIZ")
            if [[ "$kritik_hedef_sayisi" -gt 0 && "$en_ciddi_kritik_puan" -eq 1 && "$kritik_olmayan_sorun_var" -eq 1 ]]; then
                GENEL_DEGERLENDIRME="Kritik hedefler sağlıklı ancak kritik olmayan hedeflerde erişim veya kararlılık sorunu tespit edildi."
            else
                GENEL_DEGERLENDIRME="Ağ bağlantısı aktif ancak paket kaybı veya kapalı servis portu nedeniyle kararsızlık tespit edildi."
            fi
            ;;
        "ERİŞİLEMİYOR")
            GENEL_DEGERLENDIRME="Kritik hedeflerden en az birine erişilemiyor; dış bağlantı veya hedef sunucu sorunu mevcut."
            ;;
        "DNS SORUNU")
            GENEL_DEGERLENDIRME="Kritik alan adları DNS üzerinden çözümlenemiyor; /etc/resolv.conf veya DNS sunucusu kontrol edilmelidir."
            ;;
        "YEREL AĞ SORUNU")
            GENEL_DEGERLENDIRME="Varsayılan ağ geçidine erişilemiyor; yerel ağ bağlantısı, kablo/Wi-Fi veya yönlendirici kontrol edilmelidir."
            ;;
        *)
            GENEL_DEGERLENDIRME="Ağ durumu değerlendirilemedi."
            ;;
    esac

    SAGLIK_DEGERLENDIRILDI=1
    export GENEL_AG_DURUMU GENEL_DEGERLENDIRME BASARILI_HEDEF_SAYISI BASARISIZ_HEDEF_SAYISI SAGLIK_DEGERLENDIRILDI

    ag_sagligi_raporu_yazdir
    log_islem "INFO" "Ağ sağlığı değerlendirmesi tamamlandı (Genel Durum: ${GENEL_AG_DURUMU})."
    return 0
}

# Daha önce gerçekleştirilen kontrollerin sonuçlarını metin rapor dosyasına kaydeder
# Rapor konumu: ${REPORT_DIR}/rapor_YYYY-AA-GG_SS-DD.txt
rapor_olustur() {
    local rapor_dizini="${REPORT_DIR:-${BETIK_DIZINI}/reports}"
    local tarih_damgasi
    local dosya_tarihi
    local rapor_dosyasi

    local kayit
    local etiket
    local ham_adres
    local cozumlenen_adres
    local port
    local kritik_mi
    local dns_durum
    local ping_durum
    local paket_kaybi
    local ortalama_gecikme
    local gecikme_uyarisi
    local port_durum

    local basarili_kontrol=0
    local basarisiz_kontrol=0

    # Önceki hedef analiz sonuçları olmadan ağ kontrollerini tekrar başlatma
    if [[ "${HEDEF_ANALIZI_YAPILDI:-0}" -ne 1 || "${#HEDEF_SONUCLARI[@]}" -eq 0 ]]; then
        log_islem "ERROR" "Rapor oluşturulamadı: Mevcut hedef analiz sonucu bulunamadı. Önce hedef_analiz_et çalıştırılmalıdır."
        return 1
    fi

    # Sağlık değerlendirmesi henüz yapılmadıysa mevcut bellek verileriyle hesapla (ağ sorgusu yapmaz)
    if [[ "${SAGLIK_DEGERLENDIRILDI:-0}" -ne 1 ]]; then
        if ! ag_sagligini_degerlendir >/dev/null; then
            log_islem "ERROR" "Rapor oluşturulurken ağ sağlığı değerlendirilemedi."
            return 1
        fi
    fi

    # Rapor dizini yoksa oluştur
    if [[ ! -d "$rapor_dizini" ]]; then
        if ! mkdir -p "$rapor_dizini" 2>/dev/null; then
            log_islem "ERROR" "Rapor dizini oluşturulamadı (yetki hatası): ${rapor_dizini}"
            return 1
        fi
    fi

    tarih_damgasi="$(date '+%Y-%m-%d %H:%M:%S')"
    dosya_tarihi="$(date '+%Y-%m-%d_%H-%M')"
    rapor_dosyasi="${rapor_dizini}/rapor_${dosya_tarihi}.txt"

    # Başarılı ve başarısız tekil kontrol sayılarını mevcut sonuçlardan hesapla
    for kayit in "${HEDEF_SONUCLARI[@]}"; do
        IFS='|' read -r etiket ham_adres cozumlenen_adres port kritik_mi \
            dns_durum ping_durum paket_kaybi ortalama_gecikme \
            gecikme_uyarisi port_durum <<< "$kayit"

        if [[ "$dns_durum" == "BASARILI" ]]; then
            basarili_kontrol=$((basarili_kontrol + 1))
        elif [[ "$dns_durum" == "BASARISIZ" || "$dns_durum" == "Gateway Bulunamadı" ]]; then
            basarisiz_kontrol=$((basarisiz_kontrol + 1))
        fi

        if [[ "$ping_durum" == "BASARILI" ]]; then
            basarili_kontrol=$((basarili_kontrol + 1))
        else
            basarisiz_kontrol=$((basarisiz_kontrol + 1))
        fi

        if [[ "$port_durum" == "ACIK" ]]; then
            basarili_kontrol=$((basarili_kontrol + 1))
        elif [[ "$port_durum" == "KAPALI" ]]; then
            basarisiz_kontrol=$((basarisiz_kontrol + 1))
        fi
    done

    # Rapor içeriğini dosyaya yaz ve yazma yetkisini doğrula
    if ! {
        {
            printf 'PARDUS AĞ TANILAMA VE İZLEME ARACI (netdiag) - RAPOR\n'
            printf '%s\n' "------------------------------------------------------------"
            printf 'Rapor Oluşturulma Tarihi : %s\n' "$tarih_damgasi"
            printf 'Ping Paket Sayısı        : %s\n' "${PING_COUNT:-3}"
            printf 'Gecikme Eşiği            : %s ms\n' "${MAX_LATENCY_MS:-150}"

            if [[ "${AG_BILGISI_TOPLANDI:-0}" -eq 1 ]]; then
                ag_bilgisi_tablosu_yazdir
            else
                printf '\nYEREL AĞ YAPILANDIRMASI\n'
                printf '%s\n' "------------------------------------------------------------"
                printf 'Yerel ağ bilgisi bu oturumda henüz toplanmadı.\n'
                printf '%s\n' "------------------------------------------------------------"
            fi

            printf '\nKONTROL EDİLEN HEDEFLER\n'
            printf '%s\n' "------------------------------------------------------------"
            for kayit in "${HEDEF_SONUCLARI[@]}"; do
                IFS='|' read -r etiket ham_adres cozumlenen_adres port kritik_mi \
                    dns_durum ping_durum paket_kaybi ortalama_gecikme \
                    gecikme_uyarisi port_durum <<< "$kayit"
                printf '  - %s | Adres: %s (Çözümlenen: %s) | Port: %s | Kritik: %s\n' \
                    "$etiket" "$ham_adres" "$cozumlenen_adres" "$port" "$kritik_mi"
            done

            hedef_analiz_tablosu_yazdir

            printf '\nDETAYLI KONTROL SONUÇLARI\n'
            printf '%s\n' "------------------------------------------------------------"
            for kayit in "${HEDEF_SONUCLARI[@]}"; do
                IFS='|' read -r etiket ham_adres cozumlenen_adres port kritik_mi \
                    dns_durum ping_durum paket_kaybi ortalama_gecikme \
                    gecikme_uyarisi port_durum <<< "$kayit"
                printf '[%s]\n' "$etiket"
                printf '  DNS Çözümleme    : %s\n' "$dns_durum"
                printf '  Ping Erişimi     : %s\n' "$ping_durum"
                printf '  Paket Kaybı      : %%%s\n' "$paket_kaybi"
                if [[ "$ortalama_gecikme" == "YOK" ]]; then
                    printf '  Ortalama Gecikme : Hesaplanamadı\n'
                else
                    printf '  Ortalama Gecikme : %s ms (Uyarı: %s)\n' "$ortalama_gecikme" "$gecikme_uyarisi"
                fi
                printf '  Port Durumu (%s)  : %s\n' "$port" "$port_durum"
            done

            ag_sagligi_raporu_yazdir

            printf '\nKONTROL İSTATİSTİKLERİ\n'
            printf '%s\n' "------------------------------------------------------------"
            printf 'Başarılı Hedef Sayısı    : %s\n' "$BASARILI_HEDEF_SAYISI"
            printf 'Sorunlu Hedef Sayısı     : %s\n' "$BASARISIZ_HEDEF_SAYISI"
            printf 'Başarılı Kontrol Sayısı  : %s\n' "$basarili_kontrol"
            printf 'Başarısız Kontrol Sayısı : %s\n' "$basarisiz_kontrol"
            printf '%s\n' "------------------------------------------------------------"
        } > "$rapor_dosyasi"
    } 2>/dev/null; then
        log_islem "ERROR" "Rapor dosyasına yazılamadı (yetki hatası): ${rapor_dosyasi}"
        return 1
    fi

    SON_RAPOR_DOSYASI="$rapor_dosyasi"
    export SON_RAPOR_DOSYASI

    printf '\nRapor başarıyla oluşturuldu: %s\n' "$rapor_dosyasi"
    log_islem "INFO" "Rapor oluşturuldu: ${rapor_dosyasi}"
    return 0
}
