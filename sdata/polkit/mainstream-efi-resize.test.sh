#!/usr/bin/env bash
# mainstream-efi-resize.test.sh: test suite for the old EFI partition mirror in
# sdata/polkit/mainstream-efi-resize: mirror_old_esp, old_esp_loaders_match, retire_old_esp and
# esp_has_other_files.
#
# Everything runs on temporary directories and stand-ins: nothing is mounted and no root is needed.
set -u
export LC_ALL=C

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
HELPER="${HELPER:-$SCRIPT_DIR/mainstream-efi-resize}"
ME="${BASH_SOURCE[0]##*/}"

if ! command -v rsync >/dev/null 2>&1; then
    echo "$ME: rsync is not installed, and these tests run the real copy; install rsync first." >&2
    exit 2
fi
if [[ ! -r "$HELPER" ]]; then
    echo "$ME: cannot read the helper at $HELPER" >&2
    exit 2
fi
# The mirror runs only when the new partition is a block device; any device node stands in for it.
BLOCK_DEV=/dev/loop0
[[ -b "$BLOCK_DEV" ]] || BLOCK_DEV="$(find /dev -maxdepth 1 -type b -print -quit 2>/dev/null)"
if [[ ! -b "$BLOCK_DEV" ]]; then
    echo "$ME: no block device in /dev to stand in for the EFI partition" >&2
    exit 2
fi

W="$(mktemp -d)" || exit 2
cleanup() {
    # Some cases make files unreadable; a run that stops early would otherwise leave them behind.
    chmod -R u+rwX -- "${W:?}" 2>/dev/null
    rm -rf -- "${W:?}"
}
trap cleanup EXIT

# The functions run as the helper has them, except that the machine id comes from a fixture file.
lift() {
    local body
    body="$(awk -v head="$1() {" 'index($0, head) == 1 { on = 1 } on { print } on && /^}/ { exit }' "$HELPER" \
        | sed 's#/etc/machine-id#$FAKE_MID_FILE#g')"
    if [[ -z "$body" ]]; then
        echo "$ME: $1 was not found in $HELPER" >&2
        exit 2
    fi
    eval "$body"
}
lift root_lock_file
lift old_esp_loaders_match
lift mirror_old_esp
lift retire_old_esp
lift esp_has_other_files

PASS=0 FAIL=0
chk() {
    if [[ "$2" == "$3" ]]; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
        printf 'FAIL %s: got [%s] want [%s]\n' "$1" "$2" "$3"
    fi
}

MID=0123456789abcdef0123456789abcdef
FOREIGN=othermachine0000000000000000000
OLD_STAMP='2026-01-01 00:00'
RESIZE_LOCK="$W/lock" FAKE_MID_FILE="$W/machine-id" RETIRE_STATE="$W/state" RSYNC_LOG="$W/rsync.log"
declare -A FREE=([staged]=1000000000 [single]=0)

read_retire_state() { mp="$W/new"; old=oldguid; guid=newguid; }
blkid() { echo "$BLOCK_DEV"; }
esp_mount_source() { echo "$BLOCK_DEV"; }
mount_old_esp() { old_dev=/dev/fake-old; o="$W/old"; }
umount() { :; }
log_note() { printf '%s\n' "$1" >> "$W/notes"; }
mirror_note() { log_note "$1"; }
emit_progress() { :; }
nvram_skipped() { return 0; }
hand_over_esp_id() { HANDED=1; }
# RSYNC_FAIL is an exit the copy returns without copying, RSYNC_AFTER one it returns after copying,
# DRY_FAIL fails the room probe. FAKE_FREE is the free space in blocks of 4 KiB.
RSYNC_FAIL="" RSYNC_AFTER="" DRY_FAIL="" FAKE_FREE="" FAKE_STATFAIL=""
rsync() {
    [[ " $* " == *" --dry-run "* ]] || printf '%s\n' "$*" >> "$RSYNC_LOG"
    [[ -z "$DRY_FAIL" || " $* " != *" --dry-run "* ]] || return 12
    [[ -z "$RSYNC_FAIL" || " $* " == *" --dry-run "* ]] || return "$RSYNC_FAIL"
    command rsync "$@" || return
    [[ -z "$RSYNC_AFTER" || " $* " == *" --dry-run "* ]] || return "$RSYNC_AFTER"
}
stat() {
    if [[ "$1" == -f && -n "$FAKE_STATFAIL" ]]; then return 1; fi
    if [[ "$1" == -f && -n "$FAKE_FREE" ]]; then echo "$FAKE_FREE 4096"; else command stat "$@"; fi
}

put() { mkdir -p -- "${1%/*}"; printf '%s' "$2" > "$1"; [[ "$1" != "$W/old/"* ]] || touch -d "$OLD_STAMP" -- "$1"; }
big() { mkdir -p -- "${1%/*}"; head -c 300000 /dev/urandom > "$1"; }
unread() { put "$1" "unreadable"; chmod 000 -- "$1"; }
rd() { cat -- "$1" 2>/dev/null || echo missing; }
notes() { if [[ -f "$W/notes" ]]; then wc -l < "$W/notes"; else echo 0; fi; }
staging() { find "$W/old" -name '.~tmp~' | wc -l; }
same_as_new() { if cmp -s -- "$W/new/$1" "$W/old/$1"; then echo new; else echo old; fi; }
snap() { (cd "$W/old" && find . -printf '%y %p\n' | sort && find . -type f -exec md5sum {} + | sort); }
fullsnap() { snap; (cd "$W/old" && find . -type f -printf '%p %s %T@\n' | sort); }
# A file size limit stands in for a partition that runs out of room partway through a write.
failrun() { ( trap '' XFSZ; ulimit -f 100; mirror_old_esp ); }
roomrun() { rm -f -- "$RSYNC_LOG"; FAKE_FREE="$1" mirror_old_esp; }
mode() {
    if [[ ! -s "$RSYNC_LOG" ]]; then echo none
    elif grep -q -- '--delay-updates' "$RSYNC_LOG"; then echo staged
    elif grep -q -- ' --delete ' "$RSYNC_LOG"; then echo single
    else echo other; fi
}

reset() {
    rm -rf -- "$W/new" "$W/old" "$W/notes"
    printf '%s\n' "${1:-$MID}" > "$FAKE_MID_FILE"
    put "$W/new/EFI/limine/BOOTX64.EFI" "loader-new"
    put "$W/new/limine.conf" "menu-new"
    put "$W/old/EFI/limine/BOOTX64.EFI" "loader-old"
    put "$W/old/limine.conf" "menu-old"
    put "$W/old/$FOREIGN/k/vmlinuz" "foreign"
}
noUKIset() {
    reset
    put "$W/new/$MID/mainstream/initramfs-mainstream.img" "initrd-new"
    put "$W/new/$MID/mainstream/vmlinuz-mainstream" "kernel-new"
    put "$W/new/$MID/added/initramfs-added.img" "added-new"
    put "$W/old/$MID/mainstream/initramfs-mainstream.img" "initrd-old"
    put "$W/old/$MID/mainstream/vmlinuz-mainstream" "kernel-old"
    put "$W/old/$MID/removed/vmlinuz-removed" "gone"
    put "$W/old/$MID/limine_history/oldsnap/vmlinuz" "snap-old"
}
roomset() { noUKIset; big "$W/new/$MID/mainstream/vmlinuz-mainstream"; }
sameloader() { noUKIset; put "$W/new/EFI/limine/BOOTX64.EFI" "loader-old"; }
bootset() {
    noUKIset
    put "$W/new/EFI/BOOT/BOOTX64.EFI" "Limine 9 new"; put "$W/old/EFI/BOOT/BOOTX64.EFI" "Limine 9 old"
    put "$W/new/EFI/Linux/${MID}_a.efi" "uki-a-new"; put "$W/old/EFI/Linux/${MID}_z.efi" "uki-z-old"
}
foreign_tmp() {
    put "$W/old/EFI/Microsoft/.~tmp~/msfile" "ms"
    put "$W/old/EFI/systemd/.~tmp~/sdfile" "sd"
    put "$W/old/EFI/BOOT/BOOTX64.EFI" "another loader"
    put "$W/old/EFI/BOOT/.~tmp~/bootfile" "boot"
    put "$W/old/EFI/limine/.~tmp~/stale" "ours"
    put "$W/old/EFI/Linux/.~tmp~/stale" "ours"
    put "$W/old/$MID/mainstream/.~tmp~/stale" "ours"
}
fixture() {
    case $1 in
        noUKI) roomset ;;
        UKI) reset
             put "$W/new/EFI/Linux/${MID}_mainstream.efi" "uki-new"; put "$W/new/EFI/Linux/mainstream_extra.efi" "uki2-new"
             put "$W/new/EFI/Linux/someoneelse.efi" "foreign-uki"; put "$W/old/EFI/Linux/${MID}_mainstream.efi" "uki-old"
             put "$W/old/EFI/Linux/${MID}_gone.efi" "gone"; put "$W/old/$MID/mainstream/vmlinuz-mainstream" "kernel-old" ;;
        boot) bootset ;;
        badmid) reset "not-a-machine-id"; put "$W/new/not-a-machine-id/k/vmlinuz" "kernel-new" ;;
        upper) reset "${MID^^}"; put "$W/new/$MID/mainstream/vmlinuz-mainstream" "kernel-new" ;;
        foreign) reset; put "$W/new/$MID/mainstream/vmlinuz-mainstream" "kernel-new"; foreign_tmp
                 rm -rf -- "$W/old/EFI/limine/.~tmp~" "$W/old/EFI/Linux/.~tmp~" "$W/old/$MID/mainstream/.~tmp~" ;;
        samemenu) roomset; cp -- "$W/new/limine.conf" "$W/old/limine.conf" ;;
        notours) reset; rm -rf -- "$W/old/EFI" "$W/old/limine.conf"; put "$W/new/$MID/k/vmlinuz" "kernel-new" ;;
    esac
}

# Without UKIs: the kernel folder follows the menu, snapshots stay as they are.
reset
put "$W/new/$MID/mainstream/vmlinuz-mainstream" "kernel-new"
put "$W/new/$MID/mainstream/initramfs-mainstream.img" "initrd-new"
put "$W/new/$MID/limine_history/snap1/vmlinuz" "snap-new"
put "$W/old/$MID/mainstream/vmlinuz-mainstream" "kernel-old"
put "$W/old/$MID/mainstream/initramfs-mainstream.img" "initrd-old"
put "$W/old/$MID/removed/vmlinuz-removed" "gone"
put "$W/old/$MID/limine_history/oldsnap/vmlinuz" "snap-old"
mirror_old_esp
chk noUKI-kernel "$(rd "$W/old/$MID/mainstream/vmlinuz-mainstream")" kernel-new
chk noUKI-initrd "$(rd "$W/old/$MID/mainstream/initramfs-mainstream.img")" initrd-new
chk noUKI-removed-kernel-gone "$(rd "$W/old/$MID/removed/vmlinuz-removed")" missing
chk noUKI-old-snapshot-kept "$(rd "$W/old/$MID/limine_history/oldsnap/vmlinuz")" snap-old
chk noUKI-new-snapshot-not-copied "$(rd "$W/old/$MID/limine_history/snap1/vmlinuz")" missing
chk noUKI-foreign-untouched "$(rd "$W/old/$FOREIGN/k/vmlinuz")" foreign
chk noUKI-menu "$(rd "$W/old/limine.conf")" menu-new
chk noUKI-loader "$(rd "$W/old/EFI/limine/BOOTX64.EFI")" loader-new
chk noUKI-notes "$(notes)" 0

# With UKIs: Mainstream's images are mirrored, others' are not, and no kernel folder appears.
reset
put "$W/new/EFI/Linux/${MID}_mainstream.efi" "uki-new"
put "$W/new/EFI/Linux/mainstream_extra.efi" "uki2-new"
put "$W/new/EFI/Linux/someoneelse.efi" "foreign-uki"
put "$W/old/EFI/Linux/${MID}_mainstream.efi" "uki-old"
mirror_old_esp
chk UKI-image "$(rd "$W/old/EFI/Linux/${MID}_mainstream.efi")" uki-new
chk UKI-prefixed "$(rd "$W/old/EFI/Linux/mainstream_extra.efi")" uki2-new
chk UKI-foreign-not-copied "$(rd "$W/old/EFI/Linux/someoneelse.efi")" missing
chk UKI-no-kernel-folder "$( [[ -e "$W/old/$MID" ]] && echo present || echo absent)" absent
chk UKI-menu "$(rd "$W/old/limine.conf")" menu-new

# UKIs with an old kernel folder still on the old side: the stale kernels go like stale UKIs, snapshots stay.
reset
put "$W/new/EFI/Linux/${MID}_mainstream.efi" "uki-new"
put "$W/old/$MID/mainstream/vmlinuz-mainstream" "kernel-old"
put "$W/old/$MID/limine_history/oldsnap/vmlinuz" "snap-old"
mirror_old_esp
chk UKI-old-folder-kernel-gone "$(rd "$W/old/$MID/mainstream/vmlinuz-mainstream")" missing
chk UKI-old-folder-snapshot-kept "$(rd "$W/old/$MID/limine_history/oldsnap/vmlinuz")" snap-old

# A machine id that does not validate: the folder is not touched.
reset "not-a-machine-id"
put "$W/new/not-a-machine-id/k/vmlinuz" "kernel-new"
mirror_old_esp
chk badmid-folder-not-copied "$(rd "$W/old/not-a-machine-id/k/vmlinuz")" missing
chk badmid-menu "$(rd "$W/old/limine.conf")" menu-new

# Machine id in capitals: matched in lowercase, as retire does.
reset "${MID^^}"
put "$W/new/$MID/mainstream/vmlinuz-mainstream" "kernel-new"
mirror_old_esp
chk upper-mid "$(rd "$W/old/$MID/mainstream/vmlinuz-mainstream")" kernel-new

# The copy fails: the menu stays the old one and it is said.
reset
put "$W/new/$MID/mainstream/vmlinuz-mainstream" "kernel-new"
RSYNC_FAIL=12 mirror_old_esp
chk fail-menu-kept "$(rd "$W/old/limine.conf")" menu-old
chk fail-noted "$(notes)" 1

# Nothing of Mainstream's on the old side: nothing copied.
reset
rm -rf -- "$W/old/EFI" "$W/old/limine.conf"
put "$W/new/$MID/mainstream/vmlinuz-mainstream" "kernel-new"
mirror_old_esp
chk not-ours-untouched "$( [[ -e "$W/old/$MID" || -e "$W/old/limine.conf" ]] && echo touched || echo untouched)" untouched

# A staged write that runs out of room partway leaves every file on the old partition untouched.
for where in kernel loader; do
    noUKIset
    if [[ $where == kernel ]]; then big "$W/new/$MID/mainstream/vmlinuz-mainstream"; else big "$W/new/EFI/limine/BOOTX64.EFI"; fi
    before="$(snap)"
    failrun
    chk "fatal-$where-identical" "$(snap)" "$before"
    chk "fatal-$where-noted" "$(notes)" 1
done
# Same with UKIs, the image being the one that does not fit.
reset
put "$W/new/EFI/Linux/${MID}_a.efi" "uki-a-new"
big "$W/new/EFI/Linux/${MID}_b.efi"
put "$W/old/EFI/Linux/${MID}_a.efi" "uki-a-old"
put "$W/old/EFI/Linux/${MID}_b.efi" "uki-b-old"
put "$W/old/EFI/Linux/${MID}_gone.efi" "uki-gone"
before="$(snap)"
failrun
chk fatal-UKI-identical "$(snap)" "$before"
chk fatal-UKI-noted "$(notes)" 1
# The same set with room: everything new, nothing staged left.
roomset
mirror_old_esp
chk room-kernel "$(same_as_new "$MID/mainstream/vmlinuz-mainstream")" new
chk room-initrd "$(rd "$W/old/$MID/mainstream/initramfs-mainstream.img")" initrd-new
chk room-added "$(rd "$W/old/$MID/added/initramfs-added.img")" added-new
chk room-removed "$(rd "$W/old/$MID/removed/vmlinuz-removed")" missing
chk room-snapshot "$(rd "$W/old/$MID/limine_history/oldsnap/vmlinuz")" snap-old
chk room-menu "$(rd "$W/old/limine.conf")" menu-new
chk room-no-staging "$(staging)" 0
chk room-notes "$(notes)" 0

# The new menu does not fit: nothing changes, so kernels and menu stay old together.
noUKIset; big "$W/new/limine.conf"
before="$(snap)"
failrun 2>/dev/null
chk menu-full-identical "$(snap)" "$before"
chk menu-full-noted "$(notes)" 1
# The images fit but the final flush fails: kernels and menu are new together, and it is said.
noUKIset
( sync() { return 1; }; mirror_old_esp )
chk sync-fail-kernel "$(rd "$W/old/$MID/mainstream/vmlinuz-mainstream")" kernel-new
chk sync-fail-menu "$(rd "$W/old/limine.conf")" menu-new
chk sync-fail-temp-menu-gone "$(rd "$W/old/limine.conf.new")" missing
chk sync-fail-noted "$(notes)" 1

# Killed mid-transfer: every rsync process at once, as a stopped unit would be.
retire_copy() {
    rm -rf -- "$W/rcopy"; cp -a -- "$W/old" "$W/rcopy"; rm -rf -- "$W/rcopy/$FOREIGN"
    HANDED=0
    ( mount_old_esp() { old_dev=/dev/fake-old; o="$W/rcopy"; }
      retire_old_esp "$W/new" oldguid "$BLOCK_DEV" newguid; echo "$HANDED" > "$W/handed" )
    cat -- "$W/handed"
}
killset() {
    noUKIset
    put "$W/new/EFI/BOOT/BOOTX64.EFI" "Limine 9 new"
    put "$W/old/EFI/BOOT/BOOTX64.EFI" "Limine 9 old"
    put "$W/new/EFI/limine/BOOTX64.EFI" "Limine 9 new"
    put "$W/old/EFI/limine/BOOTX64.EFI" "Limine 9 old"
    put "$W/new/EFI/Linux/${MID}_a.efi" "uki-a-new"
    put "$W/old/EFI/Linux/${MID}_a.efi" "uki-a-old"
    put "$W/old/EFI/Linux/${MID}_z.efi" "uki-z-old"
    head -c 4000000 /dev/urandom > "$W/new/EFI/Linux/${MID}_z.efi"
    rm -f -- "$W/rpid"
    # A slow copy in a process group of its own, so the kill below reaches every rsync process.
    ( rsync() { setsid rsync --bwlimit=300 "$@" & echo $! > "$W/rpid"; wait $!; }; mirror_old_esp ) &
    local sub=$! i
    for (( i = 0; i < 100; i++ )); do
        [[ -s "$W/rpid" ]] && [[ -n "$(find "$W/old" -type f -size +100k -path '*/.*' 2>/dev/null)" ]] && break
        command sleep 0.1
    done
    kill -KILL "$sub" 2>/dev/null; kill -KILL -- "-$(cat -- "$W/rpid")" 2>/dev/null
    wait "$sub" 2>/dev/null
}
killset
chk kill-left-staging "$( [[ -n "$(find "$W/old" -name '.~tmp~')" ]] && echo yes || echo no)" yes
chk kill-left-temp-menu "$(rd "$W/old/limine.conf.new")" menu-new
chk kill-kernel-old "$(rd "$W/old/$MID/mainstream/vmlinuz-mainstream")" kernel-old
chk kill-uki-old "$(rd "$W/old/EFI/Linux/${MID}_z.efi")" uki-z-old
chk kill-menu-old "$(rd "$W/old/limine.conf")" menu-old
chk kill-then-retire-hands-over "$(retire_copy)" 1
chk kill-then-retire-empty "$( [[ -e "$W/rcopy" ]] && find "$W/rcopy" -mindepth 1 | wc -l || echo 0)" 0
mirror_old_esp
chk rerun-no-staging "$(staging)" 0
chk rerun-no-temp-menu "$(rd "$W/old/limine.conf.new")" missing
chk rerun-no-rsync-temp "$(find "$W/old" -name '.*.??????' | wc -l)" 0
chk rerun-kernel-new "$(rd "$W/old/$MID/mainstream/vmlinuz-mainstream")" kernel-new
chk rerun-big-uki-new "$(same_as_new "EFI/Linux/${MID}_z.efi")" new
chk rerun-uki-new "$(rd "$W/old/EFI/Linux/${MID}_a.efi")" uki-a-new
chk rerun-boot-new "$(rd "$W/old/EFI/BOOT/BOOTX64.EFI")" "Limine 9 new"
chk rerun-menu-new "$(rd "$W/old/limine.conf")" menu-new
chk rerun-notes "$(notes)" 0
rm -f -- "$W/notes"
chk rerun-retire-hands-over "$(retire_copy)" 1
# Only rsync's own staging names go: another file left there still keeps the hand-over back.
killset
put "$W/old/EFI/Linux/.~tmp~x/keep" "x"
chk retire-other-name-kept "$(retire_copy)" 0
chk retire-other-name-file "$(rd "$W/rcopy/EFI/Linux/.~tmp~x/keep")" x

# What the resize says about older snapshots matches what retiring the partition does later: a
# partition left with files keeps its volume id, an emptied one hands it over.
own_esp() {
    rm -rf -- "${W:?}/old"
    put "$W/old/EFI/limine/BOOTX64.EFI" "Limine 9"
    put "$W/old/EFI/BOOT/BOOTX64.EFI" "Limine 9"
    put "$W/old/limine.conf" "menu"; put "$W/old/limine.conf.old" "menu"
    put "$W/old/EFI/Linux/${MID}_a.efi" "uki"; put "$W/old/EFI/Linux/Mainstream-performance.efi" "uki"
    put "$W/old/$MID/mainstream/vmlinuz-mainstream" "kernel"
    put "$W/old/loader/random-seed" "seed"
}
agree() {  # agree <name> <yes|no>
    chk "keeps-id-$1" "$(esp_has_other_files "$W/old" && echo yes || echo no)" "$2"
    chk "keeps-id-$1-as-retired" "$( [[ "$(retire_copy)" == 1 ]] && echo no || echo yes)" "$2"
}
own_esp; agree ours no
own_esp; put "$W/old/EFI/Microsoft/Boot/bootmgfw.efi" "windows"; agree windows yes
own_esp; put "$W/old/EFI/BOOT/BOOTX64.EFI" "windows"; agree windows-fallback yes
own_esp; put "$W/old/EFI/Dell/logs/a.txt" "x"; agree vendor yes
own_esp; put "$W/old/EFI/Linux/arch-linux.efi" "uki"; agree other-uki yes
own_esp; put "$W/old/loader/entries/arch.conf" "x"; agree other-loader yes

# Other systems' .~tmp~ folders stay, success or failure; only the copy's own staging is cleared.
for run in ok fail; do
    reset
    put "$W/new/$MID/mainstream/vmlinuz-mainstream" "kernel-new"
    put "$W/old/$MID/mainstream/vmlinuz-mainstream" "kernel-old"
    foreign_tmp
    code=""; [[ $run == ok ]] || code=12
    RSYNC_FAIL=$code mirror_old_esp
    chk "foreign-$run-microsoft" "$(rd "$W/old/EFI/Microsoft/.~tmp~/msfile")" ms
    chk "foreign-$run-systemd" "$(rd "$W/old/EFI/systemd/.~tmp~/sdfile")" sd
    chk "foreign-$run-boot-not-mirrored" "$(rd "$W/old/EFI/BOOT/.~tmp~/bootfile")" boot
    chk "foreign-$run-boot-loader" "$(rd "$W/old/EFI/BOOT/BOOTX64.EFI")" "another loader"
    chk "own-$run-limine-staging" "$(rd "$W/old/EFI/limine/.~tmp~/stale")" missing
    chk "own-$run-linux-staging" "$(rd "$W/old/EFI/Linux/.~tmp~/stale")" missing
    chk "own-$run-kernel-staging" "$(rd "$W/old/$MID/mainstream/.~tmp~/stale")" missing
done

# The room check: staged when the old partition holds the old set plus every changed file and the
# menu (with a 1 MiB margin), one at a time otherwise.
# Changed here: initramfs, kernel (74 blocks), added initramfs, loader and menu, one block each
# plus one: 2+75+2+2+2, plus the margin of 256+2 blocks.
roomset; roomrun 341
chk room-exact-staged "$(mode)" staged
chk room-exact-kernel "$(same_as_new "$MID/mainstream/vmlinuz-mainstream")" new
chk room-exact-menu "$(rd "$W/old/limine.conf")" menu-new
chk room-exact-notes "$(notes)" 0
roomset; roomrun 340
chk room-short-single "$(mode)" single
chk room-short-kernel "$(same_as_new "$MID/mainstream/vmlinuz-mainstream")" new
chk room-short-initrd "$(rd "$W/old/$MID/mainstream/initramfs-mainstream.img")" initrd-new
chk room-short-removed "$(rd "$W/old/$MID/removed/vmlinuz-removed")" missing
chk room-short-snapshot "$(rd "$W/old/$MID/limine_history/oldsnap/vmlinuz")" snap-old
chk room-short-menu "$(rd "$W/old/limine.conf")" menu-new
chk room-short-no-temp-menu "$(rd "$W/old/limine.conf.new")" missing
chk room-short-no-staging "$(staging)" 0
chk room-short-notes "$(notes)" 0
# A menu that is already the same takes no room.
roomset; cp -- "$W/new/limine.conf" "$W/old/limine.conf"; roomrun 339
chk room-same-menu-staged "$(mode)" staged
roomset; cp -- "$W/new/limine.conf" "$W/old/limine.conf"; roomrun 338
chk room-same-menu-single "$(mode)" single
# A big menu counts.
roomset; big "$W/new/limine.conf"; roomrun 341
chk room-big-menu-single "$(mode)" single
roomset; roomrun 1000000000
chk room-plenty-staged "$(mode)" staged
# A file that differs only in its time is copied too, so it counts: the margin plus 98+1 blocks for
# the kernel, everything else being the same.
timeset() {
    noUKIset; cp -a -- "$W/new/." "$W/old/"
    head -c 400000 /dev/zero > "$W/new/$MID/mainstream/vmlinuz-mainstream"
    cp -a -- "$W/new/$MID/mainstream/vmlinuz-mainstream" "$W/old/$MID/mainstream/vmlinuz-mainstream"
    touch -d '2024-01-01' -- "$W/old/$MID/mainstream/vmlinuz-mainstream"
}
timeset; roomrun 357
chk room-time-only-fits "$(mode)" staged
timeset; roomrun 356
chk room-time-only-short "$(mode)" single
# Nothing changed: the margin alone is enough.
noUKIset; rm -rf -- "$W/old"; cp -a -- "$W/new" "$W/old"; put "$W/old/$FOREIGN/k/vmlinuz" "foreign"
roomrun 258
chk room-no-change-staged "$(mode)" staged
chk room-no-change-notes "$(notes)" 0
chk room-no-change-no-staging "$(staging)" 0
# Room that cannot be measured: one at a time.
roomset; rm -f -- "$RSYNC_LOG"; FAKE_STATFAIL=1 mirror_old_esp
chk room-statfail-single "$(mode)" single
chk room-statfail-menu "$(rd "$W/old/limine.conf")" menu-new
roomset; rm -f -- "$RSYNC_LOG"; DRY_FAIL=1 mirror_old_esp
chk room-dryfail-single "$(mode)" single
chk room-dryfail-menu "$(rd "$W/old/limine.conf")" menu-new
# A killed staged run's leftovers are cleared before the room is measured and in either mode.
for m in single staged; do
    roomset
    put "$W/old/.~tmp~/x" "stale"; put "$W/old/EFI/limine/.~tmp~/BOOTX64.EFI" "stale"
    put "$W/old/EFI/Linux/.~tmp~/x.efi" "stale"; put "$W/old/$MID/mainstream/.~tmp~/vmlinuz-mainstream" "stale"
    put "$W/old/limine.conf.new" "stale"
    roomrun "${FREE[$m]}"
    chk "stale-$m-no-staging" "$(staging)" 0
    chk "stale-$m-no-temp-menu" "$(rd "$W/old/limine.conf.new")" missing
    chk "stale-$m-menu" "$(rd "$W/old/limine.conf")" menu-new
done

# One at a time, a fatal error keeps the old menu and says so.
roomset; before="$(fullsnap)"; RSYNC_FAIL=12 roomrun 0
chk single-fatal-menu "$(rd "$W/old/limine.conf")" menu-old
chk single-fatal-unchanged "$(fullsnap)" "$before"
chk single-fatal-noted "$(notes)" 1

# One at a time, the copy leaves Mainstream's loaders, UKIs and kernel folder as the new partition
# has them, with their source times, while snapshots and other systems' files keep theirs.
OLD_TIME="$(date -d "$OLD_STAMP" +%s)"
tree() {
    local p c t
    (cd "$W/old" && find . -mindepth 1) | while IFS= read -r p; do
        if [[ -d "$W/old/$p" ]]; then echo "d $p"; continue; fi
        if (( $(command stat -c %s -- "$W/old/$p") <= 64 )); then c="$(cat -- "$W/old/$p")"
        elif cmp -s -- "$W/old/$p" "$W/new/$p"; then c="=new"
        else c=big; fi
        t="$(command stat -c %Y -- "$W/old/$p")"
        # cp writes the menu, so its time is whenever the run happened.
        if [[ $p == ./limine.conf ]]; then t=-
        elif [[ -e "$W/new/$p" && $t == "$(command stat -c %Y -- "$W/new/$p")" ]]; then t=src
        elif [[ $t == "$OLD_TIME" ]]; then t=kept
        else t=other; fi
        echo "f $p $c $t"
    done | sort
}
# The new loader and menu beside the other machine's folder, plus the entries given.
want_tree() {
    printf '%s\n' "d ./EFI" "d ./EFI/limine" "f ./EFI/limine/BOOTX64.EFI loader-new src" "f ./limine.conf menu-new -" \
        "d ./$FOREIGN" "d ./$FOREIGN/k" "f ./$FOREIGN/k/vmlinuz foreign kept" "$@" | sort
}
# noUKIset's kernel folder once mirrored, with the kernel's content given.
mirrored_kernels() {
    printf '%s\n' "d ./$MID" "d ./$MID/added" "f ./$MID/added/initramfs-added.img added-new src" \
        "d ./$MID/limine_history" "d ./$MID/limine_history/oldsnap" \
        "f ./$MID/limine_history/oldsnap/vmlinuz snap-old kept" "d ./$MID/mainstream" \
        "f ./$MID/mainstream/initramfs-mainstream.img initrd-new src" "f ./$MID/mainstream/vmlinuz-mainstream $1 src"
}
single_want() {
    case $1 in
        noUKI|samemenu) want_tree "$(mirrored_kernels =new)" ;;
        UKI) want_tree "d ./EFI/Linux" "f ./EFI/Linux/${MID}_mainstream.efi uki-new src" \
                 "f ./EFI/Linux/mainstream_extra.efi uki2-new src" ;;
        boot) want_tree "$(mirrored_kernels kernel-new)" "d ./EFI/BOOT" "f ./EFI/BOOT/BOOTX64.EFI Limine 9 new src" \
                  "d ./EFI/Linux" "f ./EFI/Linux/${MID}_a.efi uki-a-new src" ;;
        badmid) want_tree ;;
        upper) want_tree "d ./$MID" "d ./$MID/mainstream" "f ./$MID/mainstream/vmlinuz-mainstream kernel-new src" ;;
        # The default loader path holds another system's loader here, so it is not mirrored.
        foreign) want_tree "d ./$MID" "d ./$MID/mainstream" "f ./$MID/mainstream/vmlinuz-mainstream kernel-new src" \
                     "d ./EFI/BOOT" "d ./EFI/BOOT/.~tmp~" "f ./EFI/BOOT/.~tmp~/bootfile boot kept" \
                     "f ./EFI/BOOT/BOOTX64.EFI another loader kept" "d ./EFI/Microsoft" "d ./EFI/Microsoft/.~tmp~" \
                     "f ./EFI/Microsoft/.~tmp~/msfile ms kept" "d ./EFI/systemd" "d ./EFI/systemd/.~tmp~" \
                     "f ./EFI/systemd/.~tmp~/sdfile sd kept" ;;
        notours) printf '%s\n' "d ./$FOREIGN" "d ./$FOREIGN/k" "f ./$FOREIGN/k/vmlinuz foreign kept" | sort ;;
    esac
}
for fx in noUKI UKI boot badmid upper foreign samemenu notours; do
    # A time of their own for the new files, so a copy that does not keep source times shows.
    fixture "$fx"; find "$W/new" -type f -exec touch -d '2026-06-01 00:00' -- {} +
    roomrun 0
    chk "single-$fx-tree" "$(tree)" "$(single_want "$fx")"
    chk "single-$fx-notes" "$(notes)" 0
done
# A fatal exit before any write changes nothing; it is said whenever there is a copy to make.
for fx in UKI boot badmid upper foreign samemenu notours; do
    fixture "$fx"; before="$(fullsnap)"; RSYNC_FAIL=12 roomrun 0
    chk "single-fatal-$fx-unchanged" "$(fullsnap)" "$before"
    want=1; [[ $fx != notours ]] || want=0
    chk "single-fatal-$fx-noted" "$(notes)" "$want"
done

# Exit 23 or 24 still applies the copy, so the new menu goes in beside the new loader, and it is said.
for m in staged single; do
    for code in 23 24; do
        noUKIset; RSYNC_AFTER=$code roomrun "${FREE[$m]}"
        chk "after$code-$m-loader" "$(rd "$W/old/EFI/limine/BOOTX64.EFI")" loader-new
        chk "after$code-$m-kernel" "$(rd "$W/old/$MID/mainstream/vmlinuz-mainstream")" kernel-new
        # Exit 23 or 24 still puts the rest of the set in place, in either mode.
        chk "after$code-$m-added-kept" "$(rd "$W/old/$MID/added/initramfs-added.img")" added-new
        chk "after$code-$m-removed" "$(rd "$W/old/$MID/removed/vmlinuz-removed")" missing
        chk "after$code-$m-menu" "$(rd "$W/old/limine.conf")" menu-new
        chk "after$code-$m-no-temp-menu" "$(rd "$W/old/limine.conf.new")" missing
        chk "after$code-$m-no-staging" "$(staging)" 0
        chk "after$code-$m-noted" "$(notes)" 1
    done
    # A real partial transfer: one image cannot be read.
    noUKIset; unread "$W/new/EFI/Linux/${MID}_x.efi"
    roomrun "${FREE[$m]}"
    chmod 600 -- "$W/new/EFI/Linux/${MID}_x.efi"
    chk "real23-$m-loader" "$(rd "$W/old/EFI/limine/BOOTX64.EFI")" loader-new
    chk "real23-$m-menu" "$(rd "$W/old/limine.conf")" menu-new
    chk "real23-$m-no-temp-menu" "$(rd "$W/old/limine.conf.new")" missing
    chk "real23-$m-no-staging" "$(staging)" 0
    chk "real23-$m-noted" "$(notes)" 1
done
# A menu that is already the same stays as it is on exit 23 or 24.
for run in "23 staged" "24 single"; do
    read -r code m <<< "$run"
    noUKIset; cp -- "$W/new/limine.conf" "$W/old/limine.conf"; RSYNC_AFTER=$code roomrun "${FREE[$m]}"
    chk "after$code-$m-same-menu" "$(rd "$W/old/limine.conf")" menu-new
    chk "after$code-$m-same-menu-no-temp" "$(rd "$W/old/limine.conf.new")" missing
    chk "after$code-$m-same-menu-mode" "$(mode)" "$m"
    chk "after$code-$m-same-menu-noted" "$(notes)" 1
done
# The new menu cannot be written beside the old one: no copy runs and nothing changes.
for m in staged single; do
    noUKIset; before="$(snap)"
    ( cp() { return 1; }; roomrun "${FREE[$m]}" )
    chk "menu-write-fail-$m-identical" "$(snap)" "$before"
    chk "menu-write-fail-$m-menu" "$(rd "$W/old/limine.conf")" menu-old
    chk "menu-write-fail-$m-kernel" "$(rd "$W/old/$MID/mainstream/vmlinuz-mainstream")" kernel-old
    chk "menu-write-fail-$m-no-copy" "$(mode)" none
    chk "menu-write-fail-$m-noted" "$(notes)" 1
done

# The menu follows the loader: a loader that failed to copy keeps the old menu, in either mode.
lchk() {
    chk "$1-loader" "$(rd "$W/old/EFI/limine/BOOTX64.EFI")" "$2"
    chk "$1-menu" "$(rd "$W/old/limine.conf")" "$3"
    chk "$1-kernel" "$(rd "$W/old/$MID/mainstream/vmlinuz-mainstream")" kernel-new
    chk "$1-no-temp-menu" "$(rd "$W/old/limine.conf.new")" missing
    chk "$1-no-staging" "$(staging)" 0
    chk "$1-noted" "$(notes)" 1
}
for m in staged single; do
    free=${FREE[$m]}
    noUKIset; chmod 000 -- "$W/new/EFI/limine/BOOTX64.EFI"
    roomrun "$free"; chmod 600 -- "$W/new/EFI/limine/BOOTX64.EFI"
    chk "loaderfail-$m-mode" "$(mode)" "$m"
    lchk "loaderfail-$m" loader-old menu-old
    # Another file in the loader folder counts as a loader.
    noUKIset; unread "$W/new/EFI/limine/extra.efi"
    roomrun "$free"; chmod 600 -- "$W/new/EFI/limine/extra.efi"
    lchk "limineextra-$m" loader-new menu-old
    # A loader folder that cannot be read.
    noUKIset; chmod 000 -- "$W/new/EFI/limine"
    roomrun "$free"; chmod 700 -- "$W/new/EFI/limine"
    lchk "liminedir-$m" loader-old menu-old
    # The fallback loader, when it is mirrored.
    noUKIset; put "$W/old/EFI/BOOT/BOOTX64.EFI" "Limine 9 old"; unread "$W/new/EFI/BOOT/BOOTX64.EFI"
    roomrun "$free"; chmod 600 -- "$W/new/EFI/BOOT/BOOTX64.EFI"
    lchk "bootfail-$m" loader-new menu-old
    chk "bootfail-$m-fallback" "$(rd "$W/old/EFI/BOOT/BOOTX64.EFI")" "Limine 9 old"
    # Not mirrored: another system's fallback loader is not a loader of ours.
    noUKIset; put "$W/old/EFI/BOOT/BOOTX64.EFI" "another loader"; unread "$W/new/EFI/BOOT/BOOTX64.EFI"
    unread "$W/new/EFI/Linux/${MID}_x.efi"
    roomrun "$free"; chmod 600 -- "$W/new/EFI/BOOT/BOOTX64.EFI" "$W/new/EFI/Linux/${MID}_x.efi"
    lchk "bootforeign-$m" loader-new menu-new
    # A non-loader file failing with the fallback loader mirrored: new menu beside new loaders.
    noUKIset; put "$W/old/EFI/BOOT/BOOTX64.EFI" "Limine 9 old"; put "$W/new/EFI/BOOT/BOOTX64.EFI" "Limine 9 new"
    unread "$W/new/EFI/Linux/${MID}_x.efi"
    roomrun "$free"; chmod 600 -- "$W/new/EFI/Linux/${MID}_x.efi"
    lchk "imagefail-$m" loader-new menu-new
    chk "imagefail-$m-fallback" "$(rd "$W/old/EFI/BOOT/BOOTX64.EFI")" "Limine 9 new"
done

# One rule for the menu in both modes: written beside the old one before any copy, put in place
# only when every loader matches its source and the copy finished (0, 23 or 24) or replaced a loader.
mchk() {
    chk "$1-mode" "$(mode)" "$2"
    chk "$1-loader" "$(rd "$W/old/EFI/limine/BOOTX64.EFI")" "$3"
    chk "$1-kernel" "$(rd "$W/old/$MID/mainstream/vmlinuz-mainstream")" "$4"
    chk "$1-menu" "$(rd "$W/old/limine.conf")" "$5"
    chk "$1-no-temp-menu" "$(rd "$W/old/limine.conf.new")" missing
    chk "$1-no-staging" "$(staging)" 0
    chk "$1-noted" "$(notes)" "$6"
}
# Runs the real copy, then puts $REVERT back to $REVERT_TO and returns $REVERT_CODE.
revert_rsync() {
    [[ " $* " == *" --dry-run "* ]] || printf '%s\n' "$*" >> "$RSYNC_LOG"
    command rsync "$@" || return
    [[ " $* " != *" --dry-run "* ]] || return 0
    put "$W/old/$REVERT" "$REVERT_TO"; return "$REVERT_CODE"
}
revert_run() {
    ( REVERT="$1" REVERT_TO="$2" REVERT_CODE="$3"
      rsync() { revert_rsync "$@"; }
      rm -f -- "$RSYNC_LOG"; FAKE_FREE="$4" mirror_old_esp )
}
for m in staged single; do
    free=${FREE[$m]}
    noUKIset; roomrun "$free"
    mchk "rule-ok-$m" "$m" loader-new kernel-new menu-new 0
    # A fatal exit before any write: the old set stays whole, old menu included.
    noUKIset; before="$(snap)"; RSYNC_FAIL=12 roomrun "$free"
    mchk "rule-fatal-none-$m" "$m" loader-old kernel-old menu-old 1
    chk "rule-fatal-none-$m-identical" "$(snap)" "$before"
    # A fatal exit after the loader went in: the new menu goes in beside it.
    for code in 11 12; do
        noUKIset; RSYNC_AFTER=$code roomrun "$free"
        mchk "rule-fatal$code-after-$m" "$m" loader-new kernel-new menu-new 1
    done
    for code in 23 24; do
        noUKIset; revert_run EFI/limine/BOOTX64.EFI loader-old "$code" "$free"
        mchk "rule-$code-loader-$m" "$m" loader-old kernel-new menu-old 1
        noUKIset; revert_run "$MID/mainstream/vmlinuz-mainstream" kernel-old "$code" "$free"
        mchk "rule-$code-image-$m" "$m" loader-new kernel-old menu-new 1
    done
    # The new menu does not fit: no copy runs and nothing changes.
    noUKIset; big "$W/new/limine.conf"; before="$(snap)"; rm -f -- "$RSYNC_LOG"
    ( trap '' XFSZ; ulimit -f 100; FAKE_FREE="$free" mirror_old_esp ) 2>/dev/null
    chk "rule-menu-full-$m-identical" "$(snap)" "$before"
    chk "rule-menu-full-$m-no-copy" "$(mode)" none
    chk "rule-menu-full-$m-noted" "$(notes)" 1
done

# A copy that stops early can leave the old kernels the old menu names: when the loader already
# matches its source, the new menu goes in only on exit 0, 23 or 24.
for m in staged single; do
    free=${FREE[$m]}
    for code in 11 12; do
        sameloader; RSYNC_FAIL=$code roomrun "$free"
        mchk "stop-same-loader-fatal$code-$m" "$m" loader-old kernel-old menu-old 1
    done
    # A file that is not a loader fails: the rest is in place, so the new menu goes in.
    for code in 23 24; do
        sameloader; revert_run "$MID/mainstream/vmlinuz-mainstream" kernel-old "$code" "$free"
        mchk "stop-same-loader-$code-image-$m" "$m" loader-old kernel-old menu-new 1
    done
    sameloader; unread "$W/new/EFI/Linux/${MID}_x.efi"
    roomrun "$free"; chmod 600 -- "$W/new/EFI/Linux/${MID}_x.efi"
    mchk "stop-same-loader-real23-$m" "$m" loader-old kernel-new menu-new 1
    # A menu that is already the same is left as it is, and no copy of it stays beside it.
    for when in before after; do
        for code in 11 12; do
            noUKIset; put "$W/old/limine.conf" "menu-new"; was="$(stat -c '%i %Y' -- "$W/old/limine.conf")"
            if [[ $when == before ]]; then RSYNC_FAIL=$code roomrun "$free"; k=old; else RSYNC_AFTER=$code roomrun "$free"; k=new; fi
            mchk "stop-same-menu-fatal$code-$when-$m" "$m" "loader-$k" "kernel-$k" menu-new 1
            chk "stop-same-menu-fatal$code-$when-$m-untouched" "$(stat -c '%i %Y' -- "$W/old/limine.conf")" "$was"
        done
    done
done
# The staging folder cannot be made: no copy runs, so the old menu stays.
sameloader
( mkdir() { [[ "${*: -1}" != "$W/old/.~tmp~" ]] || { echo tried > "$W/mkdir"; return 1; }; command mkdir "$@"; }
  rm -f -- "$RSYNC_LOG" "$W/mkdir"; FAKE_FREE=1000000000 mirror_old_esp )
mchk stop-same-loader-mkdir none loader-old kernel-old menu-old 1
chk stop-same-loader-mkdir-tried "$(rd "$W/mkdir")" tried

# A Limine fallback loader that changed while the main loader is the same: a copy that stopped
# after it still puts the new menu in beside the new fallback.
for m in staged single; do
    for code in 11 12; do
        sameloader; put "$W/old/EFI/BOOT/BOOTX64.EFI" "Limine 9 old"; put "$W/new/EFI/BOOT/BOOTX64.EFI" "Limine 9 new"
        RSYNC_AFTER=$code roomrun "${FREE[$m]}"
        mchk "stop-fallback-fatal$code-after-$m" "$m" loader-old kernel-new menu-new 1
        chk "stop-fallback-fatal$code-after-$m-fallback" "$(rd "$W/old/EFI/BOOT/BOOTX64.EFI")" "Limine 9 new"
    done
done
# A real copy one at a time that stops on a kernel too big for the partition. rsync copies in name
# order: a machine id that starts with a digit puts the kernels before the loaders, one that starts
# with a letter puts them after.
for MID in 0123456789abcdef0123456789abcdef abcdef0123456789abcdef0123456789; do
    noUKIset; big "$W/new/$MID/mainstream/vmlinuz-mainstream"
    rm -f -- "$RSYNC_LOG"
    ( trap '' XFSZ; ulimit -f 100; FAKE_FREE=0 mirror_old_esp ) 2>/dev/null
    if [[ $MID == [0-9]* ]]; then l=old; else l=new; fi
    mchk "order-${MID:0:1}-kernel-too-big" single "loader-$l" kernel-old "menu-$l" 1
done

echo "mainstream-efi-resize: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || exit 1
