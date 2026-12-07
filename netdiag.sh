#!/usr/bin/env bash
# Dosya: netdiag.sh
# Görev: Pardus Ağ Tanılama ve İzleme Aracı ana çalıştırılabilir CLI betiği.
# Not  : CLI parametre yönetimi ve kütüphane entegrasyonu sonraki aşamada
#        tamamlanacaktır.

set -o pipefail

# Betiğin bulunduğu kök dizini çalışma dizininden bağımsız olarak belirle
BETIK_DIZINI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export BETIK_DIZINI
