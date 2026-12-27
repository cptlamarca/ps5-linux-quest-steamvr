#!/bin/bash
# Quest 3 / 3S + SteamVR (Steam Link) fixes for Linux on PS5.
# Run as your normal user: bash install.sh        Help: bash install.sh --help
set -uo pipefail
P=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
D=${XDG_DATA_HOME:-$HOME/.local/share}/ps5-quest-vr
MESA=${MESA_VERSION:-26.3.2}; SUM_26_3_2=a517285df253e605b5f5cb3ed600c2b2d44540e32ce46aa118d244bec89b103d
RATE=150; HZ=72; DO=(); MODE=install; FORCE=
case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in pt*) PT=1;; *) PT=;; esac
t(){ if [ -n "$PT" ]; then printf '%s\n' "$1"; else printf '%s\n' "$2"; fi; }
die(){ printf '%s ' "$(t PAREI: STOPPED:)" >&2; t "$1" "$2" >&2; exit 1; }
help(){ t "Uso: bash install.sh [partes] [opções]

Partes (sem nenhuma = todas):
  color      driver de vídeo corrigido (imagem rosa e pixelada) + opção de inicialização do SteamVR
  cable      Quest por cabo USB (só carregando / Steam não acha o Quest)
  smooth     ajustes do SteamVR para movimento suave
  firewall   libera o Steam Link, se houver firewall ligado (não liga nenhum)

Opções:
  --rate N   taxa em Mb/s (padrão 150; abaixe se travar)
  --hz N     taxa de atualização: 72, 80, 90 ou 120 (padrão 72)
  --check    só mostra o que está ativo; não muda nada
  --test     testa a cor do codificador com o driver instalado
  --undo     desfaz (tudo, ou só as partes citadas)
  --force    permite a parte color fora do PS5" "Usage: bash install.sh [parts] [options]

Parts (none = all):
  color      patched video driver (pink / blocky image) + SteamVR launch option
  cable      Quest over USB cable (only charging / Steam does not find it)
  smooth     SteamVR settings for smooth motion
  firewall   allow Steam Link if a firewall is active (never turns one on)

Options:
  --rate N   bitrate in Mb/s (default 150; lower it if it stutters)
  --hz N     refresh rate: 72, 80, 90 or 120 (default 72)
  --check    only show what is active; changes nothing
  --test     test the encoder colours with the installed driver
  --undo     undo (everything, or only the parts given)
  --force    allow the color part on machines that are not a PS5"; }
while [ $# -gt 0 ]; do case "$1" in
  color|cable|smooth|firewall) DO+=("$1");;
  --rate|--hz) case "${2:-}" in ''|*[!0-9]*) die "$1 precisa de um número" "$1 needs a number";; esac; if [ "$1" = --rate ]; then RATE=$2; else HZ=$2; fi; shift;;
  --check|--test|--undo) MODE=${1#--};; --force) FORCE=1;; -h|--help) help; exit 0;;
  *) help >&2; die "opção desconhecida: $1" "unknown option: $1";; esac; shift; done
[ "$RATE" -ge 10 ] && [ "$RATE" -le 500 ] || die "--rate deve ficar entre 10 e 500" "--rate must be between 10 and 500"
case $HZ in 72|80|90|120) ;; *) die "--hz deve ser 72, 80, 90 ou 120" "--hz must be 72, 80, 90 or 120";; esac
[ "$(id -u)" != 0 ] || die "rode sem sudo; o script pede a senha quando precisar" "run without sudo; the script asks for the password when needed"
[ ${#DO[@]} -gt 0 ] || DO=(color cable smooth firewall)
command -v python3 >/dev/null || die "falta o python3" "python3 is missing"
root(){ if [ -t 0 ] || sudo -n true 2>/dev/null; then sudo bash "$P/lib/root.sh" "$@"; elif command -v pkexec >/dev/null; then pkexec bash "$P/lib/root.sh" "$@"; else sudo bash "$P/lib/root.sh" "$@"; fi; }
steam(){ python3 "$P/lib/steam.py" "$@"; }
ps5(){ grep -qi playstation /sys/class/dmi/id/product_name 2>/dev/null; }
FAIL=(); bad(){ FAIL+=("$(t "$1" "$2")"); }

# ---- colour test: flat frames with neutral chroma must keep U = 128 in every frame
colortest(){ # returns 0 ok, 1 wrong, 2 cannot test
  command -v ffmpeg >/dev/null && ffmpeg -hide_banner -encoders 2>/dev/null | grep hevc_vulkan >/dev/null || return 2
  local w u l; w=$(mktemp -d) || return 2
  for l in 110 150; do
    VK_DRIVER_FILES=$D/radeon_icd.json ffmpeg -v error -y -init_hw_device vulkan=vk:0 -filter_hw_device vk -f lavfi \
      -i "color=black:s=1280x640:r=30,format=yuv420p,geq=lum=$l:cb=128:cr=128,format=nv12" -frames:v 6 -vf hwupload -c:v hevc_vulkan -b:v 40M "$w/t.mkv" 2>"$w/log" || { head -3 "$w/log"; rm -rf "$w"; return 2; }
    u=$(ffmpeg -v error -i "$w/t.mkv" -vf signalstats,metadata=print:file=- -f null - | sed -n 's/.*UAVG=//p' | tr '\n' ' '); echo "   Y=$l  U: $u"
    awk -v u="$u" 'BEGIN{n=split(u,a," "); if(n<6) exit 1; for(i=1;i<=n;i++) if(a[i]<126||a[i]>130) exit 1}' || { rm -rf "$w"; return 1; }
  done; rm -rf "$w"; }
showtest(){ [ -s "$D/libvulkan_radeon.so" ] || { t "   o driver ainda não foi instalado" "   the driver is not installed yet"; return 1; }
  colortest; case $? in 0) t "   cor certa em todos os quadros" "   colours are right in every frame";; 1) t "   COR ERRADA: o driver não resolveu neste computador" "   WRONG COLOURS: the driver did not fix this machine"; return 1;;
  *) t "   não deu para testar aqui (precisa de ffmpeg com hevc_vulkan)" "   could not test here (needs ffmpeg with hevc_vulkan)"; return 2;; esac; }

# ---- patched RADV, used by SteamVR only
color(){
  t "== Driver de vídeo (Mesa $MESA + patch)" "== Video driver (Mesa $MESA + patch)"
  ps5 || [ -n "$FORCE" ] || { t "   isto não parece um PS5; pulei (use --force para insistir)" "   this does not look like a PS5; skipped (use --force to insist)"; return 0; }
  local id W src; id="$MESA $(sha256sum "$P/patches/radv-ps5-hevc.patch" | cut -c1-16)"
  if [ -s "$D/libvulkan_radeon.so" ] && [ "$(cat "$D/VERSION" 2>/dev/null)" = "$id" ]; then t "   já instalado" "   already installed"
  else
    root deps || { t "   não consegui instalar as ferramentas de compilação" "   could not install the build tools"; return 1; }
    # not in /tmp: it is RAM on many systems
    W=$(mktemp -d /var/tmp/ps5-quest-vr.XXXXXX) || return 1; trap 'rm -rf "$W"; trap - RETURN' RETURN
    t "   baixando o Mesa..." "   downloading Mesa..."
    curl -fsSL --retry 3 -o "$W/mesa.tar.xz" "https://archive.mesa3d.org/mesa-$MESA.tar.xz" || curl -fsSL --retry 3 -o "$W/mesa.tar.xz" "https://archive.mesa3d.org/older-versions/${MESA%%.*}.x/mesa-$MESA.tar.xz" || { t "   não baixou" "   download failed"; return 1; }
    if [ "$MESA" = 26.3.2 ]; then echo "$SUM_26_3_2  $W/mesa.tar.xz" | sha256sum -c --quiet - || { t "   arquivo diferente do esperado; não vou usar" "   unexpected file contents; not using it"; return 1; }
    else t "   AVISO: só a versão 26.3.2 foi testada" "   WARNING: only version 26.3.2 was tested"; fi
    tar xf "$W/mesa.tar.xz" -C "$W" && src=$W/mesa-$MESA || return 1
    patch -s -p1 -d "$src" < "$P/patches/radv-ps5-hevc.patch" || { t "   o patch não serve nesta versão do Mesa" "   the patch does not apply to this Mesa version"; return 1; }
    t "   compilando (alguns minutos)..." "   building (a few minutes)..."
    ( cd "$src" && meson setup "$W/b" --buildtype=release -Dvulkan-drivers=amd -Dgallium-drivers= -Dllvm=disabled -Dplatforms=x11,wayland -Dglx=disabled \
        -Degl=disabled -Dgbm=disabled -Dopengl=false -Dgles1=disabled -Dgles2=disabled -Dvideo-codecs=all && ninja -C "$W/b" src/amd/vulkan/libvulkan_radeon.so ) >"$W/log" 2>&1 || {
      mkdir -p "$D"; cp "$W/log" "$D/build.log"; tail -15 "$W/log"; t "   não compilou; registro em $D/build.log" "   build failed; log in $D/build.log"; return 1; }
    mkdir -p "$D"; install -s -m755 "$W/b/src/amd/vulkan/libvulkan_radeon.so" "$D/.new" && mv "$D/.new" "$D/libvulkan_radeon.so" || return 1
    python3 - "$D" "$src/include/vulkan/vulkan_core.h" <<'PY' || return 1
import json,re,sys
h=re.search(r'#define VK_HEADER_VERSION (\d+)',open(sys.argv[2]).read())[1]
json.dump({"ICD":{"api_version":"1.4."+h,"library_arch":"64","library_path":sys.argv[1]+"/libvulkan_radeon.so"},"file_format_version":"1.0.1"},open(sys.argv[1]+"/radeon_icd.json","w"),indent=1)
PY
    echo "$id" > "$D/VERSION"; t "   compilado e instalado em $D" "   built and installed in $D"
  fi
  showtest; [ $? != 1 ] || return 1
  steam launch-set "$D/radeon_icd.json"; case $? in 0) t "   opção de inicialização do SteamVR definida" "   SteamVR launch option set";;
    3) t "   FALTA: feche a Steam por completo e rode de novo, ou cole nas opções de inicialização do SteamVR:" "   TO DO: quit Steam completely and run again, or paste this into the SteamVR launch options:"; echo "      VK_DRIVER_FILES=$D/radeon_icd.json %command%"; bad "opção de inicialização (Steam aberta)" "launch option (Steam is running)";;
    *) t "   não achei a Steam deste usuário; cole nas opções de inicialização do SteamVR:" "   Steam not found for this user; paste this into the SteamVR launch options:"; echo "      VK_DRIVER_FILES=$D/radeon_icd.json %command%"; bad "opção de inicialização" "launch option";; esac; }

smooth(){ t "== Suavidade (${RATE} Mb/s, ${HZ} Hz, resolução 100%)" "== Smoothness (${RATE} Mb/s, ${HZ} Hz, 100% resolution)"
  steam settings-set "$RATE" "$HZ"; case $? in 0) t "   pronto" "   done";; 3) t "   FALTA: feche o SteamVR e rode de novo" "   TO DO: quit SteamVR and run again"; return 1;;
    *) t "   ajustes do SteamVR não encontrados: abra o SteamVR uma vez, feche e rode de novo" "   SteamVR settings not found: start SteamVR once, quit it and run again"; return 1;; esac; }
cable(){ t "== Quest por cabo USB" "== Quest over USB cable"; root cable; }
firewall(){ t "== Firewall" "== Firewall"; root firewall; }

check(){
  l(){ if [ "$1" = 0 ]; then printf '  [ok]   '; else printf '  [--]   '; fi; t "$2" "$3"; }
  local q; q=$(cat /sys/module/usbcore/parameters/quirks 2>/dev/null)
  ps5; l $? "é um PS5" "running on a PS5"
  [ -s "$D/libvulkan_radeon.so" ]; l $? "driver corrigido instalado" "patched driver installed"
  steam launch-get "$D/radeon_icd.json"; l $? "SteamVR usa o driver corrigido" "SteamVR uses the patched driver"
  case ",$q," in *,2833:5013:*d*,2833:5018:*d*) true;; *) false;; esac; l $? "ajuste USB do Quest" "Quest USB quirk"
  nmcli -g connection.id con show quest-usb >/dev/null 2>&1; l $? "perfil de rede do cabo" "cable network profile"
  lsusb 2>/dev/null | grep 2833: >/dev/null; l $? "Quest visto na USB agora" "Quest seen on USB right now"
  nmcli -t -f DEVICE,STATE,CONNECTION dev 2>/dev/null | grep ':connected:quest-usb$' >/dev/null; l $? "rede do cabo conectada agora" "cable network connected right now"
  local n; n=$(timeout 15 journalctl -k --since -5min --no-pager 2>/dev/null | grep 'UFW BLOCK' | grep -cE 'DPT=(2703[1-7]|1040[01]) ')
  [ "${n:-0}" = 0 ]; l $? "firewall (ufw) não barrou o Steam Link nos últimos 5 min" "firewall (ufw) did not block Steam Link in the last 5 min"
  t "  Ajustes do SteamVR:" "  SteamVR settings:"; steam settings-get; }

undo(){ local x r=(); for x in "${DO[@]}"; do case $x in
    color) steam launch-unset "$D/radeon_icd.json"; if [ $? = 3 ]; then bad "color: feche a Steam e rode de novo" "color: quit Steam and run again"; else rm -f "$D"/{libvulkan_radeon.so,radeon_icd.json,VERSION,build.log}; t "driver removido" "driver removed"; fi;;
    smooth) steam settings-undo; case $? in 0) t "ajustes do SteamVR de volta" "SteamVR settings restored";; 3) bad "smooth: feche o SteamVR e rode de novo" "smooth: quit SteamVR and run again";; *) t "nenhum ajuste guardado do SteamVR" "no saved SteamVR settings";; esac;;
    *) r+=("$x");; esac; done
  [ ${#r[@]} = 0 ] || root undo "${r[@]}" || bad "parte do sistema" "system part"; }

case $MODE in check) check; exit 0;; test) showtest; exit $?;; undo) undo;;
  *) for x in "${DO[@]}"; do $x || bad "$x" "$x"; done;; esac
echo; if [ ${#FAIL[@]} = 0 ] && [ $MODE = undo ]; then t "Desfeito." "Undone."; elif [ ${#FAIL[@]} = 0 ]; then t "PRONTO. Tire e recoloque o cabo do Quest e abra o SteamVR." "DONE. Unplug and replug the Quest cable, then start SteamVR."
else printf '%s\n' "$(t 'Ficou faltando:' 'Still missing:')"; printf '  - %s\n' "${FAIL[@]}"; exit 1; fi
