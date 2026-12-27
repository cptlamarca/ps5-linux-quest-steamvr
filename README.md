# Quest 3 / 3S + SteamVR on PS5 Linux

*[Leia em português](README.pt-BR.md)*

One script that applies every fix we needed to get a Quest 3S working with SteamVR (Steam Link) on a PS5 running Linux.

| Symptom | Part | What it does |
|---|---|---|
| Pink / magenta image, or a very blocky one | `color` | Builds a patched RADV (Mesa 26.3.2) and makes **only SteamVR** use it |
| Headset on the cable only charges, or Steam does not find it over USB | `cable` | USB quirk for the Quest and a NetworkManager profile for the cable |
| Stutter when you move your head | `smooth` | Fixed 150 Mb/s, 72 Hz, 100% resolution |
| Worked before, stopped after turning the firewall on | `firewall` | Allows Steam Link in ufw or firewalld, and checks that the rules are really loaded |

## Use

Start SteamVR once, then quit **Steam completely**, and run as your normal user (no `sudo`; it asks for the password when needed):

```bash
git clone https://github.com/cptlamarca/ps5-linux-quest-steamvr.git
cd ps5-linux-quest-steamvr
bash install.sh
```

Then unplug and replug the Quest cable, open Steam and SteamVR, and open Steam Link on the headset.

```bash
bash install.sh --check              # what is active; changes nothing
bash install.sh cable firewall       # only some parts
bash install.sh smooth --rate 120 --hz 80
bash install.sh --test               # encoder colour test (needs ffmpeg with hevc_vulkan)
bash install.sh --undo               # undo everything, or only the parts you name
```

It is safe to run again. The driver build needs an internet connection and a few GB free in `/var/tmp`.

## Tested on

PS5 CFI-1215A, BigLinux (Arch/Manjaro based), kernel `linux-ps5` 7.3.3, Mesa 26.3.2, SteamVR 2.19.7, **Quest 3S**, cable in a rear USB port.

**Not tested:** Quest 3 (its USB IDs may differ, see `lib/root.sh`), other PS5 models, Debian/Ubuntu and Fedora (the package lists are there, but nobody ran them), firewalld, and Steam from Flatpak (not supported). Reports are welcome.

## Details

**Color.** On the PS5 the HEVC encoder corrupts chroma on every P frame: the error matches the encoder reading the reference frame's luma as chroma. H.264 and intra frames are fine. The patch is a workaround, not the real fix: it encodes every HEVC frame as intra, raises the maximum HEVC height to 4096 (SteamVR stacks four views, so the 2304 limit shrank each one to 576 pixels), and turns HRD off so the bitrate is really used. The system driver is not replaced. SteamVR gets the patched one through its launch option, `VK_DRIVER_FILES=… %command%`; other launch options are kept.

**Cable.** Sometimes the headset does not answer when the kernel asks for its USB interface names, and it resets in a loop. The quirk `2833:5013:d,2833:5018:d` tells the kernel not to ask. The network profile uses IPv6 link-local only, because Steam did not find the headset when the cable had IPv4.

**Smooth.** With all-intra video, 200 Mb/s overloaded the headset's decoder and 100 Mb/s looked blocky; 150 was the best balance here. If it stutters, lower `--rate`. In `~/.local/share/Steam/logs/driver_vrlink.txt`, `DecodeSlow` means the bitrate is too high and `AppSlow` means the game is too slow.

**Firewall.** It opens UDP 27031-27036, TCP 27036-27037 and UDP 10400-10401 to the cable and private networks only, and never turns a firewall on. The `linux-ps5` 7.3.3 kernel lacks two modules ufw needs (`xt_hl`, `ip6t_rt`), so the script builds them. After a kernel update, run `bash install.sh firewall` again.

Backups of the Steam files are kept in `~/.local/share/ps5-quest-vr/`. They can contain account data: do not post them.

## License

Scripts: MIT. The Mesa patch follows Mesa's license (MIT). Kernel modules are downloaded from kernel.org (GPL-2.0) and are not part of this repository.

Not affiliated with Sony, Meta or Valve. Investigated and written with the help of Claude Code.
