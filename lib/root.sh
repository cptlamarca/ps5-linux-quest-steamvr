#!/bin/bash
# System side (root). Called by install.sh: root.sh deps | cable | firewall | undo [cable] [firewall]
set -uo pipefail
export LC_ALL=C.UTF-8
[ "$(id -u)" = 0 ] || { echo "called by install.sh"; exit 1; }
S=/var/lib/ps5-quest-vr
QP=${QUIRKS_FILE:-/sys/module/usbcore/parameters/quirks}; QC=${TMPFILES_CONF:-/etc/tmpfiles.d/quest-usb.conf}
OURS=2833:5013:d,2833:5018:d
PORTS=("27031:27036/udp" "27036:27037/tcp" "10400:10401/udp")      # Steam streaming discovery/transport and SteamVR Steam Link
NETS=(fe80::/10 fd00::/8 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12)   # cable (IPv6 link-local) and home networks only

deps(){
  if command -v pacman >/dev/null; then
    local need=() p; for p in base-devel meson ninja bison flex glslang pkgconf python-mako python-yaml python-packaging libdrm wayland wayland-protocols libx11 libxcb libxshmfence libxrandr xcb-util-keysyms libelf expat zlib zstd systemd-libs curl; do
      pacman -T "$p" >/dev/null 2>&1 || need+=("$p"); done
    [ ${#need[@]} = 0 ] || pacman -S --needed --noconfirm "${need[@]}"
  elif command -v apt-get >/dev/null; then
    apt-get install -y build-essential meson ninja-build bison flex glslang-tools pkg-config python3-mako python3-yaml python3-packaging libdrm-dev libwayland-dev wayland-protocols \
      libwayland-egl-backend-dev libx11-dev libx11-xcb-dev libxcb1-dev libxcb-dri3-dev libxcb-present-dev libxcb-sync-dev libxcb-shm0-dev libxcb-randr0-dev libxcb-xfixes0-dev libxcb-keysyms1-dev \
      libxshmfence-dev libxrandr-dev libelf-dev libexpat1-dev zlib1g-dev libzstd-dev libudev-dev curl xz-utils patch
  elif command -v dnf >/dev/null; then dnf install -y dnf-plugins-core meson ninja-build glslang curl patch && dnf builddep -y mesa
  else echo "   unknown distribution: install the Mesa build dependencies yourself"; for p in meson ninja bison flex glslangValidator pkg-config gcc patch; do command -v $p >/dev/null || { echo "   missing: $p"; return 1; }; done; fi; }

others(){ tr ',' '\n' < "$QP" | grep -vE '^$|^2833:(5013|5018):' | paste -sd, -; }
cable(){
  # The headset sometimes does not answer USB interface string requests and keeps resetting ("only charging").
  # USB_QUIRK_CONFIG_INTF_STRINGS ("d") tells the kernel not to ask. Quirks for other devices are kept.
  local o v; [ -w "$QP" ] || { echo "   kernel without usbcore quirks"; return 1; }
  o=$(others); v=${o:+$o,}$OURS; echo "$v" > "$QP" || return 1; mkdir -p "$(dirname "$QC")"; echo "w $QP - - - - $v" > "$QC"; echo "   USB quirk: $(cat "$QP")"
  # Steam only finds the headset on the cable when the link has IPv6 link-local and no IPv4
  if command -v nmcli >/dev/null; then
    if nmcli -g connection.id con show quest-usb >/dev/null 2>&1; then echo "   network profile quest-usb: already there"
    else nmcli con add type ethernet con-name quest-usb ifname '*' match.interface-name 'en*u*i3' match.driver cdc_ncm connection.autoconnect-priority 50 \
        ipv4.method disabled ipv6.method link-local >/dev/null && echo "   network profile quest-usb: created" || return 1; mkdir -p $S; touch $S/profile; fi
  else echo "   NetworkManager not found: give the Quest interface (driver cdc_ncm) IPv6 link-local only, no IPv4"; return 1; fi; }

# Some PS5 kernels lack two netfilter modules that ufw needs (xt_hl, ip6t_rt); without them ufw loads only part of its rules
modules(){
  local K B V W m need=() o=(); K=$(uname -r); B=/usr/lib/modules/$K/build
  for m in xt_hl ip6t_rt; do modprobe -q $m 2>/dev/null || need+=("$m"); done; modprobe -qa xt_multiport ip6t_REJECT ipt_REJECT xt_LOG 2>/dev/null
  [ ${#need[@]} -gt 0 ] || return 0
  echo "   building missing kernel modules: ${need[*]}"; [ -f "$B/Module.symvers" ] || { echo "   kernel headers for $K not found"; return 1; }
  V=${K%%-*}; V=${V%.0}; W=$(mktemp -d /var/tmp/ps5-quest-fw.XXXXXX) || return 1; trap 'rm -rf "$W"; trap - RETURN' RETURN
  for m in "${need[@]}"; do case $m in xt_hl) f=net/netfilter/xt_hl.c;; *) f=net/ipv6/netfilter/ip6t_rt.c;; esac
    curl -fsSL --retry 3 "https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/plain/$f?h=v$V" -o "$W/$m.c" || { echo "   could not download $f for $V"; return 1; }; done
  echo "obj-m := $(printf '%s.o ' "${need[@]}")" > "$W/Kbuild"
  # linux-ps5 7.3.3 ships an ARM objtool in its headers: build a native one when it does not run
  "$B/tools/objtool/objtool" --help >/dev/null 2>&1; case $? in 126|127) echo "   building objtool from kernel $V (large download)"
    curl -fsSL --retry 3 "https://cdn.kernel.org/pub/linux/kernel/v${V%%.*}.x/linux-$V.tar.xz" | tar xJ -C "$W" "linux-$V/tools" "linux-$V/arch/x86" "linux-$V/scripts" "linux-$V/include" || return 1
    make -s -j"$(nproc)" -C "$W/linux-$V/tools/objtool" SRCARCH=x86 >"$W/log" 2>&1 || { tail -5 "$W/log"; return 1; }; o=(objtool="$W/linux-$V/tools/objtool/objtool");; esac
  make -j"$(nproc)" -C "$B" M="$W" ${o[@]+"${o[@]}"} modules >"$W/log" 2>&1 || { tail -10 "$W/log"; return 1; }
  for m in "${need[@]}"; do case "$(modinfo -F vermagic "$W/$m.ko")" in "$K "*) ;; *) echo "   wrong version in $m"; return 1;; esac; done
  [ -z "${ONLY_BUILD:-}" ] || { mkdir -p "$ONLY_BUILD"; cp "$W"/*.ko "$ONLY_BUILD/"; return 0; }
  for m in "${need[@]}"; do install -Dm644 "$W/$m.ko" "/usr/lib/modules/$K/updates/$m.ko"; mkdir -p $S; echo "$K $m" >> $S/modules; done
  depmod "$K"; for m in "${need[@]}"; do modprobe "$m" || { echo "   the kernel refused $m"; return 1; }; done; }

live(){ $1 -S "$2" 2>/dev/null | grep -- "$3" >/dev/null; }
firewall(){
  local n p x r new=0
  if [ -f /etc/ufw/ufw.conf ] && grep -q '^ENABLED=yes' /etc/ufw/ufw.conf; then
    modules || return 1; mkdir -p $S
    for n in "${NETS[@]}"; do for p in "${PORTS[@]}"; do x=$(ufw allow from "$n" to any port "${p%/*}" proto "${p#*/}" comment 'Steam Link VR') || { echo "$x"; return 1; }
      case $x in *[Ss]kipping*) ;; *) echo "$n ${p%/*} ${p#*/}" >> $S/ufw; new=1;; esac; done; done
    # "ufw enable" does not reload rules when old chains are still there, so check the kernel, not the files
    good(){ live ip6tables ufw6-user-input 27031:27036 && live iptables ufw-user-input 27031:27036 && live ip6tables ufw6-before-input '-i lo -j ACCEPT'; }
    if [ $new = 1 ] || ! good; then ufw --force disable >/dev/null; ufw --force enable >/dev/null; fi
    good || { echo "   ufw did not load the rules"; return 1; }; echo "   ufw: Steam Link allowed (rules are live)"
  elif command -v firewall-cmd >/dev/null && firewall-cmd -q --state 2>/dev/null; then
    for n in "${NETS[@]}"; do for p in "${PORTS[@]}"; do case $n in *:*) x=ipv6;; *) x=ipv4;; esac
      r=${p%/*}; x="rule family=\"$x\" source address=\"$n\" port port=\"${r/:/-}\" protocol=\"${p#*/}\" accept"
      firewall-cmd -q --permanent --query-rich-rule="$x" 2>/dev/null || { firewall-cmd -q --permanent --add-rich-rule="$x" || return 1; mkdir -p $S; echo "$x" >> $S/firewalld; }; done; done
    firewall-cmd -q --reload && echo "   firewalld: Steam Link allowed"
  else echo "   no active ufw or firewalld: nothing to do"; fi; }

undo(){ local x v a b c; for x in "$@"; do case $x in
  cable) v=$(others); echo "$v" > "$QP"; if [ -n "$v" ]; then echo "w $QP - - - - $v" > "$QC"; else rm -f "$QC"; fi
    [ ! -e $S/profile ] || { nmcli con delete quest-usb >/dev/null; rm -f $S/profile; }; echo "USB quirk and cable profile removed";;
  firewall) if [ -s $S/ufw ]; then while read -r a b c; do ufw --force delete allow from "$a" to any port "$b" proto "$c" >/dev/null; done < $S/ufw; rm -f $S/ufw; echo "ufw rules removed"; fi
    if [ -s $S/firewalld ]; then while IFS= read -r a; do firewall-cmd -q --permanent --remove-rich-rule="$a"; done < $S/firewalld; firewall-cmd -q --reload; rm -f $S/firewalld; echo "firewalld rules removed"; fi;;   # the kernel modules stay: ufw needs them
  esac; done; rmdir $S 2>/dev/null; return 0; }

case "${1:-}" in deps|cable|firewall) "$1";; modules) modules;; undo) shift; undo "$@";; *) echo "called by install.sh"; exit 1;; esac
