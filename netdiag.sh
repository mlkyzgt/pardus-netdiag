#!/usr/bin/env bash
# Dosya: netdiag.sh
# Görev: Pardus Ağ Tanılama ve İzleme Aracı ana çalıştırılabilir CLI betiği.
# Not  : Asıl işlemler lib/core.sh ve lib/network_checks.sh kütüphaneleri
#        tarafından gerçekleştirilir; bu betik yalnızca CLI yönlendirmesi yapar.

set -o pipefail

# Betiğin bulunduğu kök dizini çalışma dizininden bağımsız olarak belirle
BETIK_DIZINI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export BETIK_DIZINI

# Gerekli kütüphanelerin varlığını doğrula ve yükle
if [[ ! -r "${BETIK_DIZINI}/lib/core.sh" ]]; then
    printf '[HATA] Çekirdek kütüphane bulunamadı: %s/lib/core.sh\n' "$BETIK_DIZINI" >&2
    exit 1
fi
if [[ ! -r "${BETIK_DIZINI}/lib/network_checks.sh" ]]; then
    printf '[HATA] Ağ analiz kütüphanesi bulunamadı: %s/lib/network_checks.sh\n' "$BETIK_DIZINI" >&2
    exit 1
fi

# shellcheck disable=SC1091
source "${BETIK_DIZINI}/lib/core.sh"
# shellcheck disable=SC1091
source "${BETIK_DIZINI}/lib/network_checks.sh"

# Kullanım kılavuzunu ve desteklenen CLI parametrelerini gösterir
kullanim_goster() {
    cat <<'EOF'
Pardus Ağ Tanılama ve İzleme Aracı (netdiag)

Kullanım:
  ./netdiag.sh <parametre>

Parametreler:
  --bilgi     Yerel ağ yapılandırmasını (arayüz, IPv4, ağ geçidi, DNS) gösterir.
  --tara      Hedef listesini analiz eder ve ağ sağlığı değerlendirmesi üretir.
  --portlar   Sistemde dinlenen TCP ve UDP portlarını listeler.
  --rapor     Tüm kontrolleri çalıştırır ve reports/ dizinine metin raporu kaydeder.
  --yardim    Bu yardım ekranını gösterir.

Örnekler:
  ./netdiag.sh --bilgi
  ./netdiag.sh --tara
  ./netdiag.sh --portlar
  ./netdiag.sh --rapor
EOF
}

# Çalıştırma öncesi bağımlılık ve yapılandırma doğrulamasını gerçekleştirir
on_hazirlik_yap() {
    bagimlilik_kontrol
    hata_kontrol $? "Sistem bağımlılık kontrolü başarısız oldu." || return 1

    ayarlari_yukle
    hata_kontrol $? "Yapılandırma ve hedef listesi yüklenemedi." || return 1

    return 0
}

# CLI parametrelerini case yapısıyla yönetir ve ilgili kütüphane akışını çağırır
ana_akis() {
    if [[ "$#" -eq 0 ]]; then
        printf '[HATA] Hiçbir parametre girilmedi.\n\n' >&2
        kullanim_goster >&2
        return 1
    fi

    if [[ "$#" -gt 1 ]]; then
        printf '[HATA] Aynı anda yalnızca bir parametre kullanılabilir: %s\n\n' "$*" >&2
        kullanim_goster >&2
        return 1
    fi

    case "$1" in
        --yardim)
            kullanim_goster
            return 0
            ;;
        --bilgi)
            on_hazirlik_yap || return 1
            ag_bilgilerini_getir || return 1
            ;;
        --tara)
            on_hazirlik_yap || return 1
            hedef_analiz_et || return 1
            ag_sagligini_degerlendir || return 1
            ;;
        --portlar)
            on_hazirlik_yap || return 1
            dinlenen_portlari_listele || return 1
            ;;
        --rapor)
            on_hazirlik_yap || return 1
            ag_bilgilerini_getir || return 1
            hedef_analiz_et || return 1
            ag_sagligini_degerlendir || return 1
            rapor_olustur || return 1
            ;;
        *)
            printf '[HATA] Geçersiz parametre: %s\n\n' "$1" >&2
            kullanim_goster >&2
            return 1
            ;;
    esac

    return 0
}

ana_akis "$@"
exit $?
