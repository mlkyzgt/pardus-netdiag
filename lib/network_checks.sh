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
