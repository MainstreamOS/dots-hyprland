#!/usr/bin/env bash
# gpu-config.test.sh — fixture harness for gpu-config.sh detection.
# Run: bash sdata/lib/gpu-config.test.sh   (exit 0 = all green)
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=gpu-config.sh
source "$DIR/gpu-config.sh"

# Drive detection from fixture globals instead of real hardware.
FIX_LSPCI=""; FIX_SYSVENDOR=""; FIX_ESP_MIB=0; FIX_INSTALLED_BRANCH=""
_gpu_lspci_nn()   { printf '%s\n' "$FIX_LSPCI"; }
_gpu_lspci()      { printf '%s\n' "$FIX_LSPCI"; }
_gpu_sys_vendor() { printf '%s' "$FIX_SYSVENDOR"; }
_gpu_esp_mib()    { echo "$FIX_ESP_MIB"; }
_gpu_installed_nvidia_branch() { printf '%s' "$FIX_INSTALLED_BRANCH"; }

FAILS=0; CASES=0
run() { FIX_SYSVENDOR="$2"; FIX_LSPCI="$3"; CASES=$((CASES + 1)); gpu_detect || true; }
chk() { local got="${!2}"; if [[ "$got" != "$3" ]]; then echo "  FAIL [$1] $2: got '$got' want '$3'"; FAILS=$((FAILS + 1)); fi; }
chk_str() { if [[ "$2" != "$3" ]]; then echo "  FAIL [$1]: got '$2' want '$3'"; FAILS=$((FAILS + 1)); fi; }
count() { grep -o "$1" <<<"$2" | wc -l | tr -d '[:space:]'; }

# 1. AMD RDNA2 — modern discrete
run amd-rdna2 "" "03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 22 [Radeon RX 6700 XT] [1002:73df] (rev c1)"
chk amd-rdna2 HAS_AMD true; chk amd-rdna2 HAS_NVIDIA false; chk amd-rdna2 IS_HYBRID false
chk amd-rdna2 AMD_DEC 29663; chk amd-rdna2 IS_OLD_AMD false

# 2. AMD RDNA4 — name override forces modern
run amd-rdna4 "" "03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 48 [Radeon RX 9070 XT] [1002:7550] (rev c0)"
chk amd-rdna4 HAS_AMD true; chk amd-rdna4 AMD_DEC 30032; chk amd-rdna4 IS_OLD_AMD false

# 3. AMD pre-GCN — name regex marks old
run amd-pregcn "" "01:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Caicos [Radeon HD 6450] [1002:6760] (rev 81)"
chk amd-pregcn HAS_AMD true; chk amd-pregcn AMD_DEC 26464; chk amd-pregcn IS_OLD_AMD true

# 4. AMD APU (Renoir) — THE FIX: 4864-5887 exemption keeps it modern
run amd-apu "" "06:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Renoir [Radeon Vega Series / Radeon Vega Mobile Series] [1002:1636] (rev c8)"
chk amd-apu HAS_AMD true; chk amd-apu AMD_DEC 5686; chk amd-apu IS_OLD_AMD false

run amd-krackan "" "c5:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Krackan [Radeon 840M / 860M Graphics] [1002:1114] (rev c1)"
chk amd-krackan HAS_AMD true; chk amd-krackan AMD_DEC 4372; chk amd-krackan IS_OLD_AMD false

# Pre-GCN fusion APUs: ids sit above the 26112 ceiling and the HD 7xxx/8xxx
# names dodge the pre-GCN name regex, so only the id windows catch them.
run amd-llano "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Sumo [Radeon HD 6620G] [1002:9641]"
chk amd-llano HAS_AMD true; chk amd-llano AMD_DEC 38465; chk amd-llano IS_OLD_AMD true
run amd-wrestler "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Wrestler [Radeon HD 7340] [1002:9808]"
chk amd-wrestler AMD_DEC 38920; chk amd-wrestler IS_OLD_AMD true
run amd-trinity "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Trinity [Radeon HD 7660G] [1002:9900]"
chk amd-trinity AMD_DEC 39168; chk amd-trinity IS_OLD_AMD true
run amd-richland "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Richland [Radeon HD 8650G] [1002:990b]"
chk amd-richland AMD_DEC 39179; chk amd-richland IS_OLD_AMD true
run amd-trinity2 "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Trinity 2 [Radeon HD 7520G] [1002:9990]"
chk amd-trinity2 AMD_DEC 39312; chk amd-trinity2 IS_OLD_AMD true
run amd-richland2 "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Richland [Radeon HD 8550D] [1002:999d]"
chk amd-richland2 AMD_DEC 39325; chk amd-richland2 IS_OLD_AMD true

# GCN APUs on the same id pages must stay modern (amdgpu + RADV).
run amd-kaveri "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Kaveri [Radeon R7 Graphics] [1002:1309]"
chk amd-kaveri HAS_AMD true; chk amd-kaveri AMD_DEC 4873; chk amd-kaveri IS_OLD_AMD false
run amd-kabini "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Kabini [Radeon HD 8400 / R3 Series] [1002:9830]"
chk amd-kabini AMD_DEC 38960; chk amd-kabini IS_OLD_AMD false
run amd-mullins "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Mullins [Radeon R4/R5 Graphics] [1002:9851]"
chk amd-mullins AMD_DEC 38993; chk amd-mullins IS_OLD_AMD false
run amd-carrizo "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Wani [Radeon R5/R6/R7 Graphics] [1002:9874]"
chk amd-carrizo AMD_DEC 39028; chk amd-carrizo IS_OLD_AMD false
run amd-stoney "" "00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Stoney [Radeon R2/R3/R4/R5 Graphics] [1002:98e4]"
chk amd-stoney AMD_DEC 39140; chk amd-stoney IS_OLD_AMD false

# A device id holding "3d" is no display device: an F-series CPU beside an
# NVIDIA card stays a single-GPU desktop.
run sata-3d-id "" "00:17.0 SATA controller [0106]: Intel Corporation Tiger Lake-H SATA AHCI Controller [8086:43d2] (rev 11)
01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GA106 [GeForce RTX 3060] [10de:2503] (rev a1)"
chk sata-3d-id HAS_INTEL false; chk sata-3d-id IS_HYBRID false; chk sata-3d-id HAS_NVIDIA true; chk sata-3d-id INTEL_GEN none

# 5-9. NVIDIA generation ladder
run nv-turing "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation TU104 [GeForce RTX 2080] [10de:1e87] (rev a1)"
chk nv-turing HAS_NVIDIA true; chk nv-turing NVIDIA_PCI_DEC 7815; chk nv-turing NVIDIA_GEN turing
run nv-maxwell "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GM204 [GeForce GTX 970] [10de:13c2] (rev a1)"
chk nv-maxwell NVIDIA_PCI_DEC 5058; chk nv-maxwell NVIDIA_GEN maxwell
# Two cards: an RTX 50 one has no driver but the open one, so it settles it from either slot.
NV_1080="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GP104 [GeForce GTX 1080] [10de:1b80] (rev a1)"
NV_5070="0b:00.0 VGA compatible controller [0300]: NVIDIA Corporation GB205 [GeForce RTX 5070] [10de:2f04] (rev a1)"
run nv-1080-and-5070 "" "$NV_1080"$'\n'"$NV_5070"
chk nv-1080-and-5070 NVIDIA_PCI_DEC 12036; chk nv-1080-and-5070 NVIDIA_GEN turing
run nv-5070-and-1080 "" "$NV_5070"$'\n'"$NV_1080"
chk nv-5070-and-1080 NVIDIA_GEN turing
run nv-1080-and-4070 "" "$NV_1080"$'\n'"0b:00.0 VGA compatible controller [0300]: NVIDIA Corporation AD104 [GeForce RTX 4070] [10de:2786] (rev a1)"
chk nv-1080-and-4070 NVIDIA_GEN maxwell
run nv-kepler "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GK208B [GeForce GT 710] [10de:128b] (rev a1)"
chk nv-kepler NVIDIA_PCI_DEC 4747; chk nv-kepler NVIDIA_GEN kepler
run nv-fermi "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GF100 [GeForce GTX 480] [10de:06c0] (rev a3)"
chk nv-fermi NVIDIA_PCI_DEC 1728; chk nv-fermi NVIDIA_GEN fermi
run nv-prefermi "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation G92 [GeForce 8800 GT] [10de:0611] (rev a2)"
chk nv-prefermi NVIDIA_PCI_DEC 1553; chk nv-prefermi NVIDIA_GEN prefermi
# Fermi parts whose IDs sit above GK107 (0x0FC0), and the Kepler parts around them.
run nv-fermi-gf110 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GF110 [GeForce GTX 580] [10de:1080] (rev a1)"
chk nv-fermi-gf110 NVIDIA_GEN fermi
run nv-fermi-gf119 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GF119 [GeForce GT 520] [10de:1040] (rev a1)"
chk nv-fermi-gf119 NVIDIA_GEN fermi
run nv-fermi-gf117 "" "01:00.0 3D controller [0302]: NVIDIA Corporation GF117M [GeForce 610M/710M/810M/820M / GT 620M/625M/630M/720M] [10de:1140] (rev a1)"
chk nv-fermi-gf117 NVIDIA_GEN fermi
run nv-fermi-gf116 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GF116 [GeForce GTX 550 Ti] [10de:1244] (rev a1)"
chk nv-fermi-gf116 NVIDIA_GEN fermi
run nv-fermi-gf114 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GF114 [GeForce GTX 560 Ti] [10de:1200] (rev a1)"
chk nv-fermi-gf114 NVIDIA_GEN fermi
run nv-fermi-gf108 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GF108 [GeForce GT 630] [10de:0f00] (rev a1)"
chk nv-fermi-gf108 NVIDIA_GEN fermi
# Tesla parts whose ids sit above the first Fermi one.
run nv-tesla-gt216 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GT216 [GeForce GT 220] [10de:0a20] (rev a2)"
chk nv-tesla-gt216 NVIDIA_GEN prefermi
run nv-tesla-g98 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation G98 [GeForce 8400 GS Rev. 2] [10de:06e4] (rev a1)"
chk nv-tesla-g98 NVIDIA_GEN prefermi
run nv-tesla-mcp79 "" "03:00.0 VGA compatible controller [0300]: NVIDIA Corporation C79 [GeForce 9400M] [10de:0863] (rev b1)"
chk nv-tesla-mcp79 NVIDIA_GEN prefermi
run nv-tesla-gt215 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GT215 [GeForce GT 240] [10de:0ca3] (rev a2)"
chk nv-tesla-gt215 NVIDIA_GEN prefermi
run nv-tesla-gt218 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GT218 [GeForce 405] [10de:10c5] (rev a2)"
chk nv-tesla-gt218 NVIDIA_GEN prefermi
run nv-kepler-gk107 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GK107 [GeForce GT 640] [10de:0fc1] (rev a1)"
chk nv-kepler-gk107 NVIDIA_GEN kepler
run nv-kepler-gk110 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GK110 [GeForce GTX 780] [10de:1004] (rev a1)"
chk nv-kepler-gk110 NVIDIA_GEN kepler
run nv-kepler-gk104 "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GK104 [GeForce GTX 680] [10de:1180] (rev a1)"
chk nv-kepler-gk104 NVIDIA_GEN kepler
# The display ID must come from a display line even when another NVIDIA device lists first.
run nv-audio-first "" "00:1f.0 Audio device [0403]: NVIDIA Corporation GP107GL High Definition Audio Controller [10de:0fb9] (rev a1)
01:00.0 VGA compatible controller [0300]: NVIDIA Corporation TU116 [GeForce GTX 1660] [10de:2184] (rev a1)"
chk nv-audio-first NVIDIA_GEN turing

# 10-12. Intel generation ladder — xe (Gen12+), modern (Gen8-11), legacy (Gen4-7.5)
run intel-arc "" "03:00.0 VGA compatible controller [0300]: Intel Corporation DG2 [Arc A770] [8086:56a0] (rev 08)"
chk intel-arc HAS_INTEL true; chk intel-arc INTEL_GEN xe
run intel-alderlake "" "00:02.0 VGA compatible controller [0300]: Intel Corporation AlderLake-S GT1 [UHD Graphics 770] [8086:4680] (rev 0c)"
chk intel-alderlake HAS_INTEL true; chk intel-alderlake INTEL_GEN xe
run intel-presb "" "00:02.0 VGA compatible controller [0300]: Intel Corporation Core Processor Integrated Graphics Controller [8086:0042] (rev 12)"
chk intel-presb HAS_INTEL true; chk intel-presb INTEL_GEN legacy

run intel-tigerlake "" "00:02.0 VGA compatible controller [0300]: Intel Corporation TigerLake-LP GT2 [Iris Xe Graphics] [8086:9a49] (rev 01)"
chk intel-tigerlake INTEL_GEN xe
run intel-battlemage "" "03:00.0 VGA compatible controller [0300]: Intel Corporation Battlemage G21 [Arc B580] [8086:e20b] (rev 05)"
chk intel-battlemage INTEL_GEN xe
run intel-lunarlake "" "00:02.0 VGA compatible controller [0300]: Intel Corporation Lunar Lake [Intel Graphics] [8086:64a0] (rev 04)"
chk intel-lunarlake INTEL_GEN xe
run intel-dg1 "" "03:00.0 VGA compatible controller [0300]: Intel Corporation DG1 [Iris Xe MAX Graphics] [8086:4905]"
chk intel-dg1 INTEL_GEN xe

# Gen9/Gen11 stay 'modern': iHD VA-API, but no OpenCL (upstream legacy1 only).
run intel-skylake "" "00:02.0 VGA compatible controller [0300]: Intel Corporation HD Graphics 530 [8086:1912] (rev 06)"
chk intel-skylake INTEL_GEN modern
run intel-broadwell "" "00:02.0 VGA compatible controller [0300]: Intel Corporation HD Graphics 5500 [8086:1616] (rev 09)"
chk intel-broadwell INTEL_GEN modern
run intel-icelake "" "00:02.0 VGA compatible controller [0300]: Intel Corporation Iris Plus Graphics G7 [8086:8a52] (rev 07)"
chk intel-icelake INTEL_GEN modern
run intel-cherryview "" "00:02.0 VGA compatible controller [0300]: Intel Corporation Atom/Celeron/Pentium Processor Graphics [8086:22b0] (rev 21)"
chk intel-cherryview INTEL_GEN modern
run intel-cometlake "" "00:02.0 VGA compatible controller [0300]: Intel Corporation CometLake-U GT2 [UHD Graphics] [8086:9b41] (rev 02)"
chk intel-cometlake INTEL_GEN modern
run intel-elkhartlake "" "00:02.0 VGA compatible controller [0300]: Intel Corporation JasperLake [UHD Graphics] [8086:4e61] (rev 01)"
chk intel-elkhartlake INTEL_GEN modern
# Unrecognised id must fall to the safe middle tier, not to legacy.
run intel-unknown "" "00:02.0 VGA compatible controller [0300]: Intel Corporation Device [8086:ff01] (rev 01)"
chk intel-unknown INTEL_GEN modern

run intel-haswell "" "00:02.0 VGA compatible controller [0300]: Intel Corporation Haswell-ULT Integrated Graphics Controller [8086:0a16] (rev 09)"
chk intel-haswell INTEL_GEN legacy
run intel-sandybridge "" "00:02.0 VGA compatible controller [0300]: Intel Corporation 2nd Generation Core Processor Family Integrated Graphics Controller [8086:0116] (rev 09)"
chk intel-sandybridge INTEL_GEN legacy
run intel-g45 "" "00:02.0 VGA compatible controller [0300]: Intel Corporation 4 Series Chipset Integrated Graphics Controller [8086:2e32] (rev 03)"
chk intel-g45 INTEL_GEN legacy
run intel-gm965 "" "00:02.0 VGA compatible controller [0300]: Intel Corporation Mobile GM965/GL960 Integrated Graphics Controller [8086:2a02] (rev 0c)"
chk intel-gm965 INTEL_GEN legacy

# No Intel present -> INTEL_GEN stays 'none'.
run intel-absent "" "03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 22 [Radeon RX 6700 XT] [1002:73df] (rev c1)"
chk intel-absent HAS_INTEL false; chk intel-absent INTEL_GEN none

# 13. Hybrid NVIDIA + Intel (laptop; dGPU shows as 3D controller)
run hybrid-nv-intel "" "00:02.0 VGA compatible controller [0300]: Intel Corporation TigerLake-H GT1 [UHD Graphics] [8086:9a60] (rev 01)
01:00.0 3D controller [0302]: NVIDIA Corporation GA106M [GeForce RTX 3060 Mobile] [10de:2503] (rev a1)"
chk hybrid-nv-intel HAS_NVIDIA true; chk hybrid-nv-intel HAS_INTEL true; chk hybrid-nv-intel HAS_AMD false
chk hybrid-nv-intel IS_HYBRID true; chk hybrid-nv-intel NVIDIA_GEN turing
chk hybrid-nv-intel INTEL_GEN xe

# 14. Hybrid NVIDIA + AMD
run hybrid-nv-amd "" "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation TU106 [GeForce RTX 2070] [10de:1f02] (rev a1)
03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 23 [Radeon RX 6600] [1002:73ff] (rev c7)"
chk hybrid-nv-amd HAS_NVIDIA true; chk hybrid-nv-amd HAS_AMD true; chk hybrid-nv-amd IS_HYBRID true
chk hybrid-nv-amd NVIDIA_GEN turing; chk hybrid-nv-amd IS_OLD_AMD false

# 15. VM (QEMU std VGA — no recognized vendor, IS_VM via DMI)
run vm-qemu "QEMU Standard PC (Q35 + ICH9, 2009)" "00:01.0 VGA compatible controller [0300]: Device [1234:1111] (rev 02)"
chk vm-qemu IS_VM true; chk vm-qemu HAS_NVIDIA false; chk vm-qemu HAS_AMD false; chk vm-qemu HAS_INTEL false

# ── cmdline writer (canonical content + idempotency + key dedup) ────────────
export GPU_SUDO=""
CMDTMP="$(mktemp -d)"; export KERNEL_CMDLINE="$CMDTMP/cmdline"; : > "$KERNEL_CMDLINE"
EXP_BASE='root=PARTUUID=abc-123 rootflags=subvol=@ rw rootfstype=btrfs zswap.enabled=0 quiet splash rd.udev.log_level=3 vt.global_cursor_default=0 consoleblank=0 nowatchdog nmi_watchdog=0'
chk_str cmdline-base-tokens "$(gpu_base_cmdline_tokens 'root=PARTUUID=abc-123' '/@')" "$EXP_BASE"
chk_str cmdline-base-ext4 "$(gpu_base_cmdline_tokens 'root=PARTUUID=abc-123' '/' ext4)" 'root=PARTUUID=abc-123 rw rootfstype=ext4 zswap.enabled=0 quiet splash rd.udev.log_level=3 vt.global_cursor_default=0 consoleblank=0 nowatchdog nmi_watchdog=0'
chk_str cmdline-base-btrfs-toplevel "$(gpu_base_cmdline_tokens 'root=PARTUUID=abc-123' '/' btrfs)" 'root=PARTUUID=abc-123 rw rootfstype=btrfs zswap.enabled=0 quiet splash rd.udev.log_level=3 vt.global_cursor_default=0 consoleblank=0 nowatchdog nmi_watchdog=0'
chk_str cmdline-base-three-args "$(gpu_base_cmdline_tokens 'root=PARTUUID=abc-123' '/@' btrfs)" "$EXP_BASE"
cmdline_upsert $(gpu_base_cmdline_tokens 'root=PARTUUID=abc-123' '/@'); CASES=$((CASES + 1))
chk_str cmdline-seed "$(cat "$KERNEL_CMDLINE")" "$EXP_BASE"
cmdline_upsert $(gpu_base_cmdline_tokens 'root=PARTUUID=abc-123' '/@'); CASES=$((CASES + 1))
chk_str cmdline-idempotent "$(cat "$KERNEL_CMDLINE")" "$EXP_BASE"
cmdline_upsert amdgpu.modeset=1 quiet; CASES=$((CASES + 1)); g="$(cat "$KERNEL_CMDLINE")"
chk_str cmdline-quiet-once "$(count '\bquiet\b' "$g")" "1"
chk_str cmdline-amdgpu-added "$( [[ "$g" == *"amdgpu.modeset=1"* ]] && echo yes || echo no )" "yes"
cmdline_upsert rd.udev.log_level=0; CASES=$((CASES + 1)); g="$(cat "$KERNEL_CMDLINE")"
chk_str cmdline-key-once "$(count 'rd\.udev\.log_level=' "$g")" "1"
chk_str cmdline-new-value "$( [[ "$g" == *"rd.udev.log_level=0"* ]] && echo yes || echo no )" "yes"

# The seed when there is no cmdline file yet: this system's own limine entry,
# else the running command line.
_gpu_proc_cmdline() { printf '%s\n' "${RUNNING_CMDLINE:-BOOT_IMAGE=/vmlinuz-linux root=UUID=running rw initrd=\initramfs.img quiet}"; }
seeded() { rm -f "$CMDTMP/seeded"; KERNEL_CMDLINE="$CMDTMP/seeded" LIMINE_CONF="$CMDTMP/limine.conf" cmdline_upsert splash; cat "$CMDTMP/seeded"; }
ENC_CMDLINE='cryptdevice=PARTUUID=abcd:root:allow-discards root=/dev/mapper/root console=ttyS0,115200n8'
printf '  cmdline: %s\n' "$ENC_CMDLINE" > "$CMDTMP/limine.conf"
chk_str cmdline-foreign-limine-only "$(seeded)" "root=UUID=running rw quiet splash"
chk_str cmdline-encrypted-limine-seed "$(RUNNING_CMDLINE="$ENC_CMDLINE quiet" seeded)" "$ENC_CMDLINE splash"
printf 'timeout: 3\ndefault_entry: 2\n' > "$CMDTMP/limine.conf"
chk_str cmdline-limine-header-only "$(seeded)" "root=UUID=running rw quiet splash"
printf '/Other\n  cmdline: root=UUID=other cryptdevice=UUID=x:other\n/Mainstream\n  cmdline: root=UUID=running rw console=ttyS0\n' > "$CMDTMP/limine.conf"
chk_str cmdline-limine-shared-esp "$(seeded)" "root=UUID=running rw console=ttyS0 splash"
printf '/Other\n  cmdline: root=UUID=running rw rootflags=subvol=@other\r\n/Mainstream\n  cmdline: root=UUID=running rw rootflags=subvol=@ console=ttyS0\r\n' > "$CMDTMP/limine.conf"
chk_str cmdline-limine-subvolume "$(RUNNING_CMDLINE='root=UUID=running rw rootflags=subvol=@ quiet' seeded)" "root=UUID=running rw rootflags=subvol=@ console=ttyS0 splash"
chk_str cmdline-limine-foreign-subvolume "$(RUNNING_CMDLINE='root=UUID=running rw rootflags=subvol=@third quiet' seeded)" "root=UUID=running rw rootflags=subvol=@third quiet splash"
printf 'cmdline: root=UUID=running rw quiet\ncmdline: root=UUID=running rw debug\n' > "$CMDTMP/limine.conf"
chk_str cmdline-limine-ambiguous "$(seeded)" "root=UUID=running rw quiet splash"
rm -f "$CMDTMP/limine.conf"
chk_str cmdline-no-limine "$(seeded)" "root=UUID=running rw quiet splash"
CASES=$((CASES + 8))

# Comment lines stay comments, and a token is never matched against files.
printf '# managed by me\nroot=UUID=abc rw ip=[12]\n' > "$CMDTMP/commented"
( cd "$CMDTMP" && touch ip=1 && KERNEL_CMDLINE="$CMDTMP/commented" cmdline_upsert splash ); CASES=$((CASES + 1))
chk_str cmdline-comment-kept "$(cat "$CMDTMP/commented")" $'# managed by me\nroot=UUID=abc rw ip=[12] splash'
KERNEL_CMDLINE="$CMDTMP/commented" cmdline_remove splash; CASES=$((CASES + 1))
chk_str cmdline-remove-keeps-comment "$(cat "$CMDTMP/commented")" $'# managed by me\nroot=UUID=abc rw ip=[12]'
rm -rf "$CMDTMP"

# ── modprobe / mkinitcpio MODULES + HOOKS / hypr env writers ────────────────
WTMP="$(mktemp -d)"; export MODPROBE_DIR="$WTMP/modprobe.d" MKINITCPIO_CONF="$WTMP/mkinitcpio.conf"
NVIDIA_GEN=turing; write_modprobe_conf nvidia; CASES=$((CASES + 1))
chk_str modprobe-nvidia "$(cat "$MODPROBE_DIR/nvidia.conf")" "$(printf 'options nvidia-drm modeset=1 fbdev=1')"
NVIDIA_GEN=kepler; write_modprobe_conf nvidia; CASES=$((CASES + 1))
chk_str modprobe-nvidia-legacy "$(cat "$MODPROBE_DIR/nvidia.conf")" "$(printf 'options nvidia-drm modeset=1\noptions nvidia NVreg_PreserveVideoMemoryAllocations=1\noptions nvidia NVreg_TemporaryFilePath=/var/tmp')"
write_modprobe_conf amd; CASES=$((CASES + 1))
chk_str modprobe-amd "$(cat "$MODPROBE_DIR/amdgpu.conf")" "$(printf 'options amdgpu si_support=1\noptions amdgpu cik_support=1\noptions radeon si_support=0\noptions radeon cik_support=0')"

printf 'MODULES=()\nHOOKS=(base systemd plymouth autodetect kms keyboard block filesystems fsck)\n' > "$MKINITCPIO_CONF"
mkinitcpio_add_modules i915; CASES=$((CASES + 1))
mkinitcpio_add_modules nvidia nvidia_modeset nvidia_uvm nvidia_drm
mkinitcpio_add_modules i915   # idempotent — already present
MODLINE="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str mkinitcpio-modules "$MODLINE" "MODULES=(nvidia_drm nvidia_uvm nvidia_modeset nvidia i915 )"
chk_str mkinitcpio-i915-once "$(count '\bi915\b' "$MODLINE")" "1"
mkinitcpio_remove_hook kms; CASES=$((CASES + 1))
HOOKLINE="$(grep '^HOOKS=' "$MKINITCPIO_CONF")"
chk_str mkinitcpio-kms-removed "$( [[ "$HOOKLINE" == *" kms "* ]] && echo present || echo gone )" "gone"
chk_str mkinitcpio-hooks-intact "$( [[ "$HOOKLINE" == *"plymouth"* && "$HOOKLINE" == *"filesystems"* ]] && echo yes || echo no )" "yes"

ENVHOME="$WTMP/home"; mkdir -p "$ENVHOME/.config/hypr/custom"; : > "$ENVHOME/.config/hypr/custom/env.lua"
hypr_env_upsert "$ENVHOME" LIBVA_DRIVER_NAME nvidia; CASES=$((CASES + 1))
hypr_env_upsert "$ENVHOME" LIBVA_DRIVER_NAME nvidia   # idempotent
chk_str env-line "$(cat "$ENVHOME/.config/hypr/custom/env.lua")" 'hl.env("LIBVA_DRIVER_NAME", "nvidia")'
hypr_env_upsert "$WTMP/nonexistent" KEY val; rc=$?; CASES=$((CASES + 1))
chk_str env-absent-skip "$rc" "0"

: > "$ENVHOME/.config/hypr/custom/general.lua"
CURSOR_LINE='hl.config({ cursor = { no_hardware_cursors = true } })'
hypr_config_upsert "$ENVHOME" no_hardware_cursors "$CURSOR_LINE"; CASES=$((CASES + 1))
hypr_config_upsert "$ENVHOME" no_hardware_cursors "$CURSOR_LINE"
chk_str cursor-line "$(grep -c 'no_hardware_cursors = true' "$ENVHOME/.config/hypr/custom/general.lua")" "1"
hypr_config_upsert "$WTMP/nonexistent" no_hardware_cursors "$CURSOR_LINE"; rc=$?; CASES=$((CASES + 1))
chk_str cursor-absent-skip "$rc" "0"
rm -rf "$WTMP"

# ── NVIDIA env / services / early-KMS / hypridle / breadcrumb ────────────────
NTMP="$(mktemp -d)"; export MKINITCPIO_CONF="$NTMP/mkinitcpio.conf"
NVHOME="$NTMP/home"; mkdir -p "$NVHOME/.config/hypr/custom"
# A desktop, where NVIDIA drives the display, until a test below mocks a hybrid; never the machine running this.
export GPU_PCI_DEVICES_PATH="$NTMP/no-pci-devices"

NVIDIA_GEN=turing; : > "$NVHOME/.config/hypr/custom/env.lua"; : > "$NVHOME/.config/hypr/custom/general.lua"; nvidia_write_env "$NVHOME"; CASES=$((CASES + 1))
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
GL="$(cat "$NVHOME/.config/hypr/custom/general.lua")"
chk_str env-turing-no-nvd "$( [[ "$EL" == *'NVD_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str env-turing-no-libva "$( [[ "$EL" == *'LIBVA_DRIVER_NAME'* ]] && echo present || echo absent )" "absent"
chk_str env-turing-no-gbm "$( [[ "$EL" == *'GBM_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str env-no-wlr-cursor "$( [[ "$EL" == *'WLR_NO_HARDWARE_CURSORS'* ]] && echo present || echo absent )" "absent"
chk_str env-turing-no-glx "$( [[ "$EL" == *'__GLX_VENDOR_LIBRARY_NAME'* ]] && echo present || echo absent )" "absent"
chk_str env-turing-no-qs-hint "$( [[ "$EL" == *'QS_DISABLE_DMABUF'* ]] && echo present || echo absent )" "absent"
chk_str cursor-no-hw "$( [[ "$GL" == *'no_hardware_cursors = true'* ]] && echo yes || echo no )" "yes"
chk_str anti-flicker "$( [[ "$GL" == *'nvidia_anti_flicker = true'* ]] && echo yes || echo no )" "yes"
NVIDIA_GEN=kepler; : > "$NVHOME/.config/hypr/custom/env.lua"; : > "$NVHOME/.config/hypr/custom/general.lua"; nvidia_write_env "$NVHOME"; CASES=$((CASES + 1))
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
chk_str env-kepler-no-nvd "$( [[ "$EL" == *'NVD_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str env-kepler-no-libva "$( [[ "$EL" == *'LIBVA_DRIVER_NAME'* ]] && echo present || echo absent )" "absent"
chk_str env-kepler-no-gbm "$( [[ "$EL" == *'GBM_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str env-kepler-no-glx "$( [[ "$EL" == *'__GLX_VENDOR_LIBRARY_NAME'* ]] && echo present || echo absent )" "absent"

NVIDIA_GEN=maxwell; : > "$NVHOME/.config/hypr/custom/env.lua"; : > "$NVHOME/.config/hypr/custom/general.lua"; nvidia_write_env "$NVHOME"; CASES=$((CASES + 1))
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
chk_str env-maxwell-no-nvd "$( [[ "$EL" == *'NVD_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str env-maxwell-qs-hint "$( [[ "$EL" == *'QS_DISABLE_DMABUF'* ]] && echo yes || echo no )" "yes"

printf 'hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")\nhl.env("WLR_NO_HARDWARE_CURSORS", "1")\n' > "$NVHOME/.config/hypr/custom/env.lua"
NVIDIA_GEN=turing; nvidia_write_env "$NVHOME"; CASES=$((CASES + 1))
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
chk_str retire-glx "$( [[ "$EL" == *'__GLX_VENDOR_LIBRARY_NAME'* ]] && echo present || echo absent )" "absent"
chk_str retire-wlr "$( [[ "$EL" == *'WLR_NO_HARDWARE_CURSORS'* ]] && echo present || echo absent )" "absent"

# Desktop, hybrid Optimus, and MUX/G-Sync tests:
# LIBVA_DRIVER_NAME=nvidia, GBM_BACKEND=nvidia-drm, and NVD_BACKEND=direct are
# never written and are always retired on every NVIDIA topology, while custom
# user values (e.g. LIBVA_DRIVER_NAME=iHD, NVD_BACKEND=egl) are preserved.
MOCK_PCI="$NTMP/pci_devices"; mkdir -p "$MOCK_PCI"
export GPU_PCI_DEVICES_PATH="$MOCK_PCI"

# Test 1: Desktop with NVIDIA boot_vga=1
mkdir -p "$MOCK_PCI/0000:01:00.0"
echo "0x030000" > "$MOCK_PCI/0000:01:00.0/class"
echo "0x10de" > "$MOCK_PCI/0000:01:00.0/vendor"
echo "1" > "$MOCK_PCI/0000:01:00.0/boot_vga"
chk_str dgpu-is-display "$(nvidia_is_display_gpu && echo yes || echo no)" "yes"
printf 'hl.env("LIBVA_DRIVER_NAME", "nvidia")\nhl.env("GBM_BACKEND", "nvidia-drm")\nhl.env("NVD_BACKEND", "direct")\nhl.env("NVD_BACKEND", "egl")\n' > "$NVHOME/.config/hypr/custom/env.lua"
NVIDIA_GEN=turing; nvidia_write_env "$NVHOME"; CASES=$((CASES + 2))
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
chk_str dgpu-retire-libva "$( [[ "$EL" == *'LIBVA_DRIVER_NAME'* ]] && echo present || echo absent )" "absent"
chk_str dgpu-retire-gbm "$( [[ "$EL" == *'GBM_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str dgpu-retire-nvd-direct "$( [[ "$EL" == *'"direct"'* ]] && echo present || echo absent )" "absent"
chk_str dgpu-keeps-user-nvd "$( [[ "$EL" == *'hl.env("NVD_BACKEND", "egl")'* ]] && echo present || echo absent )" "present"

# Test 2: Hybrid laptop with Intel boot_vga=1 and NVIDIA offload boot_vga=0
mkdir -p "$MOCK_PCI/0000:00:02.0"
echo "0x030000" > "$MOCK_PCI/0000:00:02.0/class"
echo "0x8086" > "$MOCK_PCI/0000:00:02.0/vendor"
echo "1" > "$MOCK_PCI/0000:00:02.0/boot_vga"
echo "0" > "$MOCK_PCI/0000:01:00.0/boot_vga"
chk_str hybrid-not-display "$(nvidia_is_display_gpu && echo yes || echo no)" "no"
printf 'hl.env("LIBVA_DRIVER_NAME", "nvidia")\nhl.env("GBM_BACKEND", "nvidia-drm")\nhl.env("NVD_BACKEND", "direct")\nhl.env("LIBVA_DRIVER_NAME", "iHD")\n' > "$NVHOME/.config/hypr/custom/env.lua"
NVIDIA_GEN=turing; nvidia_write_env "$NVHOME"; CASES=$((CASES + 2))
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
chk_str hybrid-retire-libva-nv "$( [[ "$EL" == *'"nvidia"'* ]] && echo present || echo absent )" "absent"
chk_str hybrid-keeps-user-libva "$( [[ "$EL" == *'hl.env("LIBVA_DRIVER_NAME", "iHD")'* ]] && echo present || echo absent )" "present"
chk_str hybrid-retire-gbm "$( [[ "$EL" == *'GBM_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str hybrid-retire-nvd "$( [[ "$EL" == *'NVD_BACKEND'* ]] && echo present || echo absent )" "absent"

# Test 3: MUX / G-Sync laptop (Intel boot_vga=0, NVIDIA boot_vga=1 — e.g. Alienware m17 R3)
echo "0" > "$MOCK_PCI/0000:00:02.0/boot_vga"
echo "1" > "$MOCK_PCI/0000:01:00.0/boot_vga"
chk_str mux-is-display "$(nvidia_is_display_gpu && echo yes || echo no)" "yes"
printf 'hl.env("LIBVA_DRIVER_NAME", "nvidia")\nhl.env("GBM_BACKEND", "nvidia-drm")\nhl.env("NVD_BACKEND", "direct")\nhl.env("LIBVA_DRIVER_NAME", "iHD")\nhl.env("NVD_BACKEND", "egl")\n' > "$NVHOME/.config/hypr/custom/env.lua"
NVIDIA_GEN=turing; nvidia_write_env "$NVHOME"; CASES=$((CASES + 2))
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
chk_str mux-retire-libva-nv "$( [[ "$EL" == *'"nvidia"'* ]] && echo present || echo absent )" "absent"
chk_str mux-retire-gbm "$( [[ "$EL" == *'GBM_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str mux-retire-nvd-direct "$( [[ "$EL" == *'"direct"'* ]] && echo present || echo absent )" "absent"
chk_str mux-keeps-user-libva "$( [[ "$EL" == *'hl.env("LIBVA_DRIVER_NAME", "iHD")'* ]] && echo present || echo absent )" "present"
chk_str mux-keeps-user-nvd "$( [[ "$EL" == *'hl.env("NVD_BACKEND", "egl")'* ]] && echo present || echo absent )" "present"

# Test 4: nvidia_is_display_gpu DRM tiebreaker when boot_vga is ambiguous (both 0 or both 1)
echo "0" > "$MOCK_PCI/0000:00:02.0/boot_vga"
echo "0" > "$MOCK_PCI/0000:01:00.0/boot_vga"
MOCK_DRM="$NTMP/drm-sysfs"; mkdir -p "$MOCK_DRM/card0/device" "$MOCK_DRM/card1/device" "$MOCK_DRM/card0-eDP-1" "$MOCK_DRM/card1-DP-1"
echo "0x8086" > "$MOCK_DRM/card0/device/vendor"
echo "0x10de" > "$MOCK_DRM/card1/device/vendor"
echo "connected" > "$MOCK_DRM/card0-eDP-1/status"
echo "disconnected" > "$MOCK_DRM/card1-DP-1/status"
export GPU_DRM_PATH="$MOCK_DRM"
chk_str drm-tiebreak-both0-igpu "$(nvidia_is_display_gpu && echo yes || echo no)" "no"; CASES=$((CASES + 1))
echo "1" > "$MOCK_PCI/0000:00:02.0/boot_vga"
echo "1" > "$MOCK_PCI/0000:01:00.0/boot_vga"
chk_str drm-tiebreak-both1-igpu "$(nvidia_is_display_gpu && echo yes || echo no)" "no"; CASES=$((CASES + 1))
echo "connected" > "$MOCK_DRM/card1-DP-1/status"
chk_str drm-tiebreak-dgpu "$(nvidia_is_display_gpu && echo yes || echo no)" "yes"; CASES=$((CASES + 1))
unset GPU_DRM_PATH; rm -rf "$MOCK_DRM"

# Test 5: nvidia_retire_offload_env quote, spacing, semicolon, and trailing-comment variants
cat > "$NVHOME/.config/hypr/custom/env.lua" <<'ENVEOF'
hl.env("LIBVA_DRIVER_NAME", "nvidia")
hl.env('LIBVA_DRIVER_NAME', 'nvidia')
  hl.env ( "LIBVA_DRIVER_NAME" , 'nvidia' )  -- old mainstream line
hl.env("GBM_BACKEND","nvidia-drm"); -- trailing comment
	hl.env( 'GBM_BACKEND' , "nvidia-drm" )
hl.env('NVD_BACKEND', 'direct') -- direct backend
-- hl.env("LIBVA_DRIVER_NAME", "nvidia")
hl.env("LIBVA_DRIVER_NAME", "iHD")
hl.env('LIBVA_DRIVER_NAME', 'i965') -- custom user comment
hl.env("GBM_BACKEND", "dri")
hl.env("NVD_BACKEND", "egl")
hl.env("EDITOR", "vim")
ENVEOF
chk_str retire-detect-before "$(nvidia_has_offload_env "$NVHOME" && echo yes || echo no)" "yes"
nvidia_retire_offload_env "$NVHOME"; CASES=$((CASES + 2))
chk_str retire-detect-after "$(nvidia_has_offload_env "$NVHOME" && echo yes || echo no)" "no"
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
chk_str retire-var-no-nv-libva "$(grep -cE '^[[:space:]]*hl\.env.*LIBVA_DRIVER_NAME.*nvidia' <<<"$EL" || true)" "0"
chk_str retire-var-no-nv-gbm "$(grep -cE '^[[:space:]]*hl\.env.*GBM_BACKEND.*nvidia-drm' <<<"$EL" || true)" "0"
chk_str retire-var-no-nv-nvd "$(grep -cE '^[[:space:]]*hl\.env.*NVD_BACKEND.*direct' <<<"$EL" || true)" "0"
chk_str retire-var-keeps-commented "$( [[ "$EL" == *'-- hl.env("LIBVA_DRIVER_NAME", "nvidia")'* ]] && echo present || echo absent )" "present"
chk_str retire-var-keeps-ihd "$( [[ "$EL" == *'hl.env("LIBVA_DRIVER_NAME", "iHD")'* ]] && echo present || echo absent )" "present"
chk_str retire-var-keeps-i965 "$( [[ "$EL" == *"hl.env('LIBVA_DRIVER_NAME', 'i965') -- custom user comment"* ]] && echo present || echo absent )" "present"
chk_str retire-var-keeps-dri "$( [[ "$EL" == *'hl.env("GBM_BACKEND", "dri")'* ]] && echo present || echo absent )" "present"
chk_str retire-var-keeps-egl "$( [[ "$EL" == *'hl.env("NVD_BACKEND", "egl")'* ]] && echo present || echo absent )" "present"
chk_str retire-var-keeps-editor "$( [[ "$EL" == *'hl.env("EDITOR", "vim")'* ]] && echo present || echo absent )" "present"

# Test 6: migrate_hybrid_nvidia_env (DRY_RUN, unconditional removal on MUX/desktop,
# caller-shell exp_note_relogin on actual change, no relogin when nothing changed)
MIG_REPO="$(cd "$DIR/../.." && pwd)"
OLD_HOME="$HOME"; HOME="$NVHOME"
OLD_XDG_SET="${XDG_CONFIG_HOME+set}"; OLD_XDG="${XDG_CONFIG_HOME-}"
XDG_CONFIG_HOME="$NVHOME/.config"
# Simulate MUX/desktop where nvidia_is_display_gpu returns 0 — migration must STILL run.
echo "0" > "$MOCK_PCI/0000:00:02.0/boot_vga"
echo "1" > "$MOCK_PCI/0000:01:00.0/boot_vga"
declare -A EXP_RELOGIN_REASONS=()
exp_note_relogin() { EXP_RELOGIN_REASONS["$1"]=1; }

# 6a. DRY_RUN=true with only custom values -> silent, untouched, no relogin in caller shell
printf 'hl.env("LIBVA_DRIVER_NAME", "iHD")\nhl.env("NVD_BACKEND", "egl")\n' > "$NVHOME/.config/hypr/custom/env.lua"
DRY_RUN=true; REPO_ROOT="$MIG_REPO"
# shellcheck source=migrations.sh
source "$DIR/migrations.sh" > "$NTMP/dry.out"
chk_str mig-dryrun-custom-silent "$(cat "$NTMP/dry.out")" ""
chk_str mig-dryrun-custom-kept "$(cat "$NVHOME/.config/hypr/custom/env.lua")" $'hl.env("LIBVA_DRIVER_NAME", "iHD")\nhl.env("NVD_BACKEND", "egl")'
chk_str mig-dryrun-custom-no-relogin "${#EXP_RELOGIN_REASONS[@]}" "0"
CASES=$((CASES + 1))

# 6b. DRY_RUN=true with Mainstream line -> prints [DRY-RUN], untouched, no relogin in caller shell
printf "hl.env('LIBVA_DRIVER_NAME', 'nvidia') -- old\nhl.env(\"NVD_BACKEND\", \"egl\")\n" > "$NVHOME/.config/hypr/custom/env.lua"
DRY_RUN=true
migrate_hybrid_nvidia_env "$MIG_REPO" > "$NTMP/dry.out"
MIG_OUT="$(cat "$NTMP/dry.out")"
chk_str mig-dryrun-hit-msg "$( [[ "$MIG_OUT" == *"[DRY-RUN]"* ]] && echo yes || echo no )" "yes"
chk_str mig-dryrun-hit-untouched "$(grep -c "'nvidia'" "$NVHOME/.config/hypr/custom/env.lua")" "1"
chk_str mig-dryrun-no-relogin "${#EXP_RELOGIN_REASONS[@]}" "0"
CASES=$((CASES + 1))

# 6c. DRY_RUN=false in caller shell (via sourcing migrations.sh) -> removes exact
# Mainstream lines, preserves custom lines, and triggers exp_note_relogin in caller shell
DRY_RUN=false
REPO_ROOT="$MIG_REPO"
# shellcheck source=migrations.sh
source "$DIR/migrations.sh"
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
chk_str mig-apply-removed "$( [[ "$EL" == *"'nvidia'"* ]] && echo present || echo absent )" "absent"
chk_str mig-apply-kept-custom "$( [[ "$EL" == *'hl.env("NVD_BACKEND", "egl")'* ]] && echo present || echo absent )" "present"
chk_str mig-apply-relogin "${EXP_RELOGIN_REASONS[The session environment changed]:-missing}" "1"
CASES=$((CASES + 1))

# 6d. Re-running when nothing matches -> no relogin triggered
EXP_RELOGIN_REASONS=()
migrate_hybrid_nvidia_env "$MIG_REPO"
chk_str mig-noop-no-relogin "${#EXP_RELOGIN_REASONS[@]}" "0"
CASES=$((CASES + 1))

# 6e. Strict `set -euo pipefail` (as in exp-update 0.run.sh) with actual change
printf 'hl.env("GBM_BACKEND", "nvidia-drm")\nhl.env("LIBVA_DRIVER_NAME", "iHD")\n' > "$NVHOME/.config/hypr/custom/env.lua"
MIG_STRICT="$(set -euo pipefail; declare -A EXP_RELOGIN_REASONS=(); exp_note_relogin() { EXP_RELOGIN_REASONS["$1"]=1; }; DRY_RUN=false; migrate_hybrid_nvidia_env "$MIG_REPO"; printf '%s' "${EXP_RELOGIN_REASONS[The session environment changed]:-missing}")"
chk_str mig-strict-relogin "$MIG_STRICT" "1"
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
chk_str mig-strict-removed "$( [[ "$EL" == *'GBM_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str mig-strict-kept "$( [[ "$EL" == *'hl.env("LIBVA_DRIVER_NAME", "iHD")'* ]] && echo present || echo absent )" "present"
CASES=$((CASES + 1))

# 6f. Legacy v3 __GLX_VENDOR_LIBRARY_NAME=nvidia retired via updatems (migrations.sh)
# while preserving custom user value (__GLX_VENDOR_LIBRARY_NAME=mesa)
cat > "$NVHOME/.config/hypr/custom/env.lua" <<'GLXEOF'
hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
hl.env('__GLX_VENDOR_LIBRARY_NAME', 'nvidia') -- legacy v3
hl.env("__GLX_VENDOR_LIBRARY_NAME", "mesa")
GLXEOF
EXP_RELOGIN_REASONS=()
DRY_RUN=false
migrate_hybrid_nvidia_env "$MIG_REPO"
EL="$(cat "$NVHOME/.config/hypr/custom/env.lua")"
chk_str mig-glx-nv-removed "$( [[ "$EL" == *'nvidia'* ]] && echo present || echo absent )" "absent"
chk_str mig-glx-mesa-kept "$( [[ "$EL" == *'hl.env("__GLX_VENDOR_LIBRARY_NAME", "mesa")'* ]] && echo present || echo absent )" "present"
chk_str mig-glx-relogin "${EXP_RELOGIN_REASONS[The session environment changed]:-missing}" "1"
CASES=$((CASES + 1))

# 6g. Symlinked custom/env.lua stays a symlink while target is cleaned in place
REAL_ENV="$NTMP/real-env.lua"
cat > "$REAL_ENV" <<'SYMEOF'
hl.env("LIBVA_DRIVER_NAME", "nvidia")
hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
hl.env("WLR_NO_HARDWARE_CURSORS", "1")
hl.env("LIBVA_DRIVER_NAME", "iHD")
SYMEOF
rm -f "$NVHOME/.config/hypr/custom/env.lua"
ln -s "$REAL_ENV" "$NVHOME/.config/hypr/custom/env.lua"
NVIDIA_GEN=turing; nvidia_write_env "$NVHOME"
chk_str symlink-env-write-stays-link "$( [[ -L "$NVHOME/.config/hypr/custom/env.lua" ]] && echo yes || echo no )" "yes"
chk_str symlink-env-write-cleaned "$(cat "$REAL_ENV")" 'hl.env("LIBVA_DRIVER_NAME", "iHD")'
printf 'hl.env("NVD_BACKEND", "direct")\nhl.env("NVD_BACKEND", "egl")\n' > "$REAL_ENV"
EXP_RELOGIN_REASONS=()
DRY_RUN=false
migrate_hybrid_nvidia_env "$MIG_REPO"
chk_str symlink-env-mig-stays-link "$( [[ -L "$NVHOME/.config/hypr/custom/env.lua" ]] && echo yes || echo no )" "yes"
chk_str symlink-env-mig-cleaned "$(cat "$REAL_ENV")" 'hl.env("NVD_BACKEND", "egl")'
chk_str symlink-env-mig-relogin "${EXP_RELOGIN_REASONS[The session environment changed]:-missing}" "1"
rm -f "$NVHOME/.config/hypr/custom/env.lua" "$REAL_ENV"; : > "$NVHOME/.config/hypr/custom/env.lua"
CASES=$((CASES + 2))

# Test 7: migrate_gaming_nvidia_env (~/.config/environment.d/50-mainstream-gaming.conf)
GCONF_DIR="$NVHOME/.config/environment.d"; GCONF="$GCONF_DIR/50-mainstream-gaming.conf"
mkdir -p "$GCONF_DIR"

# 7a. DRY_RUN=true with clean/custom-only config -> silent, untouched, no relogin
cat > "$GCONF" <<'GCEOF'
BACKEND=drm
VULKAN_ADAPTER=10de:1f15
HIDE_CURSOR_DELAY_MS=86400000
GBM_BACKEND=dri
__GLX_VENDOR_LIBRARY_NAME=mesa
# GBM_BACKEND=nvidia-drm
GCEOF
EXP_RELOGIN_REASONS=()
DRY_RUN=true
migrate_gaming_nvidia_env > "$NTMP/dry.out"
chk_str gmig-dryrun-custom-silent "$(cat "$NTMP/dry.out")" ""
chk_str gmig-dryrun-custom-no-relogin "${#EXP_RELOGIN_REASONS[@]}" "0"
chk_str gmig-dryrun-custom-kept "$(grep -c '^GBM_BACKEND=dri$' "$GCONF")" "1"
CASES=$((CASES + 1))

# 7b. DRY_RUN=true with Mainstream GBM/GLX lines -> prints [DRY-RUN], untouched, no relogin
cat > "$GCONF" <<'GCEOF'
# Generated by gaming-mode on first run -- edit freely.
BACKEND=drm
GBM_BACKEND=nvidia-drm
__GLX_VENDOR_LIBRARY_NAME=nvidia
  GBM_BACKEND="nvidia-drm" # old
__GLX_VENDOR_LIBRARY_NAME='nvidia'
VULKAN_ADAPTER=10de:1f15
HIDE_CURSOR_DELAY_MS=86400000
#ENABLE_GAMESCOPE_WSI=0
GBM_BACKEND=dri
__GLX_VENDOR_LIBRARY_NAME=mesa
# GBM_BACKEND=nvidia-drm
GCEOF
EXP_RELOGIN_REASONS=()
DRY_RUN=true
migrate_gaming_nvidia_env > "$NTMP/dry.out"
MIG_OUT="$(cat "$NTMP/dry.out")"
chk_str gmig-dryrun-hit-msg "$( [[ "$MIG_OUT" == *"[DRY-RUN]"* ]] && echo yes || echo no )" "yes"
chk_str gmig-dryrun-hit-untouched "$(grep -c '^GBM_BACKEND=nvidia-drm$' "$GCONF")" "1"
chk_str gmig-dryrun-no-relogin "${#EXP_RELOGIN_REASONS[@]}" "0"
CASES=$((CASES + 1))

# 7c. DRY_RUN=false (via sourcing migrations.sh) -> removes exact legacy lines, keeps
# BACKEND/VULKAN_ADAPTER/HIDE_CURSOR_DELAY_MS/comments/custom values, notes relogin
EXP_RELOGIN_REASONS=()
DRY_RUN=false; REPO_ROOT="$MIG_REPO"
# shellcheck source=migrations.sh
source "$DIR/migrations.sh"
GC="$(cat "$GCONF")"
chk_str gmig-removed-gbm-nv "$(grep -cE '^[[:space:]]*GBM_BACKEND=.*nvidia-drm' <<<"$GC" || true)" "0"
chk_str gmig-removed-glx-nv "$(grep -cE '^[[:space:]]*__GLX_VENDOR_LIBRARY_NAME=.*nvidia' <<<"$GC" || true)" "0"
chk_str gmig-kept-backend "$( [[ "$GC" == *'BACKEND=drm'* ]] && echo present || echo absent )" "present"
chk_str gmig-kept-vulkan "$( [[ "$GC" == *'VULKAN_ADAPTER=10de:1f15'* ]] && echo present || echo absent )" "present"
chk_str gmig-kept-cursor "$( [[ "$GC" == *'HIDE_CURSOR_DELAY_MS=86400000'* ]] && echo present || echo absent )" "present"
chk_str gmig-kept-wsi-comment "$( [[ "$GC" == *'#ENABLE_GAMESCOPE_WSI=0'* ]] && echo present || echo absent )" "present"
chk_str gmig-kept-custom-gbm "$( [[ "$GC" == *'GBM_BACKEND=dri'* ]] && echo present || echo absent )" "present"
chk_str gmig-kept-custom-glx "$( [[ "$GC" == *'__GLX_VENDOR_LIBRARY_NAME=mesa'* ]] && echo present || echo absent )" "present"
chk_str gmig-kept-commented-gbm "$( [[ "$GC" == *'# GBM_BACKEND=nvidia-drm'* ]] && echo present || echo absent )" "present"
chk_str gmig-apply-relogin "${EXP_RELOGIN_REASONS[The session environment changed]:-missing}" "1"
CASES=$((CASES + 1))

# 7d. Re-running when already clean -> no relogin triggered
EXP_RELOGIN_REASONS=()
migrate_gaming_nvidia_env
chk_str gmig-noop-no-relogin "${#EXP_RELOGIN_REASONS[@]}" "0"
CASES=$((CASES + 1))

# 7e. Strict `set -euo pipefail` run with actual change
printf 'BACKEND=drm\n__GLX_VENDOR_LIBRARY_NAME=nvidia\n' > "$GCONF"
MIG_STRICT="$(set -euo pipefail; declare -A EXP_RELOGIN_REASONS=(); exp_note_relogin() { EXP_RELOGIN_REASONS["$1"]=1; }; DRY_RUN=false; migrate_gaming_nvidia_env; printf '%s' "${EXP_RELOGIN_REASONS[The session environment changed]:-missing}")"
chk_str gmig-strict-relogin "$MIG_STRICT" "1"
chk_str gmig-strict-body "$(cat "$GCONF")" "BACKEND=drm"
CASES=$((CASES + 1))

# 7f. Symlinked 50-mainstream-gaming.conf stays a symlink and non-whitespace `#foo` is not treated as comment
REAL_GCONF="$NTMP/real-50-mainstream-gaming.conf"
cat > "$REAL_GCONF" <<'GSYMEOF'
BACKEND=drm
GBM_BACKEND=nvidia-drm
__GLX_VENDOR_LIBRARY_NAME=nvidia
GBM_BACKEND=nvidia-drm#foo
VULKAN_ADAPTER=10de:1f15
GSYMEOF
rm -f "$GCONF"
ln -s "$REAL_GCONF" "$GCONF"
EXP_RELOGIN_REASONS=()
DRY_RUN=false
migrate_gaming_nvidia_env
chk_str symlink-gconf-stays-link "$( [[ -L "$GCONF" ]] && echo yes || echo no )" "yes"
chk_str symlink-gconf-cleaned "$(cat "$REAL_GCONF")" $'BACKEND=drm\nGBM_BACKEND=nvidia-drm#foo\nVULKAN_ADAPTER=10de:1f15'
chk_str symlink-gconf-relogin "${EXP_RELOGIN_REASONS[The session environment changed]:-missing}" "1"
rm -f "$GCONF" "$REAL_GCONF"
CASES=$((CASES + 1))

HOME="$OLD_HOME"
if [[ "$OLD_XDG_SET" == set ]]; then XDG_CONFIG_HOME="$OLD_XDG"; else unset XDG_CONFIG_HOME; fi
unset -f exp_note_relogin
unset EXP_RELOGIN_REASONS DRY_RUN REPO_ROOT MIG_REPO MIG_OUT MIG_STRICT OLD_HOME OLD_XDG OLD_XDG_SET GCONF_DIR GCONF GC REAL_ENV REAL_GCONF
export GPU_PCI_DEVICES_PATH="$NTMP/no-pci-devices"; rm -rf "$MOCK_PCI"

# AQ_DRM_DEVICES is no longer written: pinning Aquamarine to one card
# black-screened a hybrid laptop, and autodetect is what makes the outputs on
# both cards enumerable. Anyone who wants the pin sets it by hand.
chk_str aq-drm-retired "$(type -t nvidia_write_aq_drm || echo absent)" "absent"
chk_str defer-kms-retired "$(type -t nvidia_defer_kms || echo absent)" "absent"
CASES=$((CASES + 1))

# The initramfs names whichever module the kernel bound, not one worked out from
# the card's generation.
_gpu_lspci_d() { printf '%s\n' "0000:00:02.0 VGA compatible controller: Intel Corporation Arrow Lake-S [Intel Graphics]"; }
_gpu_bound_driver() { echo xe; };   chk_str intel-mod-xe "$(intel_kms_module)" "xe"
_gpu_bound_driver() { echo i915; }; chk_str intel-mod-i915 "$(intel_kms_module)" "i915"
_gpu_bound_driver() { return 0; };  chk_str intel-mod-fallback "$(intel_kms_module)" "i915"
CASES=$((CASES + 3))

ENABLED=""; _gpu_systemctl() { [[ "$1" == enable ]] && ENABLED="$ENABLED ${2%.service}"; return 0; }
nvidia_enable_services true; CASES=$((CASES + 1))
chk_str svc-powerd-on "$( [[ "$ENABLED" == *"nvidia-powerd"* ]] && echo yes || echo no )" "yes"
chk_str svc-resume "$( [[ "$ENABLED" == *"nvidia-resume"* ]] && echo yes || echo no )" "yes"
ENABLED=""; nvidia_enable_services false; CASES=$((CASES + 1))
chk_str svc-powerd-off "$( [[ "$ENABLED" == *"nvidia-powerd"* ]] && echo present || echo absent )" "absent"
chk_str svc-suspend-still "$( [[ "$ENABLED" == *"nvidia-suspend"* ]] && echo yes || echo no )" "yes"
ENABLED=""; nvidia_enable_services true false; CASES=$((CASES + 1))
chk_str svc-sleep-optout "$( [[ "$ENABLED" == *nvidia-suspend* || "$ENABLED" == *nvidia-hibernate* || "$ENABLED" == *nvidia-resume* ]] && echo present || echo absent )" "absent"
chk_str svc-powerd-kept "$( [[ "$ENABLED" == *"nvidia-powerd"* ]] && echo yes || echo no )" "yes"

HF="$NVHOME/.config/hypr/hypridle.conf"
printf "listener {\n    after_sleep_cmd = hyprctl dispatch 'hl.dsp.dpms({ action = \"enable\" })' && hyprctl dispatch 'x'\n    on-resume = hyprctl dispatch 'hl.dsp.dpms({ action = \"enable\" })'\n}\n" > "$HF"
hypridle_fix_nvidia "$NVHOME"; hypridle_fix_nvidia "$NVHOME"; CASES=$((CASES + 1))
chk_str hypridle-aftersleep "$(count 'sleep 2 &&' "$(cat "$HF")")" "1"
chk_str hypridle-onresume "$(count 'sleep 1 &&' "$(cat "$HF")")" "1"

GPU_FAILURES=(); note_failure "driver X failed" 2>/dev/null; note_failure "driver Y failed" 2>/dev/null
flush_failures "$NTMP/breadcrumb"; CASES=$((CASES + 1))
BC="$(cat "$NTMP/breadcrumb")"
chk_str breadcrumb-x "$( [[ "$BC" == *"- driver X failed"* ]] && echo yes || echo no )" "yes"
chk_str breadcrumb-y "$( [[ "$BC" == *"- driver Y failed"* ]] && echo yes || echo no )" "yes"
unset GPU_PCI_DEVICES_PATH; rm -rf "$NTMP"

# ── _gpu_nvidia_has_driver: any-of, not all-of ──────────────────────────────
# Drives every NVIDIA branch in both orchestrators, so an all-of query silently
# disables them all. Fixtured at the pacman seam so the real loop is exercised.
INSTALLED=""
_gpu_pacman_has() { [[ " $INSTALLED " == *" $1 "* ]]; }
has_drv() { _gpu_nvidia_has_driver && echo yes || echo no; }
CASES=$((CASES + 1))
INSTALLED="nvidia-580xx-utils"; chk_str hasdrv-580xx "$(has_drv)" "yes"
INSTALLED="nvidia-390xx-utils"; chk_str hasdrv-390xx "$(has_drv)" "yes"
INSTALLED="nvidia-utils nvidia-open"; chk_str hasdrv-open "$(has_drv)" "yes"
INSTALLED="mesa vulkan-radeon"; chk_str hasdrv-none "$(has_drv)" "no"

# ── nvidia_extra_pkgs: NVML bindings, plus nvidia-prime on hybrids ──────────
# Both depend on nvidia-utils by name; every branch's utils package provides it,
# and nouveau leaves it unprovided, so pacman -T is the seam.
FIX_NVU=yes; pacman() { [[ "$1" == -T ]] && { [[ "$FIX_NVU" == yes ]]; return; }; return 1; }
extras() { FIX_NVU="$1"; FIX_LSPCI="$2"; gpu_detect || true; nvidia_extra_pkgs | paste -sd' ' -; }
NV_RTX="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation TU104 [GeForce RTX 2080] [10de:1e87] (rev a1)"
NV_GTX="01:00.0 3D controller [0302]: NVIDIA Corporation GP107M [GeForce GTX 1050 Mobile] [10de:1c8d] (rev a1)"
IGPU="00:02.0 VGA compatible controller [0300]: Intel Corporation HD Graphics 630 [8086:591b] (rev 04)"
APU="06:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Renoir [Radeon Vega Series / Radeon Vega Mobile Series] [1002:1636] (rev c8)"
chk_str extras-single-nvidia "$(extras yes "$NV_RTX")" "python-nvidia-ml-py"
chk_str extras-intel-hybrid "$(extras yes "$IGPU"$'\n'"$NV_RTX")" "python-nvidia-ml-py nvidia-prime"
chk_str extras-amd-hybrid "$(extras yes "$APU"$'\n'"$NV_RTX")" "python-nvidia-ml-py nvidia-prime"
FIX_INSTALLED_BRANCH=580xx; chk_str extras-legacy-hybrid "$(extras yes "$IGPU"$'\n'"$NV_GTX")" "python-nvidia-ml-py nvidia-prime"; FIX_INSTALLED_BRANCH=""
chk_str extras-nouveau-hybrid "$(extras no "$IGPU"$'\n'"$NV_GTX")" ""
chk_str extras-no-nvidia-hybrid "$(extras yes "$IGPU"$'\n'"$APU")" ""
CASES=$((CASES + 6)); unset -f pacman extras; unset FIX_NVU NV_RTX NV_GTX IGPU APU

# ── orchestration: gpu_apply_autoconfig + gpu_apply_hypr_tweaks per card ─────
OTMP="$(mktemp -d)"; export MKINITCPIO_CONF="$OTMP/mkinitcpio.conf" KERNEL_CMDLINE="$OTMP/cmdline" MODPROBE_DIR="$OTMP/modprobe.d" INITCPIO_INSTALL_DIR="$OTMP/initcpio"
export RDNA4_SLEEP_DROPIN="$OTMP/sleep.conf.d/50-mainstream-rdna4.conf" POWER_KEY_CONF="$OTMP/logind.conf.d/10-power-key.conf" RDNA4_KEY_STAMP="$OTMP/state/rdna4-power-key"
OHOME="$OTMP/home"; mkdir -p "$OHOME/.config/hypr/custom"; FIX_SYSVENDOR=""
export GPU_ACPI_DEVICES_PATH="$OTMP/acpi" GPU_POWER_SUPPLY_PATH="$OTMP/power_supply"
# A notebook with Dynamic Boost: a system battery and the NVPCF device.
laptop() { desktop; mkdir -p "$GPU_ACPI_DEVICES_PATH/NVDA0820:00" "$GPU_POWER_SUPPLY_PATH/BAT0"; echo 1 > "$GPU_POWER_SUPPLY_PATH/BAT0/present"; echo Battery > "$GPU_POWER_SUPPLY_PATH/BAT0/type"; }
desktop() { rm -rf "$GPU_ACPI_DEVICES_PATH" "$GPU_POWER_SUPPLY_PATH"; }
_gpu_swap_partuuid() { echo ""; }
_gpu_systemctl() { [[ "$1" == enable ]] && ENABLED="$ENABLED ${2%.service}"; return 0; }
# Orchestration nvidia cases assume a proprietary driver is installed AND that
# its module exists for the kernel about to boot. The stranded-module case gets
# its own fixture further down.
_gpu_nvidia_has_driver() { return 0; }
nvidia_module_present() { return 0; }
oreset() { printf 'MODULES=()\nHOOKS=(base systemd plymouth autodetect kms keyboard block filesystems fsck)\n' > "$MKINITCPIO_CONF"; : > "$KERNEL_CMDLINE"; rm -rf "$MODPROBE_DIR" "$INITCPIO_INSTALL_DIR"; : > "$OHOME/.config/hypr/custom/env.lua"; : > "$OHOME/.config/hypr/custom/general.lua"; ENABLED=""; rm -rf "$OTMP/sleep.conf.d" "$OTMP/logind.conf.d" "$OTMP/state"; }

oreset; FIX_LSPCI="03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 48 [Radeon RX 9070 XT] [1002:7550] (rev c0)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); CL="$(cat "$KERNEL_CMDLINE")"; ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str rdna4-cmdline "$( [[ "$CL" == *"amdgpu.modeset=1"* && "$CL" == *"amdgpu.sg_display=0"* ]] && echo yes || echo no )" "yes"
chk_str rdna4-modules "$( [[ "$ML" == *"amdgpu"* && "$ML" != *"nvidia"* ]] && echo yes || echo no )" "yes"
DROPIN_BODY="$(printf '[Sleep]\nSuspendState=mem')"; SUSPEND_BODY="$(printf '[Login]\nHandlePowerKey=suspend')"; POWEROFF_BODY="$(printf '[Login]\nHandlePowerKey=poweroff')"
present() { [[ -e "$1" ]] && echo present || echo absent; }
chk_str rdna4-sleep-dropin "$(cat "$RDNA4_SLEEP_DROPIN" 2>/dev/null)" "$DROPIN_BODY"
gpu_write_power_key_default; CASES=$((CASES + 1))
chk_str rdna4-power-key "$(cat "$POWER_KEY_CONF" 2>/dev/null)" "$POWEROFF_BODY"
chk_str rdna4-power-key-stamp "$(present "$RDNA4_KEY_STAMP")" "present"
# Settings picks Suspend after the install: the update's one-time move leaves it.
printf '[Login]\nHandlePowerKey=suspend\n' > "$POWER_KEY_CONF"; CASES=$((CASES + 1))
chk_str rdna4-settings-suspend-kept "$(gpu_migrate_rdna4_power_key)$(cat "$POWER_KEY_CONF")" "$SUSPEND_BODY"
printf '[Login]\nHandlePowerKey=hibernate\n' > "$POWER_KEY_CONF"; gpu_write_power_key_default; CASES=$((CASES + 1))
chk_str rdna4-power-key-kept "$(cat "$POWER_KEY_CONF")" "$(printf '[Login]\nHandlePowerKey=hibernate')"
CASES=$((CASES + 1)); chk_str rdna4-sleep-rerun "$(gpu_apply_rdna4_sleep)$(cat "$RDNA4_SLEEP_DROPIN")" "$DROPIN_BODY"
printf '[Sleep]\nSuspendState=mem freeze\n' > "$RDNA4_SLEEP_DROPIN"; CASES=$((CASES + 1))
chk_str rdna4-sleep-dropin-edited-kept "$(gpu_apply_rdna4_sleep)$(cat "$RDNA4_SLEEP_DROPIN")" "$(printf '[Sleep]\nSuspendState=mem freeze')"
# An install from before: setup's suspend moves to power off once, then never again.
rm -f "$RDNA4_KEY_STAMP"; printf '[Login]\nHandlePowerKey=suspend\n' > "$POWER_KEY_CONF"; CASES=$((CASES + 1))
chk_str rdna4-migrate "$(gpu_migrate_rdna4_power_key)" "moved"
chk_str rdna4-migrate-body "$(cat "$POWER_KEY_CONF")" "$POWEROFF_BODY"
chk_str rdna4-migrate-stamp "$(present "$RDNA4_KEY_STAMP")" "present"
printf '[Login]\nHandlePowerKey=suspend\n' > "$POWER_KEY_CONF"; CASES=$((CASES + 1))
chk_str rdna4-migrate-once "$(gpu_migrate_rdna4_power_key)$(cat "$POWER_KEY_CONF")" "$SUSPEND_BODY"
# The card swapped for an older one: the drop-in goes, one the owner edited stays.
gpu_rdna4_sleep_dropin > "$RDNA4_SLEEP_DROPIN"
FIX_LSPCI="03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 22 [Radeon RX 6700 XT] [1002:73df] (rev c1)"
gpu_detect; CASES=$((CASES + 1))
chk_str rdna2-sleep-dropin-removed "$(gpu_apply_rdna4_sleep)$(present "$RDNA4_SLEEP_DROPIN")" "removedabsent"
printf '[Sleep]\nSuspendState=mem freeze\n' > "$RDNA4_SLEEP_DROPIN"; CASES=$((CASES + 1))
chk_str rdna2-sleep-dropin-edited-kept "$(gpu_apply_rdna4_sleep)$(cat "$RDNA4_SLEEP_DROPIN")" "$(printf '[Sleep]\nSuspendState=mem freeze')"
rm -f "$RDNA4_KEY_STAMP"; printf '[Login]\nHandlePowerKey=suspend\n' > "$POWER_KEY_CONF"; CASES=$((CASES + 1))
chk_str rdna2-no-migrate "$(gpu_migrate_rdna4_power_key)$(cat "$POWER_KEY_CONF")$(present "$RDNA4_KEY_STAMP")" "${SUSPEND_BODY}absent"
oreset; gpu_apply_autoconfig; gpu_write_power_key_default; CASES=$((CASES + 1))
chk_str rdna2-no-sleep-dropin "$(present "$RDNA4_SLEEP_DROPIN")" "absent"
chk_str rdna2-power-key "$(cat "$POWER_KEY_CONF")" "$SUSPEND_BODY"
chk_str rdna2-power-key-no-stamp "$(present "$RDNA4_KEY_STAMP")" "absent"
# An RX 9000 beside an Intel iGPU is still an RX 9000.
oreset; FIX_LSPCI="00:02.0 VGA compatible controller [0300]: Intel Corporation Raptor Lake-S GT1 [UHD Graphics 770] [8086:a780] (rev 04)
03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 48 [Radeon RX 9070 XT] [1002:7550] (rev c0)"
gpu_detect; gpu_apply_autoconfig; gpu_write_power_key_default; CASES=$((CASES + 1))
chk_str hybrid-rdna4-sleep-dropin "$(present "$RDNA4_SLEEP_DROPIN")" "present"
chk_str hybrid-rdna4-power-key "$(cat "$POWER_KEY_CONF")" "$POWEROFF_BODY"

oreset; FIX_LSPCI="01:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Caicos [Radeon HD 6450] [1002:6760] (rev 81)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); CL="$(cat "$KERNEL_CMDLINE")"; ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str pregcn-modprobe "$( [[ -f "$MODPROBE_DIR/amdgpu.conf" ]] && echo yes || echo no )" "yes"
chk_str pregcn-modules "$( [[ "$ML" == *"amdgpu"* && "$ML" == *"radeon"* ]] && echo yes || echo no )" "yes"
chk_str pregcn-cmdline "$( [[ "$CL" == *"amdgpu.si_support=1"* && "$CL" == *"amdgpu.cik_support=1"* ]] && echo yes || echo no )" "yes"

oreset; FIX_LSPCI="00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Trinity [Radeon HD 7660G] [1002:9900]"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); CL="$(cat "$KERNEL_CMDLINE")"; ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str terascale-apu-radeon "$( [[ "$ML" == *"radeon"* ]] && echo yes || echo no )" "yes"
chk_str terascale-apu-no-modeset "$( [[ "$CL" == *"amdgpu.modeset=1"* ]] && echo present || echo absent )" "absent"
chk_str terascale-apu-modprobe "$( [[ -f "$MODPROBE_DIR/amdgpu.conf" ]] && echo yes || echo no )" "yes"

oreset; FIX_LSPCI="00:01.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Wani [Radeon R5/R6/R7 Graphics] [1002:9874]"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); CL="$(cat "$KERNEL_CMDLINE")"; ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str carrizo-no-radeon "$( [[ "$ML" == *"radeon"* ]] && echo present || echo absent )" "absent"
chk_str carrizo-modeset "$( [[ "$CL" == *"amdgpu.modeset=1"* ]] && echo yes || echo no )" "yes"

oreset; laptop; FIX_LSPCI="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation TU104 [GeForce RTX 2080] [10de:1e87] (rev a1)"
gpu_detect; gpu_apply_autoconfig; gpu_apply_hypr_tweaks "$OHOME"; CASES=$((CASES + 1)); desktop
CL="$(cat "$KERNEL_CMDLINE")"; ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"; EV="$(cat "$OHOME/.config/hypr/custom/env.lua")"; GV="$(cat "$OHOME/.config/hypr/custom/general.lua")"
chk_str turing-modprobe "$( [[ -f "$MODPROBE_DIR/nvidia.conf" ]] && echo yes || echo no )" "yes"
chk_str turing-no-early-nvidia "$( [[ "$ML" == *"nvidia"* ]] && echo present || echo absent )" "absent"
chk_str turing-kms-kept "$( [[ "$(grep '^HOOKS=' "$MKINITCPIO_CONF")" == *" kms "* ]] && echo present || echo gone )" "present"
chk_str turing-modprobe-body "$(cat "$MODPROBE_DIR/nvidia.conf")" "options nvidia-drm modeset=1 fbdev=1"
chk_str turing-modprobe-bytes "$(wc -c < "$MODPROBE_DIR/nvidia.conf" | tr -d ' ')" "37"
chk_str turing-no-sleep-svc "$( [[ "$ENABLED" == *nvidia-suspend* || "$ENABLED" == *nvidia-hibernate* || "$ENABLED" == *nvidia-resume* ]] && echo present || echo absent )" "absent"
chk_str turing-cmdline "$( [[ "$CL" == *"nvidia_drm.modeset=1"* ]] && echo yes || echo no )" "yes"
chk_str turing-powerd "$( [[ "$ENABLED" == *"nvidia-powerd"* ]] && echo yes || echo no )" "yes"
chk_str turing-no-offload-env "$( [[ "$EV" == *'LIBVA_DRIVER_NAME'* || "$EV" == *'GBM_BACKEND'* || "$EV" == *'NVD_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str turing-cursor "$( [[ "$GV" == *'no_hardware_cursors = true'* ]] && echo yes || echo no )" "yes"
chk_str turing-anti-flicker "$( [[ "$GV" == *'nvidia_anti_flicker = true'* ]] && echo yes || echo no )" "yes"
chk_str turing-no-gsp-hook "$( [[ -f "$INITCPIO_INSTALL_DIR/strip-nvidia-gsp" ]] && echo present || echo absent )" "absent"

# Dynamic Boost needs both the battery and the NVPCF device: desktops, a laptop
# without NVPCF, and a wireless mouse's battery leave nvidia-powerd off.
powerd_case() {
    oreset; FIX_LSPCI="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation TU104 [GeForce RTX 2080] [10de:1e87] (rev a1)"
    gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1))
    chk_str "$1" "$( [[ "$ENABLED" == *"nvidia-powerd"* ]] && echo yes || echo no )" "$2"
}
desktop; powerd_case turing-desktop-no-powerd no
laptop; rm -rf "$GPU_ACPI_DEVICES_PATH"; powerd_case turing-no-nvpcf-no-powerd no
laptop; echo 0 > "$GPU_POWER_SUPPLY_PATH/BAT0/present"; powerd_case turing-no-battery-no-powerd no
laptop; echo Device > "$GPU_POWER_SUPPLY_PATH/BAT0/scope"; powerd_case turing-mouse-battery-no-powerd no
laptop; echo System > "$GPU_POWER_SUPPLY_PATH/BAT0/scope"; powerd_case turing-system-battery-powerd yes
desktop

oreset; FIX_LSPCI="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GK208B [GeForce GT 710] [10de:128b] (rev a1)"
gpu_detect; gpu_apply_autoconfig; gpu_apply_hypr_tweaks "$OHOME"; CASES=$((CASES + 1)); CL="$(cat "$KERNEL_CMDLINE")"; EV="$(cat "$OHOME/.config/hypr/custom/env.lua")"
chk_str kepler-cmdline "$( [[ "$CL" == *"nvidia_drm.modeset=1"* ]] && echo yes || echo no )" "yes"
chk_str kepler-powerd-off "$( [[ "$ENABLED" == *"nvidia-powerd"* ]] && echo present || echo absent )" "absent"
chk_str kepler-no-nvd "$( [[ "$EV" == *'NVD_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str kepler-no-fbdev "$(grep -c 'fbdev=1' "$MODPROBE_DIR/nvidia.conf")" "0"
chk_str kepler-sleep-svc "$( [[ "$ENABLED" == *nvidia-suspend* && "$ENABLED" == *nvidia-hibernate* && "$ENABLED" == *nvidia-resume* ]] && echo yes || echo no )" "yes"
chk_str kepler-sleep-opts "$(grep -c NVreg_PreserveVideoMemoryAllocations "$MODPROBE_DIR/nvidia.conf")" "1"

oreset; FIX_LSPCI="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GP106 [GeForce GTX 1060 6GB] [10de:1c03] (rev a1)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1))
chk_str maxwell-gen "$NVIDIA_GEN" "maxwell"
chk_str maxwell-powerd-off "$( [[ "$ENABLED" == *"nvidia-powerd"* ]] && echo present || echo absent )" "absent"
chk_str maxwell-gsp-hook "$( [[ -f "$INITCPIO_INSTALL_DIR/strip-nvidia-gsp" && "$(grep '^HOOKS=' "$MKINITCPIO_CONF")" == *"strip-nvidia-gsp"* ]] && echo yes || echo no )" "yes"
# The hook empties both firmware layouts and leaves the rest of the tree alone.
GSPROOT="$(mktemp -d)"; GSPFW="$GSPROOT/usr/lib/firmware/nvidia"
mkdir -p "$GSPFW/580.142" "$GSPFW/tu102/gsp" "$GSPFW/gm200/acr"
touch "$GSPFW/580.142/gsp_tu10x.bin" "$GSPFW/tu102/gsp/gsp-570.144.bin.zst" "$GSPFW/gm200/acr/bl.bin.zst"
( BUILDROOT="$GSPROOT"; source "$INITCPIO_INSTALL_DIR/strip-nvidia-gsp"; build ); CASES=$((CASES + 1))
chk_str gsp-hook-strips-both "$(cd "$GSPFW" && find . -type f | sort | tr '\n' ' ')" "./gm200/acr/bl.bin.zst "
rm -rf "$GSPROOT"
chk_str maxwell-fbdev "$(grep -c 'fbdev=1' "$MODPROBE_DIR/nvidia.conf")" "1"
chk_str maxwell-sleep-opts "$(grep -c NVreg_PreserveVideoMemoryAllocations "$MODPROBE_DIR/nvidia.conf")" "1"
chk_str maxwell-sleep-svc "$( [[ "$ENABLED" == *nvidia-suspend* ]] && echo yes || echo no )" "yes"

# The NVIDIA part alone, for a driver installed by the system update: the card's
# modprobe options, boot option, services and GSP hook, and nothing for the other
# GPUs or for hibernation.
oreset; FIX_LSPCI="00:02.0 VGA compatible controller [0300]: Intel Corporation HD Graphics 630 [8086:591b] (rev 04)
01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GP106 [GeForce GTX 1060 6GB] [10de:1c03] (rev a1)"
_gpu_swap_partuuid_saved="$(declare -f _gpu_swap_partuuid)"; _gpu_swap_partuuid() { echo 1111-aaaa; }
gpu_detect; gpu_apply_nvidia_autoconfig; CASES=$((CASES + 1)); CL="$(cat "$KERNEL_CMDLINE" 2>/dev/null)"
eval "$_gpu_swap_partuuid_saved"
chk_str nvonly-cmdline "$( [[ "$CL" == *"nvidia_drm.modeset=1"* ]] && echo yes || echo no )" "yes"
chk_str nvonly-no-resume "$( [[ "$CL" == *"resume="* ]] && echo present || echo absent )" "absent"
chk_str nvonly-no-modules "$(grep '^MODULES=' "$MKINITCPIO_CONF")" "MODULES=()"
chk_str nvonly-modprobe "$(grep -c NVreg_PreserveVideoMemoryAllocations "$MODPROBE_DIR/nvidia.conf")" "1"
chk_str nvonly-sleep-svc "$( [[ "$ENABLED" == *nvidia-suspend* ]] && echo yes || echo no )" "yes"
chk_str nvonly-gsp-hook "$( [[ -f "$INITCPIO_INSTALL_DIR/strip-nvidia-gsp" ]] && echo yes || echo no )" "yes"

# An RTX card on the legacy edition runs 580xx, which suspends the legacy way.
oreset; FIX_INSTALLED_BRANCH=580xx; FIX_LSPCI="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation TU104 [GeForce RTX 2080] [10de:1e87] (rev a1)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); FIX_INSTALLED_BRANCH=""
chk_str turing-580xx-sleep-svc "$( [[ "$ENABLED" == *nvidia-suspend* && "$ENABLED" == *nvidia-hibernate* && "$ENABLED" == *nvidia-resume* ]] && echo yes || echo no )" "yes"
chk_str turing-580xx-no-powerd "$( [[ "$ENABLED" == *"nvidia-powerd"* ]] && echo present || echo absent )" "absent"
chk_str turing-580xx-sleep-opts "$(grep -c NVreg_PreserveVideoMemoryAllocations "$MODPROBE_DIR/nvidia.conf")" "1"
chk_str turing-580xx-fbdev "$(grep -c 'fbdev=1' "$MODPROBE_DIR/nvidia.conf")" "1"

oreset; FIX_LSPCI="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation G92 [GeForce 8800 GT] [10de:0611] (rev a2)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str prefermi-no-nvidia "$( [[ "$ML" == *"nvidia"* ]] && echo present || echo absent )" "absent"
chk_str prefermi-no-modprobe "$( [[ -f "$MODPROBE_DIR/nvidia.conf" ]] && echo present || echo absent )" "absent"

oreset; FIX_LSPCI="00:02.0 VGA compatible controller [0300]: Intel Corporation AlderLake-S GT1 [UHD Graphics 770] [8086:4680] (rev 0c)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); CL="$(cat "$KERNEL_CMDLINE")"; ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str intel-modules "$( [[ "$ML" == *"i915"* ]] && echo yes || echo no )" "yes"
chk_str intel-cmdline "$( [[ "$CL" == *"i915.modeset=1"* ]] && echo present || echo absent )" "absent"

oreset; FIX_LSPCI="03:00.0 VGA compatible controller [0300]: Intel Corporation DG2 [Arc A770] [8086:56a0] (rev 08)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str arc-i915 "$( [[ "$ML" == *"i915"* ]] && echo yes || echo no )" "yes"
chk_str arc-no-xe "$( [[ "$ML" == *xe* ]] && echo present || echo absent )" "absent"

oreset; FIX_LSPCI="00:02.0 VGA compatible controller [0300]: Intel Corporation TigerLake-H GT1 [UHD Graphics] [8086:9a60] (rev 01)
01:00.0 3D controller [0302]: NVIDIA Corporation GA106M [GeForce RTX 3060 Mobile] [10de:2503] (rev a1)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); CL="$(cat "$KERNEL_CMDLINE")"; ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str hybrid-modules "$( [[ "$ML" == *"i915"* ]] && echo yes || echo no )" "yes"
chk_str hybrid-no-early-nvidia "$( [[ "$ML" == *"nvidia"* ]] && echo present || echo absent )" "absent"
chk_str hybrid-cmdline "$( [[ "$CL" == *"nvidia_drm.modeset=1"* ]] && echo yes || echo no )" "yes"
chk_str hybrid-no-i915-modeset "$(count 'i915\.modeset=1' "$CL")" "0"

# Legacy NVIDIA that fell back to nouveau (no proprietary driver) must NOT get
# the nvidia config/env — that would black-screen the session.
oreset; _gpu_nvidia_has_driver() { return 1; }
FIX_LSPCI="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GK208B [GeForce GT 710] [10de:128b] (rev a1)"
gpu_detect; gpu_apply_autoconfig; gpu_apply_hypr_tweaks "$OHOME"; CASES=$((CASES + 1))
CL="$(cat "$KERNEL_CMDLINE")"; EV="$(cat "$OHOME/.config/hypr/custom/env.lua")"; GV="$(cat "$OHOME/.config/hypr/custom/general.lua")"
chk_str nouveau-no-modprobe "$( [[ -f "$MODPROBE_DIR/nvidia.conf" ]] && echo present || echo absent )" "absent"
chk_str nouveau-no-modeset "$( [[ "$CL" == *"nvidia_drm.modeset=1"* ]] && echo present || echo absent )" "absent"
chk_str nouveau-no-env "$( [[ "$EV" == *'GBM_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str nouveau-no-cursor "$( [[ "$GV" == *'no_hardware_cursors'* ]] && echo present || echo absent )" "absent"
_gpu_nvidia_has_driver() { return 0; }

# THE FIELD BUG (Alienware M17 R3, 2026-08-24): the packages are installed but
# the kernel moved on its own, so nvidia-open's prebuilt module sits under a
# kernel directory nothing will look in. Dressing that kernel in modeset flags
# and suspend services hid the failure behind config that read as correct.
oreset; nvidia_module_present() { return 1; }
FIX_LSPCI="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation TU106M [GeForce RTX 2060 Mobile] [10de:1f15] (rev a1)"
GPU_FAILURES=()
gpu_detect; gpu_apply_autoconfig; gpu_apply_hypr_tweaks "$OHOME"; CASES=$((CASES + 1))
CL="$(cat "$KERNEL_CMDLINE")"; EV="$(cat "$OHOME/.config/hypr/custom/env.lua")"; GV="$(cat "$OHOME/.config/hypr/custom/general.lua")"
chk_str stranded-no-modeset "$( [[ "$CL" == *"nvidia_drm.modeset=1"* ]] && echo present || echo absent )" "absent"
chk_str stranded-no-modprobe "$( [[ -f "$MODPROBE_DIR/nvidia.conf" ]] && echo present || echo absent )" "absent"
chk_str stranded-no-env "$( [[ "$EV" == *'GBM_BACKEND'* ]] && echo present || echo absent )" "absent"
chk_str stranded-no-cursor "$( [[ "$GV" == *'no_hardware_cursors'* ]] && echo present || echo absent )" "absent"
chk_str stranded-no-services "$( [[ "$ENABLED" == *nvidia-suspend* ]] && echo present || echo absent )" "absent"
chk_str stranded-recorded "$( [[ "${GPU_FAILURES[*]:-}" == *"no module for kernel"* ]] && echo yes || echo no )" "yes"
nvidia_module_present() { return 0; }

oreset; _gpu_swap_partuuid() { echo "1234-abcd"; }
FIX_LSPCI="03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 22 [Radeon RX 6700 XT] [1002:73df] (rev c1)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); CL="$(cat "$KERNEL_CMDLINE")"
chk_str resume-added "$( [[ "$CL" == *"resume=PARTUUID=1234-abcd"* ]] && echo yes || echo no )" "yes"
_gpu_swap_partuuid() { echo ""; }

# Small-ESP guard: explicit early-KMS MODULES are skipped when the mounted ESP
# is under the threshold; modprobe/cmdline config is unaffected. Threshold 0
# disables the guard.
oreset; FIX_ESP_MIB=100
FIX_LSPCI="03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 22 [Radeon RX 6700 XT] [1002:73df] (rev c1)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); CL="$(cat "$KERNEL_CMDLINE")"; ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str smallesp-no-amdgpu "$( [[ "$ML" == *"amdgpu"* ]] && echo present || echo absent )" "absent"
chk_str smallesp-cmdline-kept "$( [[ "$CL" == *"amdgpu.modeset=1"* ]] && echo yes || echo no )" "yes"

oreset; FIX_ESP_MIB=100
FIX_LSPCI="00:02.0 VGA compatible controller [0300]: Intel Corporation AlderLake-S GT1 [UHD Graphics 770] [8086:4680] (rev 0c)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str smallesp-no-i915 "$( [[ "$ML" == *"i915"* ]] && echo present || echo absent )" "absent"

oreset; FIX_ESP_MIB=1024
FIX_LSPCI="03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 22 [Radeon RX 6700 XT] [1002:73df] (rev c1)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str bigesp-amdgpu "$( [[ "$ML" == *"amdgpu"* ]] && echo yes || echo no )" "yes"

oreset; FIX_ESP_MIB=100; GPU_EARLY_KMS_ESP_THRESHOLD=0
FIX_LSPCI="03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 22 [Radeon RX 6700 XT] [1002:73df] (rev c1)"
gpu_detect; gpu_apply_autoconfig; CASES=$((CASES + 1)); ML="$(grep '^MODULES=' "$MKINITCPIO_CONF")"
chk_str guard-off-amdgpu "$( [[ "$ML" == *"amdgpu"* ]] && echo yes || echo no )" "yes"
unset GPU_EARLY_KMS_ESP_THRESHOLD; FIX_ESP_MIB=0
rm -rf "$OTMP"; unset GPU_ACPI_DEVICES_PATH GPU_POWER_SUPPLY_PATH

echo "----"
# ── target kernel + the stranded-module probe ───────────────────────────────
# A package query cannot see a module built for a kernel that has since moved.
# The orchestration section above stubs these probes so its own fixtures stay
# honest; re-source to get the real ones back before testing them directly.
source "$DIR/gpu-config.sh"
KDIR="$(mktemp -d)"
mkdir -p "$KDIR/6.17.1-arch1-1" "$KDIR/6.17.4-arch1-1" "$KDIR/6.17.9-headers-only"
for k in 6.17.1-arch1-1 6.17.4-arch1-1; do : > "$KDIR/$k/vmlinuz"; echo linux > "$KDIR/$k/pkgbase"; done
echo linux > "$KDIR/6.17.9-headers-only/pkgbase"   # headers left a bare tree, no vmlinuz
_gpu_module_dirs() { printf '%s\n' "$KDIR"/*/; }
_gpu_uname_r() { echo "not-a-tree-here"; }   # the installer case: nothing matches

chk_str tk-newest-bootable "$(gpu_target_kernel)" "6.17.4-arch1-1"; CASES=$((CASES + 1))

# On a live system the running kernel is the answer, even when an older or a
# stock-named tree also qualifies.
_gpu_uname_r() { echo "6.17.1-arch1-1"; }
chk_str tk-running-wins "$(gpu_target_kernel)" "6.17.1-arch1-1"; CASES=$((CASES + 1))
_gpu_uname_r() { echo "not-a-tree-here"; }

# A machine booting linux-lts or linux-zen has a real kernel and a real driver.
# Answering "none" here would strip the config off a card that works.
LTS="$(mktemp -d)"; mkdir -p "$LTS/6.12.40-1-lts"
: > "$LTS/6.12.40-1-lts/vmlinuz"; echo linux-lts > "$LTS/6.12.40-1-lts/pkgbase"
_gpu_module_dirs() { printf '%s\n' "$LTS"/*/; }
chk_str tk-nonstock-fallback "$(gpu_target_kernel)" "6.12.40-1-lts"; CASES=$((CASES + 1))
_gpu_modinfo() { [[ "$1" == "6.12.40-1-lts" ]]; }
chk_str tk-nonstock-configured "$(nvidia_module_present && echo yes || echo no)" "yes"; CASES=$((CASES + 1))
rm -rf "$LTS"
_gpu_module_dirs() { printf '%s\n' "$KDIR"/*/; }

# a tree with no kernel image must never be chosen, however new it sorts
: > "$KDIR/6.17.9-headers-only/pkgbase"; echo linux > "$KDIR/6.17.9-headers-only/pkgbase"
chk_str tk-skips-headers-only "$(gpu_target_kernel)" "6.17.4-arch1-1"; CASES=$((CASES + 1))

# module present for the booting kernel -> true
_gpu_modinfo() { [[ "$1" == "6.17.4-arch1-1" && "$2" == nvidia ]]; }
chk_str mod-present "$(nvidia_module_present && echo yes || echo no)" "yes"; CASES=$((CASES + 1))

# An index that has not caught up must not read as "no driver": the file in the
# tree is the same answer. Proven necessary, modinfo finds nothing until depmod
# has run even with the module sitting on disk.
_gpu_modinfo() { return 1; }
_gpu_module_file() { [[ "$1" == "6.17.4-arch1-1" ]]; }
chk_str mod-file-fallback "$(nvidia_module_present && echo yes || echo no)" "yes"; CASES=$((CASES + 1))
_gpu_module_file() { return 1; }
chk_str mod-neither "$(nvidia_module_present && echo yes || echo no)" "no"; CASES=$((CASES + 1))

# THE FIELD BUG: module exists only for the kernel that was replaced
_gpu_modinfo() { [[ "$1" == "6.17.1-arch1-1" && "$2" == nvidia ]]; }
chk_str mod-stranded "$(nvidia_module_present && echo yes || echo no)" "no"; CASES=$((CASES + 1))
chk_str mod-stranded-explicit "$(nvidia_module_present 6.17.1-arch1-1 && echo yes || echo no)" "yes"; CASES=$((CASES + 1))

# no bootable tree at all -> false, never a crash
_gpu_module_dirs() { printf '%s\n' /nonexistent-xyz/*/; }
chk_str tk-none "$(gpu_target_kernel)" ""; CASES=$((CASES + 1))
chk_str mod-none "$(nvidia_module_present && echo yes || echo no)" "no"; CASES=$((CASES + 1))
rm -rf "$KDIR"

# ── gpu_classify_nvidia_driver: generation map + installed-branch override ──
# The write-seam sections above re-source the lib, which restores the real
# pacman probe; pin the fixture again so these cases stay hermetic.
_gpu_installed_nvidia_branch() { printf '%s' "$FIX_INSTALLED_BRANCH"; }
FIX_OPEN_DKMS=no
_gpu_installed_nvidia_open_dkms() { [[ "$FIX_OPEN_DKMS" == yes ]]; }
_gpu_nvidia_module_pkg_installed() { return 1; }
classify() { NVIDIA_GEN="$1"; FIX_INSTALLED_BRANCH="$2"; CASES=$((CASES + 1)); gpu_classify_nvidia_driver; }

# Fresh systems: nothing installed, the generation decides.
classify turing "";   chk cls-turing NVIDIA_DRIVER_FAMILY nvidia-open
chk_str cls-turing-repo "${NVIDIA_REPO_PKGS[0]}" nvidia-open
classify maxwell "";  chk cls-maxwell NVIDIA_DRIVER_FAMILY nvidia-580xx
chk_str cls-maxwell-local "${NVIDIA_LOCAL_PKGS[0]}" nvidia-580xx-dkms
# Kepler's and Fermi's branches predate GBM: those cards stay on nouveau.
classify kepler "";   chk cls-kepler NVIDIA_DRIVER_FAMILY nouveau
chk_str cls-kepler-no-local "${#NVIDIA_LOCAL_PKGS[@]}" 0
classify fermi "";    chk cls-fermi NVIDIA_DRIVER_FAMILY nouveau
chk_str cls-fermi-repo "${NVIDIA_REPO_PKGS[*]}" "xf86-video-nouveau mesa lib32-mesa"
classify prefermi ""; chk cls-prefermi NVIDIA_DRIVER_FAMILY nouveau
classify none "";     chk cls-none NVIDIA_DRIVER_FAMILY nouveau

# THE REPAIR CASE: a legacy edition runs 580xx that the online repos do not
# carry. The installed branch must win over every generation verdict so a
# re-provision keeps the driver that is working instead of migrating it.
classify maxwell 580xx; chk cls-installed-match NVIDIA_DRIVER_FAMILY nvidia-580xx
classify turing 580xx;  chk cls-installed-over-turing NVIDIA_DRIVER_FAMILY nvidia-580xx
chk_str cls-installed-no-repo "${#NVIDIA_REPO_PKGS[@]}" 0
classify kepler 470xx;  chk cls-installed-470 NVIDIA_DRIVER_FAMILY nvidia-470xx
classify fermi 390xx;   chk cls-installed-390 NVIDIA_DRIVER_FAMILY nvidia-390xx
chk_str cls-installed-390-local "${NVIDIA_LOCAL_PKGS[*]}" "nvidia-390xx-dkms nvidia-390xx-utils"
# An installed branch that cannot drive the card is no driver to keep: the
# 580xx a Kepler card inherits from the legacy edition's image, say.
classify kepler 580xx;  chk cls-installed-not-driving NVIDIA_DRIVER_FAMILY nouveau
classify fermi 470xx;   chk cls-installed-not-driving-fermi NVIDIA_DRIVER_FAMILY nouveau
classify turing 390xx;  chk cls-installed-not-driving-turing NVIDIA_DRIVER_FAMILY nvidia-open

# An unrecognized probe answer must not zero the result; the map still runs.
classify maxwell bogus; chk cls-installed-bogus NVIDIA_DRIVER_FAMILY nvidia-580xx
FIX_INSTALLED_BRANCH=""

# The DKMS build of the open driver is installed: the family is the same and
# the package named is the one that is there, since pacman refuses the
# prebuilt name on such a machine.
FIX_OPEN_DKMS=yes
classify turing "";     chk cls-open-dkms-family NVIDIA_DRIVER_FAMILY nvidia-open
chk_str cls-open-dkms-pkgs "${NVIDIA_REPO_PKGS[*]}" "nvidia-open-dkms nvidia-utils nvidia-settings lib32-nvidia-utils libva-nvidia-driver libva-utils"
classify turing 580xx;  chk cls-open-dkms-frozen-wins NVIDIA_DRIVER_FAMILY nvidia-580xx
classify prefermi "";   chk_str cls-open-dkms-nouveau "${NVIDIA_REPO_PKGS[0]}" xf86-video-nouveau
FIX_OPEN_DKMS=no

# Without Arch's kernel the prebuilt nvidia-open would install it, since it
# depends on linux by name, so the DKMS build is asked for instead.
NKDIR="$(mktemp -d)"
nk() { mkdir -p "$NKDIR/$1"; : > "$NKDIR/$1/vmlinuz"; echo "$2" > "$NKDIR/$1/pkgbase"; }
_gpu_module_dirs() { printf '%s\n' "$NKDIR"/*/; }
nk 7.3.6-1-mainstream mainstream
classify turing "";     chk_str cls-mainstream-only "${NVIDIA_REPO_PKGS[0]}" nvidia-open-dkms
chk cls-mainstream-only-family NVIDIA_DRIVER_FAMILY nvidia-open
nk 7.3.6-1-mainstream-performance mainstream-performance
classify turing "";     chk_str cls-mainstream-both "${NVIDIA_REPO_PKGS[0]}" nvidia-open-dkms
classify maxwell "";    chk_str cls-mainstream-maxwell "${NVIDIA_LOCAL_PKGS[0]}" nvidia-580xx-dkms
nk 7.3.6-arch1-1 linux
classify turing "";     chk_str cls-stock-beside-mainstream "${NVIDIA_REPO_PKGS[0]}" nvidia-open
# A headers-only tree is no kernel, so it does not count as Arch's.
rm -f "$NKDIR/7.3.6-arch1-1/vmlinuz"
classify turing "";     chk_str cls-stock-headers-only "${NVIDIA_REPO_PKGS[0]}" nvidia-open-dkms
rm -rf "$NKDIR"
# No kernel to go by keeps the prebuilt pick, as gpu-drivers then installs linux.
_gpu_module_dirs() { printf '%s\n' /nonexistent-xyz/*/; }
classify turing "";     chk_str cls-no-kernel "${NVIDIA_REPO_PKGS[0]}" nvidia-open

# ── resume=: only the swap in use, only beside a plain root ─────────────────
# Hibernation writes all of memory to the swap, so a plain swap beside an
# encrypted root leaves the keys on disk in the clear, and resume=PARTUUID=
# cannot name an encrypted swap. The real _gpu_swap_partuuid runs here (the
# re-source above restored it); only the system probes are fixtured, except
# fstab, which the real findmnt reads from a fixture file.
RTMP="$(mktemp -d)"; export KERNEL_CMDLINE="$RTMP/cmdline" FSTAB_FILE="$RTMP/fstab" NO_HIBERNATE_DROPIN="$RTMP/no-hibernate.conf"
HAS_INTEL=false HAS_AMD=false HAS_NVIDIA=false IS_HYBRID=false NVIDIA_GEN=none NVIDIA_PCI_DEC=0
_gpu_esp_mib() { echo 0; }
FIX_SWAPS=""; FIX_ROOT=""; FIX_BLOCK=""
declare -A FIX_STACK=(
    [/dev/nvme0n1p2]='part btrfs\ndisk '
    [/dev/mapper/root]='crypt btrfs\npart crypto_LUKS\ndisk '
    [/dev/nvme0n1p3]='part swap\ndisk '
    [/dev/sdz2]='part swap\ndisk '
    [/dev/sdz3]='part swap\ndisk '
    [/dev/dm-1]='crypt swap\npart crypto_LUKS\ndisk '
    [/dev/dm-2]='crypt swap\npart \ndisk '
    [/dev/dm-3]='lvm swap\npart LVM2_member\ndisk '
)
declare -A FIX_PARTUUID=(
    [/dev/nvme0n1p3]=aaaa-1111 [/dev/sdz2]=bbbb-2222 [/dev/sdz3]=cccc-3333
    [/dev/nvme0n1p2]=root-0000
)
_gpu_proc_swaps()   { printf 'Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n'; [[ -z "$FIX_SWAPS" ]] || printf '%b\n' "$FIX_SWAPS"; }
_gpu_root_source()  { printf '%s\n' "$FIX_ROOT"; }
_gpu_dev_stack()    { [[ -z "${FIX_STACK[$1]:-}" ]] || printf '%b\n' "${FIX_STACK[$1]}"; }
_gpu_dev_partuuid() { printf '%s\n' "${FIX_PARTUUID[$1]:-}"; }
_gpu_is_block()     { [[ " $FIX_BLOCK " == *" $1 "* ]]; }
ZRAM='/dev/zram0\tpartition\t8388604\t0\t100'
active() { printf '%s\tpartition\t8388604\t0\t-2' "$1"; }

# Runs the autoconfig on a given command line (default: one without resume=),
# keeping what it says on stderr in RERR and the line it leaves in RCL.
RBASE='root=PARTUUID=root-0000 rw quiet'
resume_run() {
    printf '%s\n' "${1:-$RBASE}" > "$KERNEL_CMDLINE"
    RERR="$(gpu_apply_autoconfig 2>&1 >/dev/null)"; CASES=$((CASES + 1))
    RCL="$(cat "$KERNEL_CMDLINE")"
}
resume_tok() { grep -oE '(^| )resume=[^ ]*' <<<"$RCL" | tr -d ' ' | paste -sd' ' -; }

# Plain root, plain swap partition turned on: resume= names that partition.
FIX_ROOT=/dev/nvme0n1p2; FIX_SWAPS="$ZRAM\n$(active /dev/nvme0n1p3)"; : > "$FSTAB_FILE"
resume_run
chk_str resume-plain "$(resume_tok)" "resume=PARTUUID=aaaa-1111"
chk_str resume-plain-quiet "$RERR" ""
# The same, where the install already turned hibernation off: it stays off.
printf '[Sleep]\nAllowHibernation=no\n' > "$NO_HIBERNATE_DROPIN"; resume_run
chk_str resume-install-said-no "$RCL" "$RBASE"
chk_str resume-install-said-no-quiet "$RERR" ""
rm -f "$NO_HIBERNATE_DROPIN"

# Encrypted root beside a plain swap. Hibernating would write the
# memory holding the root's key to that partition unencrypted.
FIX_ROOT=/dev/mapper/root; resume_run
chk_str resume-luks-root "$(resume_tok)" ""
chk_str resume-luks-root-line "$RCL" "$RBASE"
chk_str resume-luks-root-says "$( [[ "$RERR" == *"/dev/nvme0n1p3: the root is encrypted and this swap is not"* ]] && echo yes || echo no )" "yes"
chk_str resume-luks-root-one-line "$(grep -c . <<<"$RERR")" "1"

# Plain root, encrypted swap: LUKS or a plain dm-crypt mapping alike.
FIX_ROOT=/dev/nvme0n1p2; FIX_SWAPS="$ZRAM\n$(active /dev/dm-1)"; resume_run
chk_str resume-luks-swap "$(resume_tok)" ""
chk_str resume-luks-swap-says "$( [[ "$RERR" == *"/dev/dm-1: it is encrypted"* ]] && echo yes || echo no )" "yes"
FIX_SWAPS="$(active /dev/dm-2)"; resume_run
chk_str resume-dmcrypt-swap "$(resume_tok)" ""
chk_str resume-dmcrypt-swap-says "$( [[ "$RERR" == *"/dev/dm-2: it is encrypted"* ]] && echo yes || echo no )" "yes"

# An encrypted swap named in fstab but not open: a /dev/mapper path with no
# device node is still judged, and still is not a target.
FIX_SWAPS=""; printf '/dev/mapper/cswap none swap defaults 0 0\n' > "$FSTAB_FILE"; resume_run
chk_str resume-mapper-closed "$(resume_tok)" ""
chk_str resume-mapper-closed-says "$( [[ "$RERR" == *"/dev/mapper/cswap"* ]] && echo yes || echo no )" "yes"
: > "$FSTAB_FILE"

# A swap on LVM has no partition to name.
FIX_SWAPS="$(active /dev/dm-3)"; resume_run
chk_str resume-lvm-swap "$(resume_tok)" ""
chk_str resume-lvm-swap-says "$( [[ "$RERR" == *"not a plain partition"* ]] && echo yes || echo no )" "yes"

# zram only, or a swap file only: nothing to resume from, and nothing to say.
FIX_SWAPS="$ZRAM"; resume_run
chk_str resume-zram-only "$RCL" "$RBASE"
chk_str resume-zram-only-quiet "$RERR" ""
FIX_SWAPS='/swapfile\tfile\t8388604\t0\t-2'; printf '/swapfile none swap defaults 0 0\n' > "$FSTAB_FILE"; FIX_BLOCK=""
resume_run
chk_str resume-swapfile-only "$RCL" "$RBASE"
chk_str resume-swapfile-only-quiet "$RERR" ""
# A swap file in use beside a partition fstab names but that is not on: the
# image goes to the file, so the partition is not the one to resume from.
printf '/swapfile none swap defaults 0 0\n/dev/sdz3 none swap defaults 0 0\n' > "$FSTAB_FILE"; FIX_BLOCK="/dev/sdz3"
resume_run
chk_str resume-swapfile-beside-idle-part "$RCL" "$RBASE"
chk_str resume-swapfile-beside-idle-part-quiet "$RERR" ""
FIX_BLOCK=""
# zram set up through fstab rather than zram-generator is still only memory.
FIX_SWAPS="$ZRAM"; printf '/dev/zram0 none swap defaults,discard,pri=100,x-systemd.makefs 0 0\n' > "$FSTAB_FILE"; FIX_BLOCK="/dev/zram0"
resume_run
chk_str resume-zram-fstab "$RCL" "$RBASE"
chk_str resume-zram-fstab-quiet "$RERR" ""
FIX_BLOCK=""
: > "$FSTAB_FILE"

# A resume= already on the line is the owner's own setup and stays as it is,
# resume_offset= with it.
FIX_SWAPS="$(active /dev/nvme0n1p3)"; OWN="$RBASE resume=UUID=0f0f-mine resume_offset=533760"
resume_run "$OWN"
chk_str resume-existing-kept "$RCL" "$OWN"
chk_str resume-existing-quiet "$RERR" ""
# Even one only in the line the writer would seed from, as on a machine with
# no /etc/kernel/cmdline yet (the seed is stubbed inside the subshell only).
rm -f "$KERNEL_CMDLINE"
RERR="$(_gpu_cmdline_current() { printf '%s\n' "$OWN"; }; gpu_apply_autoconfig 2>&1 >/dev/null)"; CASES=$((CASES + 1))
chk_str resume-existing-seed "$( [[ -f "$KERNEL_CMDLINE" ]] && echo written || echo untouched )" "untouched"

# Two swap partitions, only one turned on: the one in use, not the first on
# the disks, which may be another system's.
FIX_SWAPS="$ZRAM\n$(active /dev/sdz3)"
printf '/dev/sdz2 none swap defaults 0 0\n/dev/sdz3 none swap defaults 0 0\n' > "$FSTAB_FILE"; FIX_BLOCK="/dev/sdz2 /dev/sdz3"
resume_run
chk_str resume-active-one "$(resume_tok)" "resume=PARTUUID=cccc-3333"
# None turned on: fstab decides, and a noauto line keeps its swap off.
FIX_SWAPS="$ZRAM"
printf '/dev/sdz2 none swap noauto 0 0\n/swapfile none swap defaults 0 0\n/dev/sdz3 none swap defaults 0 0\n' > "$FSTAB_FILE"
resume_run
chk_str resume-fstab-noauto "$(resume_tok)" "resume=PARTUUID=cccc-3333"
: > "$FSTAB_FILE"; FIX_BLOCK=""

# A root lsblk cannot place is never assumed plain.
FIX_ROOT="rpool/ROOT/arch"; FIX_SWAPS="$(active /dev/nvme0n1p3)"; resume_run
chk_str resume-root-unknown "$(resume_tok)" ""
chk_str resume-root-unknown-says "$( [[ "$RERR" == *"could not be determined"* ]] && echo yes || echo no )" "yes"

# The ISO install decides hibernation itself and overrides the probe with a
# no-op: the library then adds nothing and says nothing, even on a layout it
# would otherwise pick.
FIX_ROOT=/dev/nvme0n1p2; FIX_SWAPS="$(active /dev/nvme0n1p3)"
_gpu_swap_partuuid() { :; }
resume_run
chk_str resume-override-off "$RCL" "$RBASE"
chk_str resume-override-quiet "$RERR" ""
rm -rf "$RTMP"; unset FSTAB_FILE

# ── gpu_live_needs_nouveau: the live session's driver for an older card ─────
# Hermetic again: the sections above re-sourced the lib and changed the probes.
_gpu_installed_nvidia_branch() { printf '%s' "$FIX_INSTALLED_BRANCH"; }
_gpu_lspci_nn() { printf '%s\n' "$FIX_LSPCI"; }
_gpu_lspci()    { printf '%s\n' "$FIX_LSPCI"; }
_gpu_sys_vendor() { printf '%s' "$FIX_SYSVENDOR"; }
LTMP="$(mktemp -d)"; export GPU_PCI_DEVICES_PATH="$LTMP/pci" GPU_DRM_PATH="$LTMP/drm"
pcidev() {  # pcidev <slot> <vendor> <boot_vga>
    mkdir -p "$GPU_PCI_DEVICES_PATH/$1"
    echo 0x030000 > "$GPU_PCI_DEVICES_PATH/$1/class"; echo "$2" > "$GPU_PCI_DEVICES_PATH/$1/vendor"; echo "$3" > "$GPU_PCI_DEVICES_PATH/$1/boot_vga"
}
NV_MAXWELL="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GP107 [GeForce GTX 1050 Ti] [10de:1c82] (rev a1)"
NV_KEPLER="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GK208B [GeForce GT 710] [10de:128b] (rev a1)"
NV_FERMI="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GF110 [GeForce GTX 580] [10de:1080] (rev a1)"
NV_TESLA="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GT216 [GeForce GT 220] [10de:0a20] (rev a2)"
NV_TURING="01:00.0 VGA compatible controller [0300]: NVIDIA Corporation TU104 [GeForce RTX 2080] [10de:1e87] (rev a1)"
NV_OPTIMUS="00:02.0 VGA compatible controller [0300]: Intel Corporation HD Graphics 630 [8086:591b] (rev 04)
01:00.0 3D controller [0302]: NVIDIA Corporation GM107M [GeForce GTX 960M] [10de:139b] (rev a2)"
live() {  # live <name> <lspci> <installed branch> <want>
    CASES=$((CASES + 1)); FIX_LSPCI="$2"; FIX_SYSVENDOR=""; FIX_INSTALLED_BRANCH="$3"
    gpu_detect || true
    chk_str "live-$1" "$(gpu_live_needs_nouveau && echo nouveau || echo keep)" "$4"
}
# A desktop: the NVIDIA card is the only display device.
rm -rf "$GPU_PCI_DEVICES_PATH"; pcidev 0000:01:00.0 0x10de 1
live maxwell "$NV_MAXWELL" "" nouveau
live kepler "$NV_KEPLER" "" nouveau
live fermi "$NV_FERMI" "" nouveau
live prefermi "$NV_TESLA" "" nouveau
live turing "$NV_TURING" "" keep
# The legacy edition carries 580xx, which drives Maxwell to Volta itself.
live legacy-edition-maxwell "$NV_MAXWELL" 580xx keep
live legacy-edition-kepler "$NV_KEPLER" 580xx nouveau
live legacy-edition-turing "$NV_TURING" 580xx keep
live no-nvidia "03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 22 [Radeon RX 6700 XT] [1002:73df] (rev c1)" "" keep
# A hybrid laptop: the Intel GPU drives the screen, so the session stays on it.
rm -rf "$GPU_PCI_DEVICES_PATH"; pcidev 0000:00:02.0 0x8086 1; pcidev 0000:01:00.0 0x10de 0
live hybrid-igpu "$NV_OPTIMUS" "" keep
# Firmware that marks neither as the boot GPU: the panel on the Intel GPU decides.
echo 0 > "$GPU_PCI_DEVICES_PATH/0000:00:02.0/boot_vga"
mkdir -p "$GPU_DRM_PATH/card0/device" "$GPU_DRM_PATH/card0-eDP-1"
echo 0x8086 > "$GPU_DRM_PATH/card0/device/vendor"; echo connected > "$GPU_DRM_PATH/card0-eDP-1/status"
live hybrid-ambiguous "$NV_OPTIMUS" "" keep
# A laptop switched to the NVIDIA GPU at its MUX: that card is the display.
echo 1 > "$GPU_PCI_DEVICES_PATH/0000:01:00.0/boot_vga"
live hybrid-mux "$NV_OPTIMUS" "" nouveau
unset GPU_PCI_DEVICES_PATH GPU_DRM_PATH; rm -rf "$LTMP"; FIX_INSTALLED_BRANCH=""
# Which branch drives which generation.
drives() { CASES=$((CASES + 1)); chk_str "drives-$1-$2" "$(_gpu_branch_drives "$1" "$2" && echo yes || echo no)" "$3"; }
drives mainline turing yes; drives mainline maxwell no
drives 580xx maxwell yes; drives 580xx turing yes; drives 580xx kepler no
drives 470xx kepler yes; drives 470xx fermi no
drives 390xx fermi yes; drives 390xx turing no; drives none maxwell no

if [[ $FAILS -eq 0 ]]; then echo "gpu_detect: all $CASES cases PASS"; exit 0
else echo "gpu_detect: $FAILS assertion(s) FAILED across $CASES cases"; exit 1; fi
