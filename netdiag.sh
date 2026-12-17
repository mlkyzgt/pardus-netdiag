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
if [[ ! -r "${BETIK_DIZINI}/lib/cron_manager.sh" ]]; then
    printf '[HATA] Cron yönetim kütüphanesi bulunamadı: %s/lib/cron_manager.sh\n' "$BETIK_DIZINI" >&2
    exit 1
fi
if [[ ! -r "${BETIK_DIZINI}/lib/tui.sh" ]]; then
    printf '[HATA] TUI kütüphanesi bulunamadı: %s/lib/tui.sh\n' "$BETIK_DIZINI" >&2
    exit 1
fi
if [[ ! -r "${BETIK_DIZINI}/lib/gui.sh" ]]; then
    printf '[HATA] GUI kütüphanesi bulunamadı: %s/lib/gui.sh\n' "$BETIK_DIZINI" >&2
    exit 1
fi

# shellcheck disable=SC1091
source "${BETIK_DIZINI}/lib/core.sh"
# shellcheck disable=SC1091
source "${BETIK_DIZINI}/lib/network_checks.sh"
# shellcheck disable=SC1091
source "${BETIK_DIZINI}/lib/cron_manager.sh"
# shellcheck disable=SC1091
source "${BETIK_DIZINI}/lib/tui.sh"
# shellcheck disable=SC1091
source "${BETIK_DIZINI}/lib/gui.sh"

# Kullanım kılavuzunu ve desteklenen CLI parametrelerini gösterir
kullanim_goster() {
    cat <<'EOF'
Pardus Ağ Tanılama ve İzleme Aracı (netdiag)

Kullanım:
  ./netdiag.sh <parametre> [değer]

Parametreler:
  --bilgi                 Yerel ağ yapılandırmasını (arayüz, IPv4, ağ geçidi, DNS) gösterir.
  --tara                  Hedef listesini analiz eder ve ağ sağlığı değerlendirmesi üretir.
  --portlar               Sistemde dinlenen TCP ve UDP portlarını listeler.
  --rapor                 Tüm kontrolleri çalıştırır ve reports/ dizinine metin raporu kaydeder.
  --tui                   whiptail tabanlı terminal arayüzünü (TUI) başlatır.
  --gui                   Zenity tabanlı grafik arayüzünü (GUI) başlatır.
  --cron-ekle [periyot]   Otomatik raporlamayı crontab'a ekler (varsayılan: saatlik).
                          Hazır değerler: 15dk, 30dk, saatlik, gunluk, haftalik veya "0 * * * *"
  --cron-kaldir           Kayıtlı netdiag cron görevini crontab'tan kaldırır.
  --cron-durum            Aktif netdiag cron zamanlamasını gösterir.
  --yardim                Bu yardım ekranını gösterir.

Örnekler:
  ./netdiag.sh --bilgi
  ./netdiag.sh --tara
  ./netdiag.sh --portlar
  ./netdiag.sh --rapor
  ./netdiag.sh --tui
  ./netdiag.sh --gui
  ./netdiag.sh --cron-ekle saatlik
  ./netdiag.sh --cron-ekle "*/30 * * * *"
  ./netdiag.sh --cron-durum
  ./netdiag.sh --cron-kaldir
EOF
}

# Çalıştırma öncesi bağımlılık ve yapılandırma doğrulamasını gerçekleştirir
on_hazirlik_yap() {
    bagimlilik_kontrol
    hata_kontrol $? "Sistem bağımlılık kontrolü başarısız oldu." || return 1

    ayarlari_yukle "${BETIK_DIZINI}/config/netdiag.conf"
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

    case "$1" in
        --yardim)
            if [[ "$#" -ne 1 ]]; then
                printf '[HATA] --yardim ek parametre kabul etmez.\n\n' >&2
                kullanim_goster >&2
                return 1
            fi
            kullanim_goster
            return 0
            ;;
        --bilgi)
            if [[ "$#" -ne 1 ]]; then
                printf '[HATA] --bilgi ek parametre kabul etmez.\n\n' >&2
                kullanim_goster >&2
                return 1
            fi
            on_hazirlik_yap || return 1
            ag_bilgilerini_getir || return 1
            ;;
        --tara)
            if [[ "$#" -ne 1 ]]; then
                printf '[HATA] --tara ek parametre kabul etmez.\n\n' >&2
                kullanim_goster >&2
                return 1
            fi
            on_hazirlik_yap || return 1
            hedef_analiz_et || return 1
            ag_sagligini_degerlendir || return 1
            ;;
        --portlar)
            if [[ "$#" -ne 1 ]]; then
                printf '[HATA] --portlar ek parametre kabul etmez.\n\n' >&2
                kullanim_goster >&2
                return 1
            fi
            on_hazirlik_yap || return 1
            dinlenen_portlari_listele || return 1
            ;;
        --rapor)
            if [[ "$#" -ne 1 ]]; then
                printf '[HATA] --rapor ek parametre kabul etmez.\n\n' >&2
                kullanim_goster >&2
                return 1
            fi
            on_hazirlik_yap || return 1
            ag_bilgilerini_getir || return 1
            hedef_analiz_et || return 1
            ag_sagligini_degerlendir || return 1
            rapor_olustur || return 1
            ;;
        --tui)
            if [[ "$#" -ne 1 ]]; then
                printf '[HATA] --tui ek parametre kabul etmez.\n\n' >&2
                kullanim_goster >&2
                return 1
            fi
            on_hazirlik_yap || return 1
            tui_baslat || return 1
            ;;
        --gui)
            if [[ "$#" -ne 1 ]]; then
                printf '[HATA] --gui ek parametre kabul etmez.\n\n' >&2
                kullanim_goster >&2
                return 1
            fi
            on_hazirlik_yap || return 1
            gui_baslat || return 1
            ;;
        --cron-ekle)
            if [[ "$#" -gt 2 ]]; then
                printf '[HATA] --cron-ekle en fazla bir periyot değeri alabilir.\n\n' >&2
                kullanim_goster >&2
                return 1
            fi
            ayarlari_yukle "${BETIK_DIZINI}/config/netdiag.conf" || return 1
            cron_gorevi_ekle "${2:-saatlik}" || return 1
            ;;
        --cron-kaldir)
            if [[ "$#" -ne 1 ]]; then
                printf '[HATA] --cron-kaldir ek parametre kabul etmez.\n\n' >&2
                kullanim_goster >&2
                return 1
            fi
            ayarlari_yukle "${BETIK_DIZINI}/config/netdiag.conf" || return 1
            cron_gorevi_kaldir || return 1
            ;;
        --cron-durum)
            if [[ "$#" -ne 1 ]]; then
                printf '[HATA] --cron-durum ek parametre kabul etmez.\n\n' >&2
                kullanim_goster >&2
                return 1
            fi
            ayarlari_yukle "${BETIK_DIZINI}/config/netdiag.conf" || return 1
            cron_durum_goster || return 1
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
