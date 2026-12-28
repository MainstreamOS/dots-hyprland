#!/usr/bin/env bash
# mainstream-kernels.test.sh: unit and integration test suite for
# dots/.config/quickshell/ii/scripts/security/kernel-status.sh and
# sdata/dist-arch/mainstream-system/mainstream-kernels.
#
# Everything runs on temporary directories and stand-ins: no package is installed or
# removed and no firmware variable is written.
set -euo pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../../.." && pwd)"
STATUS_SCRIPT="$REPO_ROOT/dots/.config/quickshell/ii/scripts/security/kernel-status.sh"
HELPER_SCRIPT="$SCRIPT_DIR/mainstream-kernels"
POLICY_FILE="$SCRIPT_DIR/org.mainstreamos.kernels.policy"
PKGBUILD_FILE="$SCRIPT_DIR/PKGBUILD"

PASS_COUNT=0

TMP_BASE="$(mktemp -d)"
cleanup() {
    # A test that fails while a directory is read-only would otherwise leave it behind.
    find "$TMP_BASE" ! -perm -u+w -exec chmod u+w {} + 2>/dev/null || true
    rm -rf -- "$TMP_BASE"
}
trap cleanup EXIT

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '  [PASS] %s\n' "$1"
}

fail() {
    printf '  [FAIL] %s\n' "$1" >&2
    exit 1
}

assert_eq() {
    local got=$1 want=$2 msg=$3
    if [[ $got == "$want" ]]; then
        pass "$msg"
    else
        fail "$msg (got '$got', expected '$want')"
    fi
}

assert_jq() {
    local json=$1 expr=$2 msg=$3
    if jq -e "$expr" <<<"$json" >/dev/null 2>&1; then
        pass "$msg"
    else
        printf 'JSON payload:\n%s\n' "$json" >&2
        fail "$msg (jq expression failed: $expr)"
    fi
}

expect_rc() {
    local want_rc=$1 msg=$2
    shift 2
    local got_rc=0
    "$@" >/dev/null 2>&1 || got_rc=$?
    assert_eq "$got_rc" "$want_rc" "$msg"
}

check() {  # $1 = message; the rest is a command that must succeed
    local msg=$1
    shift
    if "$@"; then
        pass "$msg"
    else
        fail "$msg"
    fi
}

refute() {  # $1 = message; the rest is a command that must fail
    local msg=$1
    shift
    if "$@"; then
        fail "$msg"
    else
        pass "$msg"
    fi
}

stderr_of() {
    "$@" 2>&1 >/dev/null || true
}

V3_FLAGS='fpu vme sse sse2 ssse3 fma cx16 sse4_1 sse4_2 movbe popcnt xsave avx f16c lahf_lm abm bmi1 avx2 bmi2 rdseed'
write_cpuinfo() {  # $1 = file, $2 = the flags
    printf 'processor\t: 0\nvendor_id\t: GenuineIntel\nflags\t\t: %s\nbogomips\t: 4800.00\n' "$2" >"$1"
}

ENTRY_GUID=03884334-1756-4978-9c8c-86fb8998b4ea
# The menu's parent entry as Limine records it on an installed system.
MENU_PARENT='Mainstream OS\\\\'
write_entry_var() {  # $1 = file, $2 = the entry's path in the menu
    printf '\x07\x00\x00\x00%s\0' "$2" >"$1"
}
entry_var_is() {  # $1 = file, $2 = the entry it must hold, byte for byte
    cmp -s "$1" <(printf '\x07\x00\x00\x00%s\0' "$2")
}

printf '=== 1. Syntax & Packaging Checks ===\n'
for script in "$STATUS_SCRIPT" "$HELPER_SCRIPT" "$0"; do
    if bash -n "$script"; then
        pass "bash -n ${script##*/}"
    else
        fail "bash -n ${script##*/}"
    fi
done
check "the helper is executable" test -x "$HELPER_SCRIPT"

[[ -f $POLICY_FILE ]] || fail "polkit policy file missing"
if grep -q 'id="org.mainstreamos.kernels"' "$POLICY_FILE" && \
   grep -q '<allow_any>no</allow_any>' "$POLICY_FILE" && \
   grep -q '<allow_inactive>no</allow_inactive>' "$POLICY_FILE" && \
   grep -q '<allow_active>auth_admin_keep</allow_active>' "$POLICY_FILE" && \
   grep -q '>/usr/lib/mainstream/mainstream-kernels<' "$POLICY_FILE"; then
    pass "polkit policy matches the org.mainstreamos.kernels contract"
else
    fail "polkit policy matches the org.mainstreamos.kernels contract"
fi

(
    source "$PKGBUILD_FILE"
    assert_eq "${#source[@]}" "${#sha256sums[@]}" "PKGBUILD source and sha256sums array lengths match (${#source[@]})"
    found_helper=0
    found_policy=0
    for s in "${source[@]}"; do
        [[ $s == "mainstream-kernels" ]] && found_helper=1
        [[ $s == "org.mainstreamos.kernels.policy" ]] && found_policy=1
    done
    [[ $found_helper == 1 && $found_policy == 1 ]] || fail "PKGBUILD missing mainstream-kernels or its policy in source=()"
)
pass "PKGBUILD lists mainstream-kernels and its policy"
check "PKGBUILD installs the helper where the policy names it" \
    grep -q 'install -Dm755 "$srcdir/mainstream-kernels" *"$pkgdir/usr/lib/mainstream/mainstream-kernels"' "$PKGBUILD_FILE"
check "PKGBUILD installs the policy among the polkit actions" \
    grep -q '"$pkgdir/usr/share/polkit-1/actions/org.mainstreamos.kernels.policy"' "$PKGBUILD_FILE"
# Settings has its own text for every exit code past bad usage.
for code in $(sed -nE 's/^#   ([0-9]+) .*/\1/p' "$HELPER_SCRIPT"); do
    (( code >= 3 )) || continue
    check "Settings explains exit code $code" grep -qE "^ *case $code:" "$REPO_ROOT/dots/.config/quickshell/ii/services/core/SystemKernels.qml"
done
check "bash -n helper-common.sh" bash -n "$SCRIPT_DIR/helper-common.sh"
check "PKGBUILD lists the shared helper code" grep -qx '  helper-common.sh' "$PKGBUILD_FILE"
check "PKGBUILD installs the hibernation-resume drop-in" \
    grep -q 'install -Dm644 "$srcdir/hibernate-resume-supported.conf" *\\$' "$PKGBUILD_FILE"
check "the drop-in skips resume on a kernel without hibernation" \
    grep -qx 'ConditionPathExists=/sys/power/resume' "$SCRIPT_DIR/hibernate-resume-supported.conf"
check "PKGBUILD installs it beside the helpers that source it" \
    grep -q 'install -Dm644 "$srcdir/helper-common.sh" *"$pkgdir/usr/lib/mainstream/helper-common.sh"' "$PKGBUILD_FILE"
# The update sources a helper from its clone and from /usr/lib/mainstream, and a test
# may run it from its own directory: each finds the code beside itself.
check "the helper runs from its own directory by a bare name" \
    bash -c 'cd "$1" && MAINSTREAM_KERNELS_TEST_ROOT=/nonexistent bash mainstream-kernels bogus 2>&1 | grep -q "^mainstream-kernels: usage:"' _ "$SCRIPT_DIR"

# Every field the probe may print and what each may hold. A field that is missing, or
# one that is not listed here, fails.
PROBE_SHAPE='
    (type == "object") and
    (keys == (["helper", "canChangeStandard", "canUseNewNames", "canUseEac", "unsupportedReason", "uefi",
               "espFreeBytes", "standardImageBytes", "nextKernel", "canChooseNext",
               "installedKernels", "kernels"] | sort)) and
    ([.helper, .canChangeStandard, .canUseNewNames, .canUseEac, .uefi, .canChooseNext] | all(type == "boolean")) and
    (.unsupportedReason | IN("", "snapshot", "boot-tools")) and
    ([.espFreeBytes, .standardImageBytes] | all(type == "number" or type == "null")) and
    (.nextKernel | type == "string") and
    (.installedKernels | type == "array" and all(type == "string")) and
    ([.kernels[].name] == ["linux", "mainstream", "mainstream-performance", "mainstream-performance-eac"]) and
    (.kernels | all(
        (keys == (["name", "package", "installed", "version", "running", "available",
                   "cpuSupported", "downloadBytes", "driverMissing", "driverUnsupported"] | sort)) and
        ([.installed, .running, .available, .cpuSupported, .driverMissing, .driverUnsupported] | all(type == "boolean")) and
        ([.version, .package] | all(type == "string")) and
        (.downloadBytes | type == "number" or type == "null")))
'

printf '\n=== 2. Live kernel-status.sh Schema Verification ===\n'
live_json=$("$STATUS_SCRIPT")
assert_jq "$live_json" "$PROBE_SHAPE" "live kernel-status.sh prints exactly the agreed fields"

printf '\n=== 3. Mocked kernel-status.sh State Matrix ===\n'
S_ENV="$TMP_BASE/status-env"
S_BIN="$S_ENV/bin"
S_LIMINE="$S_ENV/bin-limine"
S_NONE="$S_ENV/none"
S_MODULES="$S_ENV/modules"
S_ESP="$S_ENV/esp"
mkdir -p "$S_BIN" "$S_LIMINE" "$S_ENV/efivars" "$S_MODULES" "$S_ESP/EFI/Linux"

# The probe runs on these tools and the stand-ins beside them alone, so what is
# installed on the machine running the suite decides nothing.
for tool in bash jq od tr grep awk head tail stat; do
    ln -s "$(command -v "$tool")" "$S_BIN/$tool"
done

printf 'btrfs\n' >"$S_ENV/root-fstype"
printf '/@\n' >"$S_ENV/root-subvol"
printf '7.3.5-arch1-1\n' >"$S_ENV/release"
printf '928555008\n' >"$S_ENV/esp-avail"
: >"$S_ENV/installed"
: >"$S_ENV/repo"

cat >"$S_BIN/findmnt" <<STUB_END
#!/usr/bin/env bash
[[ "\$*" == *"-M"* ]] && exit 1
printf '%s %s\n' "\$(<"$S_ENV/root-fstype")" "\$(<"$S_ENV/root-subvol")"
STUB_END
cat >"$S_BIN/uname" <<STUB_END
#!/usr/bin/env bash
printf '%s\n' "\$(<"$S_ENV/release")"
STUB_END
cat >"$S_BIN/df" <<STUB_END
#!/usr/bin/env bash
printf '    Avail\n%s\n' "\$(<"$S_ENV/esp-avail")"
STUB_END
# installed: "<name> <version>" lines. repo: "<name> <download size> <unit>" lines.
# plan-<kernel>: what installing that kernel with its headers would fetch, "<name> <bytes>" lines.
cat >"$S_BIN/pacman" <<STUB_END
#!/usr/bin/env bash
op=\$1
shift
[[ \${1:-} == -- ]] && shift
case \$op in
    -Q)
        if (( \$# == 0 )); then
            while IFS= read -r line; do printf '%s\n' "\$line"; done <"$S_ENV/installed"
        else
            grep -m1 -- "^\$1 " "$S_ENV/installed" || exit 1
        fi ;;
    -Qq)
        while read -r name _; do printf '%s\n' "\$name"; done <"$S_ENV/installed" ;;
    -Si)
        rc=0
        for name in "\$@"; do
            if line=\$(grep -m1 -- "^\$name " "$S_ENV/repo"); then
                read -r _ size unit <<<"\$line"
                printf 'Repository      : mainstream\nName            : %s\nVersion         : 7.3.5-1\n' "\$name"
                printf 'Download Size   : %s %s\nInstalled Size  : 150.00 MiB\n\n' "\$size" "\$unit"
            else
                echo "error: package '\$name' was not found" >&2
                rc=1
            fi
        done
        exit \$rc ;;
    -Sp)
        plan="$S_ENV/plan-\${5:-}"
        case "\$*" in
            "--needed --print-format %n %s -- \${5:-} \${5:-}-headers") ;;
            # The anti-cheat kernel comes with its NVIDIA modules in place of headers.
            "--needed --print-format %n %s -- mainstream-performance-eac mainstream-performance-eac-nvidia-"*) plan="$S_ENV/plan-\$6" ;;
            *)
                echo "the probe must only ask what a kernel and its headers or modules would fetch: pacman -Sp \$*" >&2
                exit 99 ;;
        esac
        if [[ ! -f "\$plan" ]]; then
            echo "error: target not found: \$5" >&2
            exit 1
        fi
        grep -- '' "\$plan" || true ;;
    *)
        echo "the probe must only query: pacman \$op \$*" >&2
        exit 99 ;;
esac
STUB_END
cat >"$S_LIMINE/limine-update" <<'STUB_END'
#!/usr/bin/env bash
exit 0
STUB_END
cp "$S_LIMINE/limine-update" "$S_LIMINE/limine-mkinitcpio"
cp "$S_LIMINE/limine-update" "$S_LIMINE/limine-enroll-config"
chmod +x "$S_BIN/findmnt" "$S_BIN/uname" "$S_BIN/df" "$S_BIN/pacman" "$S_LIMINE"/limine-*

S_CPU="$S_ENV/cpuinfo"
write_cpuinfo "$S_CPU" "$V3_FLAGS"
S_VAR="$S_ENV/efivars/LimineLastBootedEntry-$ENTRY_GUID"

s_tree() {  # $1 = release, $2 = package: a kernel this stand-in system can start
    mkdir -p "$S_MODULES/$1"
    : >"$S_MODULES/$1/vmlinuz"
    printf '%s\n' "$2" >"$S_MODULES/$1/pkgbase"
}

# Every path the probe reads points at nothing until a scenario says otherwise.
probe() {  # the arguments are this run's settings, as NAME=value
    env -i PATH="$S_LIMINE:$S_BIN" \
        KERNELS_HELPER="$S_NONE/mainstream-kernels" \
        EFIVARS_DIR="$S_NONE/efivars" \
        LIMINE_DEFAULT_CONF="$S_NONE/limine" \
        LIMINE_CONF_ROOT="$S_NONE" \
        MODULES_DIR="$S_MODULES" \
        PROC_CPUINFO="$S_CPU" \
        ESP_CANDIDATES="$S_NONE/esp" \
        "$@" "$STATUS_SCRIPT"
}
kernel_field() {  # $1 = json, $2 = kernel, $3 = field
    jq -c --arg k "$2" ".kernels[] | select(.name == \$k) | .$3" <<<"$1"
}

# Scenario 3A: a fresh system. Only the standard kernel, both others on offer.
s_tree 7.3.5-arch1-1 linux
printf 'linux 7.3.5.arch1-1\nlinux-headers 7.3.5.arch1-1\n' >"$S_ENV/installed"
cat >"$S_ENV/repo" <<'REPO_END'
linux 151.12 MiB
linux-headers 30.00 MiB
mainstream 150.00 MiB
mainstream-headers 30.50 MiB
mainstream-performance 160.25 MiB
mainstream-performance-headers 512.00 KiB
REPO_END
printf 'mainstream 157286400\nmainstream-headers 31981568\n' >"$S_ENV/plan-mainstream"
cat >"$S_ENV/plan-mainstream-performance" <<'PLAN_END'
llvm-libs 13000000
clang 60000000
lld 5000000
mainstream-performance 168034304
mainstream-performance-headers 524288
PLAN_END
write_entry_var "$S_VAR" "$MENU_PARENT/linux"
json_3a=$(probe KERNELS_HELPER="$HELPER_SCRIPT" EFIVARS_DIR="$S_ENV/efivars" ESP_CANDIDATES="$S_ESP")
assert_jq "$json_3a" "$PROBE_SHAPE" "Scenario 3A: exactly the agreed fields"
assert_jq "$json_3a" '
    .helper == true and .canChangeStandard == true and .unsupportedReason == "" and .uefi == true and
    .nextKernel == "linux" and .canChooseNext == true and
    .espFreeBytes == 928555008 and .standardImageBytes == null
' "Scenario 3A: an installed UEFI system whose menu starts the standard kernel next"
assert_jq "$json_3a" '.kernels[0] == {
    name: "linux", package: "linux", installed: true, version: "7.3.5.arch1-1", running: true, available: true,
    cpuSupported: true, downloadBytes: null, driverMissing: false, driverUnsupported: false
}' "Scenario 3A: the standard kernel is installed and running"
assert_jq "$json_3a" '.kernels[1] == {
    name: "mainstream", package: "mainstream", installed: false, version: "", running: false, available: true,
    cpuSupported: true, downloadBytes: 189267968, driverMissing: false, driverUnsupported: false
}' "Scenario 3A: the Mainstream kernel is on offer, with the size of it and its headers"
assert_eq "$(kernel_field "$json_3a" mainstream-performance downloadBytes)" "246558592" \
    "Scenario 3A: packages the headers pull in are counted in the download"
assert_jq "$json_3a" '.kernels | all(.installed == (.name == "linux"))' \
    "Scenario 3A: nothing else is installed"
assert_jq "$json_3a" '.installedKernels == ["linux"]' \
    "Scenario 3A: the standard kernel is the only kernel this system can start"

# An older helper refuses to install or remove the standard kernel, and says so in its text.
printf '#!/usr/bin/env bash\ndie 8 "the standard kernel stays installed as the fallback"\n' >"$S_ENV/old-helper"
# One from before the anti-cheat kernel's NVIDIA modules (mainstream-system 1.0-39 to 44).
printf '#!/usr/bin/env bash\nRENAMED_KERNELS=(\nEAC_KERNEL=mainstream-performance-eac\n' >"$S_ENV/old-eac-helper"
chmod +x "$S_ENV/old-helper" "$S_ENV/old-eac-helper"
assert_jq "$(probe KERNELS_HELPER="$S_ENV/old-helper")" '.helper == true and .canChangeStandard == false' \
    "Scenario 3A: an older helper cannot change the standard kernel"
assert_jq "$(probe)" '.helper == false and .canChangeStandard == false' \
    "Scenario 3A: with no helper, nothing can change the standard kernel"

# What the install would fetch is not always known; the kernel stays on offer without a size.
mv "$S_ENV/plan-mainstream" "$S_ENV/plan.kept"
json_3a=$(probe)
assert_jq "$json_3a" '.kernels[1] | .available == true and .downloadBytes == null' \
    "Scenario 3A: a kernel pacman cannot plan for is on offer with no download size"
assert_eq "$(kernel_field "$json_3a" mainstream-performance downloadBytes)" "246558592" \
    "Scenario 3A: and the other kernel keeps its size"
printf 'mainstream 157286400\nmainstream-headers unknown\n' >"$S_ENV/plan-mainstream"
assert_eq "$(kernel_field "$(probe)" mainstream downloadBytes)" "null" \
    "Scenario 3A: a size that is not a number gives no download size"
: >"$S_ENV/plan-mainstream"
assert_eq "$(kernel_field "$(probe)" mainstream downloadBytes)" "null" \
    "Scenario 3A: nothing to fetch gives no download size"
mv "$S_ENV/plan.kept" "$S_ENV/plan-mainstream"

# Scenario 3B: both Mainstream kernels installed, one of them running.
s_tree 7.3.5-arch1-1-mainstream mainstream
s_tree 7.3.5-1-mainstream-performance mainstream-performance
cat >>"$S_ENV/installed" <<'INSTALLED_END'
mainstream 7.3.5-1
mainstream-headers 7.3.5-1
mainstream-performance 7.3.5-1
mainstream-performance-headers 7.3.5-1
INSTALLED_END
printf '7.3.5-1-mainstream-performance\n' >"$S_ENV/release"
write_entry_var "$S_VAR" "$MENU_PARENT/mainstream-performance"
: >"$S_ESP/EFI/Linux/mainstream_linux.efi"
truncate -s 37322752 "$S_ESP/EFI/Linux/mainstream_linux.efi"
truncate -s 99999999 "$S_ESP/EFI/Linux/mainstream_mainstream.efi"
json_3b=$(probe EFIVARS_DIR="$S_ENV/efivars" ESP_CANDIDATES="$S_ESP")
assert_jq "$json_3b" "$PROBE_SHAPE" "Scenario 3B: exactly the agreed fields"
assert_jq "$json_3b" '
    ([.kernels[] | select(.installed) | .name] == ["linux", "mainstream", "mainstream-performance"]) and
    ([.kernels[] | select(.running) | .name] == ["mainstream-performance"]) and
    .nextKernel == "mainstream-performance" and .canChooseNext == true and .helper == false
' "Scenario 3B: all three installed, the performance kernel running and started next"
assert_eq "$(kernel_field "$json_3b" mainstream version)" '"7.3.5-1"' "Scenario 3B: the installed version is read"
assert_jq "$json_3b" '(.installedKernels | sort) == ["linux", "mainstream", "mainstream-performance"]' \
    "Scenario 3B: every kernel this system can start is listed"
assert_jq "$json_3b" '.kernels | all(.downloadBytes == null)' "Scenario 3B: an installed kernel has no download size"
assert_jq "$json_3b" '.standardImageBytes == 99999999' \
    "Scenario 3B: the largest boot image of the installed kernels is measured"
truncate -s 123456789 "$S_ESP/EFI/Linux/mainstream_linux-zen.efi"
assert_eq "$(probe ESP_CANDIDATES="$S_ESP" | jq -c '.standardImageBytes')" "99999999" \
    "Scenario 3B: the image of a kernel that is not installed is not measured"
rm "$S_ESP/EFI/Linux/mainstream_linux-zen.efi"

# The running kernel's module tree is gone after its package was updated under it.
mv "$S_MODULES/7.3.5-1-mainstream-performance" "$S_MODULES/7.3.6-1-mainstream-performance"
assert_eq "$(probe | jq -c '[.kernels[] | select(.running) | .name]')" '["mainstream-performance"]' \
    "Scenario 3B: a running kernel whose module tree is gone is still recognized"
printf '7.3.5-arch1-1-mainstream\n' >"$S_ENV/release"
mv "$S_MODULES/7.3.5-arch1-1-mainstream" "$S_MODULES/aside"
assert_eq "$(probe | jq -c '[.kernels[] | select(.running) | .name]')" '["mainstream"]' \
    "Scenario 3B: the same for the Mainstream kernel"
mv "$S_MODULES/aside" "$S_MODULES/7.3.5-arch1-1-mainstream"
mv "$S_MODULES/7.3.6-1-mainstream-performance" "$S_MODULES/7.3.5-1-mainstream-performance"
printf '6.12.1-1-lts\n' >"$S_ENV/release"
assert_eq "$(probe | jq -c '[.kernels[] | select(.running) | .name]')" '[]' \
    "Scenario 3B: a kernel that is none of the three is nobody's running kernel"
printf '7.3.5-arch1-1\n' >"$S_ENV/release"

# A package without a kernel image under it cannot be started.
rm "$S_MODULES/7.3.5-arch1-1-mainstream/vmlinuz"
assert_eq "$(kernel_field "$(probe)" mainstream installed)" "false" \
    "Scenario 3B: a kernel package with no kernel image does not count as installed"
assert_jq "$(probe)" '.installedKernels | index("mainstream") == null' \
    "Scenario 3B: and is not listed among the kernels this system can start"
: >"$S_MODULES/7.3.5-arch1-1-mainstream/vmlinuz"

# The NVIDIA module, where the DKMS driver and the prebuilt driver put it.
mkdir -p "$S_MODULES/7.3.5-arch1-1/extramodules" "$S_MODULES/7.3.5-arch1-1-mainstream/updates/dkms"
assert_jq "$(probe)" '.kernels | all(.driverMissing == false)' \
    "Scenario 3B: no kernel has an NVIDIA module, so none is missing one"
: >"$S_MODULES/7.3.5-arch1-1/extramodules/nvidia.ko.zst"
: >"$S_MODULES/7.3.5-arch1-1-mainstream/updates/dkms/nvidia.ko.zst"
assert_eq "$(probe | jq -c '[.kernels[] | select(.driverMissing) | .name]')" '["mainstream-performance"]' \
    "Scenario 3B: the one kernel without the NVIDIA module the others have is reported"
rm "$S_MODULES/7.3.5-arch1-1/extramodules/nvidia.ko.zst" "$S_MODULES/7.3.5-arch1-1-mainstream/updates/dkms/nvidia.ko.zst"

# Scenario 3C: a processor without AVX2.
write_cpuinfo "$S_CPU" "${V3_FLAGS/ avx2/}"
json_3c=$(probe)
assert_jq "$json_3c" "$PROBE_SHAPE" "Scenario 3C: exactly the agreed fields"
assert_jq "$json_3c" '[.kernels[] | .cpuSupported] == [true, true, false, false]' \
    "Scenario 3C: a processor without AVX2 cannot run the performance or anti-cheat kernel, and runs the others"
for flag in avx bmi1 bmi2 f16c fma movbe xsave; do
    write_cpuinfo "$S_CPU" "${V3_FLAGS/ $flag / }"
    assert_eq "$(kernel_field "$(probe)" mainstream-performance cpuSupported)" "false" \
        "Scenario 3C: a processor without $flag cannot run the performance kernel"
done
write_cpuinfo "$S_CPU" "${V3_FLAGS/ abm / lzcnt }"
assert_eq "$(kernel_field "$(probe)" mainstream-performance cpuSupported)" "true" \
    "Scenario 3C: lzcnt stands for abm"
write_cpuinfo "$S_CPU" "${V3_FLAGS/ abm / }"
assert_eq "$(kernel_field "$(probe)" mainstream-performance cpuSupported)" "false" \
    "Scenario 3C: neither abm nor lzcnt"
write_cpuinfo "$S_CPU" "${V3_FLAGS/ avx2 / avx2_extra }"
assert_eq "$(kernel_field "$(probe)" mainstream-performance cpuSupported)" "false" \
    "Scenario 3C: a flag that only starts with avx2 does not count"
assert_eq "$(kernel_field "$(probe PROC_CPUINFO="$S_NONE/cpuinfo")" mainstream-performance cpuSupported)" "false" \
    "Scenario 3C: a processor that cannot be read is not taken to be able"
write_cpuinfo "$S_CPU" "$V3_FLAGS"

# Scenario 3D: why the helper would refuse this system.
printf 'overlay\n' >"$S_ENV/root-fstype"
json_3d=$(probe)
assert_jq "$json_3d" "$PROBE_SHAPE" "Scenario 3D: exactly the agreed fields"
assert_eq "$(jq -r '.unsupportedReason' <<<"$json_3d")" "snapshot" \
    "Scenario 3D: a system started from a snapshot is reported as snapshot"
assert_eq "$(probe PATH="$S_BIN" | jq -r '.unsupportedReason')" "snapshot" \
    "Scenario 3D: snapshot comes before boot-tools, as in the helper"
printf 'btrfs\n' >"$S_ENV/root-fstype"
for subvol in /@/.snapshots/8/snapshot /.snapshots/8/snapshot /@.snapshots/12/snapshot /@snapshots/3/snapshot; do
    printf '%s\n' "$subvol" >"$S_ENV/root-subvol"
    assert_eq "$(probe | jq -r '.unsupportedReason')" "snapshot" \
        "Scenario 3D: a root on the snapshot subvolume $subvol is reported as snapshot"
done
for subvol in / /@ /@/.snapshots/8 /@/.snapshots/x/snapshot /snapshots/8/snapshot; do
    printf '%s\n' "$subvol" >"$S_ENV/root-subvol"
    assert_eq "$(probe | jq -r '.unsupportedReason')" "" \
        "Scenario 3D: a root on $subvol is not taken for a snapshot"
done
printf '/@\n' >"$S_ENV/root-subvol"
assert_eq "$(probe PATH="$S_BIN" | jq -r '.unsupportedReason')" "boot-tools" \
    "Scenario 3D: no Limine boot tools is reported as boot-tools"
for tool in limine-update limine-mkinitcpio limine-enroll-config; do
    mv "$S_LIMINE/$tool" "$S_LIMINE/$tool.aside"
    assert_eq "$(probe | jq -r '.unsupportedReason')" "boot-tools" \
        "Scenario 3D: a missing $tool is reported as boot-tools"
    mv "$S_LIMINE/$tool.aside" "$S_LIMINE/$tool"
done

# Scenario 3E: what the boot menu starts next.
assert_jq "$(probe)" '.uefi == false and .canChooseNext == false and .nextKernel == ""' \
    "Scenario 3E: without UEFI the choice cannot be stored"
next_pair() {
    probe EFIVARS_DIR="$S_ENV/efivars" "$@" | jq -c '[.nextKernel, .canChooseNext]'
}
write_entry_var "$S_VAR" "$MENU_PARENT/Snapshots/2026-11-22 10:00:00/mainstream"
assert_eq "$(next_pair)" '["",false]' "Scenario 3E: a remembered snapshot is not a kernel to start next"
write_entry_var "$S_VAR" "Windows Boot Manager"
assert_eq "$(next_pair)" '["",false]' "Scenario 3E: an entry with no parent is not a kernel of this system"
write_entry_var "$S_VAR" "Other System/Fallback"
assert_eq "$(next_pair)" '["",false]' "Scenario 3E: an entry that names no kernel of this system is left alone"
write_entry_var "$S_VAR" "/linux"
assert_eq "$(next_pair)" '["",false]' "Scenario 3E: an entry with an empty parent is left alone"
s_tree 6.12.1-1-lts linux-lts
write_entry_var "$S_VAR" "$MENU_PARENT/linux-lts"
assert_eq "$(next_pair)" '["linux-lts",true]' "Scenario 3E: another installed kernel is recognized as the one started next"
assert_jq "$(probe)" '.installedKernels | index("linux-lts") != null' \
    "Scenario 3E: a kernel that is none of the three is listed among the installed kernels"
rm -rf "$S_MODULES/6.12.1-1-lts"
assert_eq "$(next_pair)" '["",false]' "Scenario 3E: and no longer once it is gone"
rm -f "$S_VAR"
assert_eq "$(next_pair)" '["",false]' "Scenario 3E: no record in the firmware"
write_entry_var "$S_VAR" "$MENU_PARENT/mainstream"
assert_eq "$(next_pair)" '["mainstream",true]' "Scenario 3E: a Mainstream kernel started next"

# Scenario 3F: what the repositories offer.
grep -v '^mainstream-performance-headers ' "$S_ENV/repo" >"$S_ENV/repo.new"
mv "$S_ENV/repo.new" "$S_ENV/repo"
json_3f=$(probe)
assert_jq "$json_3f" '[.kernels[] | .available] == [true, true, false, false]' \
    "Scenario 3F: a kernel whose headers no repository offers is not available"
assert_eq "$(kernel_field "$json_3f" mainstream-performance downloadBytes)" "null" \
    "Scenario 3F: and has no download size"
: >"$S_ENV/repo"
json_3f=$(probe)
assert_jq "$json_3f" "$PROBE_SHAPE" "Scenario 3F: exactly the agreed fields with empty repositories"
assert_jq "$json_3f" '.kernels | all(.available == false and .downloadBytes == null)' \
    "Scenario 3F: nothing is available when no repository offers anything"

# Scenario 3G: the EFI partition.
assert_jq "$(probe)" '.espFreeBytes == null and .standardImageBytes == null' \
    "Scenario 3G: no EFI partition found, nothing measured"
printf 'ESP_PATH="%s"\n' "$S_ESP" >"$S_ENV/limine-default"
printf '123456789\n' >"$S_ENV/esp-avail"
assert_jq "$(probe LIMINE_DEFAULT_CONF="$S_ENV/limine-default")" \
    '.espFreeBytes == 123456789 and .standardImageBytes == 99999999' \
    "Scenario 3G: the EFI partition named in the Limine settings is measured"
# Without Arch's kernel the room is still known, from the kernels that are installed.
mv "$S_MODULES/7.3.5-arch1-1" "$S_ENV/stock.aside"
rm "$S_ESP/EFI/Linux/mainstream_mainstream.efi"
truncate -s 88888888 "$S_ESP/EFI/Linux/mainstream_mainstream-performance.efi"
assert_eq "$(probe ESP_CANDIDATES="$S_ESP" | jq -c '.standardImageBytes')" "88888888" \
    "Scenario 3G: without Arch's kernel, the Mainstream kernels' images are measured"
mv "$S_ENV/stock.aside" "$S_MODULES/7.3.5-arch1-1"
rm "$S_ESP/EFI/Linux/mainstream_linux.efi" "$S_ESP/EFI/Linux/mainstream_mainstream-performance.efi"
mkdir -p "$S_ESP/0123abcd/linux" "$S_ESP/0123abcd/mainstream"
truncate -s 14000000 "$S_ESP/0123abcd/linux/vmlinuz-linux"
truncate -s 20000000 "$S_ESP/0123abcd/linux/initramfs-linux.img"
truncate -s 30000000 "$S_ESP/0123abcd/mainstream/vmlinuz-mainstream"
assert_eq "$(probe ESP_CANDIDATES="$S_ESP" | jq -c '.standardImageBytes')" "34000000" \
    "Scenario 3G: a kernel and initramfs kept apart are measured together"
truncate -s 77000000 "$S_ESP/0123abcd/mainstream/vmlinuz-mainstream"
assert_eq "$(probe ESP_CANDIDATES="$S_ESP" | jq -c '.standardImageBytes')" "77000000" \
    "Scenario 3G: and the largest kernel's files set the size"

# Scenario 3H: a Mainstream-only install, where Arch's kernel is on offer like the others.
rm -rf "${S_MODULES:?}"/*
s_tree 7.3.5-arch1-1-mainstream mainstream
printf 'mainstream 7.3.5-1\nmainstream-headers 7.3.5-1\n' >"$S_ENV/installed"
printf '7.3.5-arch1-1-mainstream\n' >"$S_ENV/release"
cat >"$S_ENV/repo" <<'REPO_END'
linux 151.12 MiB
linux-headers 30.00 MiB
mainstream 150.00 MiB
mainstream-headers 30.50 MiB
REPO_END
printf 'linux 158460723\nlinux-headers 31457280\n' >"$S_ENV/plan-linux"
json_3h=$(probe)
assert_jq "$json_3h" "$PROBE_SHAPE" "Scenario 3H: exactly the agreed fields"
assert_jq "$json_3h" '.kernels[0] == {
    name: "linux", package: "linux", installed: false, version: "", running: false, available: true,
    cpuSupported: true, downloadBytes: 189918003, driverMissing: false, driverUnsupported: false
}' "Scenario 3H: Arch's kernel is on offer, with the size of it and its headers"
assert_jq "$json_3h" '[.kernels[] | select(.installed) | .name] == ["mainstream"]' \
    "Scenario 3H: the Mainstream kernel is the one installed"
assert_jq "$json_3h" '.installedKernels == ["mainstream"]' \
    "Scenario 3H: and the only kernel this system can start"
grep -v '^linux-headers ' "$S_ENV/repo" >"$S_ENV/repo.new"
mv "$S_ENV/repo.new" "$S_ENV/repo"
assert_jq "$(probe)" '.kernels[0] | .available == false and .downloadBytes == null' \
    "Scenario 3H: Arch's kernel is not on offer when its headers are not"

# Scenario 3I: Mainstream's kernels under the package names they had before. Each card
# keeps today's name and carries the package the helper is given.
rm -rf "${S_MODULES:?}"/*
s_tree 7.3.5-arch1-1 linux
s_tree 7.3.5-arch1-1-mainstream linux-mainstream
printf 'linux 7.3.5.arch1-1\nlinux-mainstream 7.3.5-1\nlinux-mainstream-headers 7.3.5-1\n' >"$S_ENV/installed"
printf '7.3.5-arch1-1-mainstream\n' >"$S_ENV/release"
cat >"$S_ENV/repo" <<'REPO_END'
linux 151.12 MiB
linux-headers 30.00 MiB
linux-mainstream 150.00 MiB
linux-mainstream-headers 30.50 MiB
linux-mainstream-performance 160.25 MiB
linux-mainstream-performance-headers 512.00 KiB
REPO_END
printf 'linux-mainstream-performance 168034304\nlinux-mainstream-performance-headers 524288\n' \
    >"$S_ENV/plan-linux-mainstream-performance"
write_entry_var "$S_VAR" "$MENU_PARENT/linux-mainstream"
json_3i=$(probe KERNELS_HELPER="$HELPER_SCRIPT" EFIVARS_DIR="$S_ENV/efivars")
assert_jq "$json_3i" "$PROBE_SHAPE" "Scenario 3I: exactly the agreed fields"
assert_jq "$json_3i" '.canUseNewNames == true' "Scenario 3I: the helper knows today's names"
assert_jq "$json_3i" '.kernels[1] == {
    name: "mainstream", package: "linux-mainstream", installed: true, version: "7.3.5-1", running: true,
    available: true, cpuSupported: true, downloadBytes: null, driverMissing: false, driverUnsupported: false
}' "Scenario 3I: the kernel installed under its old name is the Mainstream kernel, running"
assert_jq "$json_3i" '.kernels[2] | .name == "mainstream-performance" and .package == "linux-mainstream-performance"
    and .installed == false and .available == true and .downloadBytes == 168558592' \
    "Scenario 3I: a kernel the repositories offer under its old name only is on offer under it"
assert_jq "$json_3i" '(.installedKernels | sort) == ["linux", "mainstream"] and .nextKernel == "mainstream" and .canChooseNext' \
    "Scenario 3I: the installed kernels and the one started next are given by today's names"
rm -rf "$S_MODULES/7.3.5-arch1-1-mainstream"
assert_eq "$(kernel_field "$(probe)" mainstream running)" "true" \
    "Scenario 3I: a running kernel whose tree is gone is known by today's name from its release"
s_tree 7.3.5-arch1-1-mainstream linux-mainstream
mkdir -p "$S_MODULES/7.3.5-arch1-1/extramodules"
: >"$S_MODULES/7.3.5-arch1-1/extramodules/nvidia.ko.zst"
assert_eq "$(kernel_field "$(probe)" mainstream driverMissing)" "true" \
    "Scenario 3I: the driver is looked for under the package as installed"
mkdir -p "$S_MODULES/7.3.5-arch1-1-mainstream/updates/dkms"
: >"$S_MODULES/7.3.5-arch1-1-mainstream/updates/dkms/nvidia.ko.zst"
assert_eq "$(kernel_field "$(probe)" mainstream driverMissing)" "false" \
    "Scenario 3I: and found there"
rm -rf "$S_MODULES/7.3.5-arch1-1/extramodules" "$S_MODULES/7.3.5-arch1-1-mainstream/updates"
# Both names on offer: today's is the one installed from now on.
printf 'mainstream-performance 160.25 MiB\nmainstream-performance-headers 512.00 KiB\n' >>"$S_ENV/repo"
printf 'mainstream-performance 168034304\n' >"$S_ENV/plan-mainstream-performance"
assert_eq "$(probe KERNELS_HELPER="$HELPER_SCRIPT" | jq -c '.kernels[2] | [.package, .downloadBytes]')" \
    '["mainstream-performance",168034304]' "Scenario 3I: today's name is preferred when both are on offer"
# An older helper knows only the old names, so today's are not offered to it.
assert_jq "$(probe KERNELS_HELPER="$S_ENV/old-helper")" \
    '.canUseNewNames == false and (.kernels[2] | .package == "linux-mainstream-performance" and .available)' \
    "Scenario 3I: an older helper is given the old name"
grep -v '^linux-mainstream-performance' "$S_ENV/repo" >"$S_ENV/repo.new"
mv "$S_ENV/repo.new" "$S_ENV/repo"
assert_jq "$(probe KERNELS_HELPER="$S_ENV/old-helper")" '.kernels[2] | .available == false' \
    "Scenario 3I: and a kernel offered under today's name alone is not on offer to it"
assert_jq "$(probe KERNELS_HELPER="$HELPER_SCRIPT")" \
    '.kernels[2] | .package == "mainstream-performance" and .available' \
    "Scenario 3I: while the current helper installs it"

# Scenario 3J: the anti-cheat kernel, which loads no NVIDIA kernel driver.
printf 'mainstream-performance-eac 160.00 MiB\nmainstream-performance-eac-headers 30.00 MiB\n' >>"$S_ENV/repo"
json_3j=$(probe KERNELS_HELPER="$HELPER_SCRIPT")
assert_jq "$json_3j" '.canUseEac and (.kernels[3] | .name == "mainstream-performance-eac" and .available and (.driverUnsupported | not))' \
    "Scenario 3J: the anti-cheat kernel is on offer where no NVIDIA driver is installed"
printf 'nvidia-open-dkms 620.73.04-1\n' >>"$S_ENV/installed"
json_3j=$(probe KERNELS_HELPER="$HELPER_SCRIPT")
assert_jq "$json_3j" '[.kernels[] | .driverUnsupported] == [false, false, false, true]' \
    "Scenario 3J: an installed NVIDIA driver rules out the anti-cheat kernel alone"
assert_jq "$(probe KERNELS_HELPER="$S_ENV/old-helper")" '.canUseEac | not' \
    "Scenario 3J: an older helper does not know the anti-cheat kernel"
# The open and 580xx drivers have modules built with the kernel, once they are on offer.
for driver in nvidia-open-dkms nvidia-open nvidia-580xx-dkms; do
    mods=mainstream-performance-eac-nvidia-open
    [[ $driver == nvidia-580xx-* ]] && mods=mainstream-performance-eac-nvidia-580xx
    grep -v '^nvidia' "$S_ENV/installed" >"$S_ENV/installed.new"
    mv "$S_ENV/installed.new" "$S_ENV/installed"
    printf '%s 1.0-1\n' "$driver" >>"$S_ENV/installed"
    assert_jq "$(probe KERNELS_HELPER="$HELPER_SCRIPT")" '.kernels[3].driverUnsupported' \
        "Scenario 3J: beside $driver the anti-cheat kernel waits while $mods is not on offer"
    printf '%s 40.00 MiB\n' "$mods" >>"$S_ENV/repo"
    printf 'mainstream-performance-eac 167772160\n%s 41943040\n' "$mods" >"$S_ENV/plan-$mods"
    json_3j=$(probe KERNELS_HELPER="$HELPER_SCRIPT")
    assert_jq "$json_3j" "$PROBE_SHAPE" "Scenario 3J: exactly the agreed fields beside $driver"
    assert_jq "$json_3j" '.kernels[3] | .available and (.driverUnsupported | not) and .downloadBytes == 209715200' \
        "Scenario 3J: beside $driver it is on offer with $mods, counted in the download"
    assert_jq "$(probe KERNELS_HELPER="$S_ENV/old-eac-helper")" '.kernels[3].driverUnsupported' \
        "Scenario 3J: an older helper that refuses it beside $driver keeps it unsupported"
    grep -v "^$mods " "$S_ENV/repo" >"$S_ENV/repo.new"
    mv "$S_ENV/repo.new" "$S_ENV/repo"
done
for driver in nvidia nvidia-dkms nvidia-470xx-dkms nvidia-390xx-dkms nvidia-lts; do
    grep -v '^nvidia' "$S_ENV/installed" >"$S_ENV/installed.new"
    mv "$S_ENV/installed.new" "$S_ENV/installed"
    printf '%s 1.0-1\n' "$driver" >>"$S_ENV/installed"
    printf 'mainstream-performance-eac-nvidia-open 40.00 MiB\nmainstream-performance-eac-nvidia-580xx 40.00 MiB\n' >>"$S_ENV/repo"
    assert_jq "$(probe KERNELS_HELPER="$HELPER_SCRIPT")" '.kernels[3].driverUnsupported' \
        "Scenario 3J: $driver has no modules for the anti-cheat kernel"
    grep -v '^mainstream-performance-eac-nvidia' "$S_ENV/repo" >"$S_ENV/repo.new"
    mv "$S_ENV/repo.new" "$S_ENV/repo"
done
grep -v '^nvidia' "$S_ENV/installed" >"$S_ENV/installed.new"
mv "$S_ENV/installed.new" "$S_ENV/installed"
# The helper that knows the modules installs the kernel without headers, so none need be on offer.
grep -v '^mainstream-performance-eac-headers ' "$S_ENV/repo" >"$S_ENV/repo.new"
mv "$S_ENV/repo.new" "$S_ENV/repo"
assert_jq "$(probe KERNELS_HELPER="$HELPER_SCRIPT")" '.kernels[3].available' \
    "Scenario 3J: with no headers on offer the anti-cheat kernel is on offer to the current helper"
assert_jq "$(probe KERNELS_HELPER="$S_ENV/old-eac-helper")" '.kernels[3].available | not' \
    "Scenario 3J: and not to an older one, which installs its headers too"
printf 'mainstream-performance-eac-headers 30.00 MiB\n' >>"$S_ENV/repo"
# Installed: only the modules its package carries count, and the driver in use needs them.
s_tree 7.3.5-1-mainstream-performance-eac mainstream-performance-eac
printf 'mainstream-performance-eac 7.3.5-1\nnvidia-open-dkms 620.73.04-1\n' >>"$S_ENV/installed"
mkdir -p "$S_MODULES/7.3.5-1-mainstream-performance-eac/updates/dkms"
: >"$S_MODULES/7.3.5-1-mainstream-performance-eac/updates/dkms/nvidia.ko.zst"
assert_eq "$(kernel_field "$(probe KERNELS_HELPER="$HELPER_SCRIPT")" mainstream-performance-eac driverMissing)" "true" \
    "Scenario 3J: a DKMS build does not count on the anti-cheat kernel"
mkdir -p "$S_MODULES/7.3.5-1-mainstream-performance-eac/extramodules"
: >"$S_MODULES/7.3.5-1-mainstream-performance-eac/extramodules/nvidia.ko.zst"
assert_eq "$(kernel_field "$(probe KERNELS_HELPER="$HELPER_SCRIPT")" mainstream-performance-eac driverMissing)" "true" \
    "Scenario 3J: nor a module whose package is not installed"
printf 'mainstream-performance-eac-nvidia-open 7.3.5-1\n' >>"$S_ENV/installed"
assert_eq "$(kernel_field "$(probe KERNELS_HELPER="$HELPER_SCRIPT")" mainstream-performance-eac driverMissing)" "false" \
    "Scenario 3J: the module package's modules do"
mv "$S_MODULES/7.3.5-1-mainstream-performance-eac/extramodules/nvidia.ko.zst" "$S_ENV/eac-module.aside"
assert_eq "$(kernel_field "$(probe KERNELS_HELPER="$HELPER_SCRIPT")" mainstream-performance-eac driverMissing)" "true" \
    "Scenario 3J: with the package installed, a DKMS build alone still does not count"
mv "$S_ENV/eac-module.aside" "$S_MODULES/7.3.5-1-mainstream-performance-eac/extramodules/nvidia.ko.zst"
grep -v '^mainstream-performance-eac\|^nvidia' "$S_ENV/installed" >"$S_ENV/installed.new"
mv "$S_ENV/installed.new" "$S_ENV/installed"
rm -rf "$S_MODULES/7.3.5-1-mainstream-performance-eac"

printf '\n=== 4. Privileged Helper mainstream-kernels Tests ===\n'

T_ROOT="$TMP_BASE/root"
T_BIN="$TMP_BASE/mock-bin"
T_STATE="$TMP_BASE/mock-state"
T_MODULES="$T_ROOT/usr/lib/modules"
T_EFIVARS="$T_ROOT/sys/firmware/efi/efivars"
T_VAR="$T_EFIVARS/LimineLastBootedEntry-$ENTRY_GUID"
ESP_T="$T_ROOT/boot/efi"
T_LOG="$T_ROOT/var/log/mainstream/mainstream-kernels.log"
mkdir -p "$T_BIN" "$T_STATE" "$T_MODULES" "$T_EFIVARS" \
         "$T_ROOT/etc/default" "$T_ROOT/proc" "$T_ROOT/usr/local/lib" \
         "$T_ROOT/var/log/mainstream" "$T_ROOT/var/lib/pacman" "$T_ROOT/run/lock" \
         "$ESP_T/EFI/Linux"

printf 'btrfs\n' >"$T_STATE/fstype"
printf '/@\n' >"$T_STATE/subvol"
printf '7.3.5-arch1-1\n' >"$T_STATE/release"
printf '0\n' >"$T_STATE/pacman_fail"
printf '0\n' >"$T_STATE/pacman_no_effect"
printf 'false\n' >"$T_STATE/has_nvidia"
printf '0\n' >"$T_STATE/gpu_detect_rc"
printf '0\n' >"$T_STATE/ensure_rc"
: >"$T_STATE/calls.log"

ESP_UUID=0123456789abcdef0123456789abcdef
IMAGE_BYTES=$((36 * 1024 * 1024))
NEEDED_BYTES=$((IMAGE_BYTES * 2 + 32 * 1024 * 1024))
printf '%s\n' "$((900 * 1024 * 1024))" >"$T_STATE/esp_avail"

cat >"$T_ROOT/etc/default/limine" <<'LIMINE_END'
TARGET_OS_NAME="Mainstream OS\\"
ESP_PATH="/boot/efi"
ENABLE_UKI=yes
CUSTOM_UKI_NAME="mainstream"
LIMINE_END
truncate -s "$IMAGE_BYTES" "$ESP_T/EFI/Linux/mainstream_linux.efi"
write_cpuinfo "$T_ROOT/proc/cpuinfo" "$V3_FLAGS"

# A renamed package keeps its release, so both names give the same module tree.
release_of() {
    case $1 in
        linux) echo 7.3.5-arch1-1 ;;
        mainstream|linux-mainstream) echo 7.3.5-arch1-1-mainstream ;;
        mainstream-performance|linux-mainstream-performance) echo 7.3.5-1-mainstream-performance ;;
        mainstream-performance-eac) echo 7.3.5-1-mainstream-performance-eac ;;
        *) echo "6.0.0-$1" ;;
    esac
}
t_tree() {  # $1 = package: a kernel the test system can start
    local dir
    dir="$T_MODULES/$(release_of "$1")"
    mkdir -p "$dir"
    : >"$dir/vmlinuz"
    printf '%s\n' "$1" >"$dir/pkgbase"
}
t_install() {  # the packages the test system has from the start of a case
    local pkg
    for pkg in "$@"; do
        printf '%s\n' "$pkg" >>"$T_STATE/installed"
        if [[ $pkg == mainstream-performance-eac-nvidia-* ]]; then
            mkdir -p "$T_MODULES/$(release_of mainstream-performance-eac)/extramodules"
            : >"$T_MODULES/$(release_of mainstream-performance-eac)/extramodules/nvidia.ko.zst"
            continue
        fi
        [[ $pkg == *-headers ]] || t_tree "$pkg"
    done
}
t_reset() {  # back to a fresh system: the standard kernel alone, everything on offer
    rm -rf "${T_MODULES:?}"/*
    : >"$T_STATE/installed"
    t_install linux linux-headers
    printf '%s\n' linux linux-headers mainstream mainstream-headers \
        mainstream-performance mainstream-performance-headers >"$T_STATE/repo"
    printf '7.3.5-arch1-1\n' >"$T_STATE/release"
    write_entry_var "$T_VAR" "$MENU_PARENT/linux"
    rm -f "$ESP_T/EFI/Linux/mainstream_mainstream.efi"
    : >"$T_STATE/calls.log"
}

t_mainstream_only() {  # a Default install: the Mainstream kernel alone, and running
    t_reset
    rm -rf "${T_MODULES:?}"/*
    : >"$T_STATE/installed"
    t_install "$PLAIN" "$PLAIN-headers"
    printf '7.3.5-arch1-1-mainstream\n' >"$T_STATE/release"
    write_entry_var "$T_VAR" "$MENU_PARENT/$PLAIN"
    truncate -s "$IMAGE_BYTES" "$ESP_T/EFI/Linux/mainstream_mainstream.efi"
}

# The helper runs on these tools and the stand-ins beside them alone: a package
# manager or boot tool with no stand-in is missing, never the real one.
for tool in bash date mkdir flock head tail tr od dd stat grep mv rm cat sed cp chmod cksum jq awk; do
    ln -s "$(command -v "$tool")" "$T_BIN/$tool"
done

cat >"$T_BIN/findmnt" <<STUB_END
#!/usr/bin/env bash
echo "/dev/nvme0n1p2[\$(<"$T_STATE/subvol")] \$(<"$T_STATE/fstype")"
STUB_END

cat >"$T_BIN/uname" <<STUB_END
#!/usr/bin/env bash
printf '%s\n' "\$(<"$T_STATE/release")"
STUB_END

cat >"$T_BIN/df" <<STUB_END
#!/usr/bin/env bash
echo "df \$*" >>"$T_STATE/calls.log"
printf '    Avail\n%s\n' "\$(<"$T_STATE/esp_avail")"
STUB_END

cat >"$T_BIN/chattr" <<STUB_END
#!/usr/bin/env bash
echo "chattr \$*" >>"$T_STATE/calls.log"
exit 0
STUB_END

# A stand-in for the package database: one installed package per line, one offered
# package per line. An install or a removal moves names and module trees about.
cat >"$T_BIN/pacman" <<STUB_END
#!/usr/bin/env bash
echo "pacman \$*" >>"$T_STATE/calls.log"
release_of() {
    case \$1 in
        linux) echo 7.3.5-arch1-1 ;;
        mainstream|linux-mainstream) echo 7.3.5-arch1-1-mainstream ;;
        mainstream-performance|linux-mainstream-performance) echo 7.3.5-1-mainstream-performance ;;
        mainstream-performance-eac) echo 7.3.5-1-mainstream-performance-eac ;;
        *) echo "6.0.0-\$1" ;;
    esac
}
op=\$1
shift
case \$op in
    -Qq)
        [[ \${1:-} == -- ]] && shift
        (( \$# )) || { cat "$T_STATE/installed"; exit 0; }
        grep -qxF -- "\$1" "$T_STATE/installed" || exit 1
        printf '%s\n' "\$1" ;;
    -Si)
        [[ \${1:-} == -- ]] && shift
        grep -qxF -- "\$1" "$T_STATE/repo" || exit 1
        [[ -f "$T_STATE/si-\$1" ]] && cat "$T_STATE/si-\$1"
        exit 0 ;;
    -Q)
        [[ \${1:-} == -- ]] && shift
        grep -qxF -- "\$1" "$T_STATE/installed" || exit 1
        grep -m1 -- "^\$1 " "$T_STATE/versions" 2>/dev/null || printf '%s 1.0-1\n' "\$1" ;;
    -Qqo)
        [[ \${1:-} == -- ]] && shift
        grep -qxF -- "\$1" "$T_STATE/owned" 2>/dev/null || exit 1 ;;
    -S)
        [[ \$(<"$T_STATE/pacman_fail") == 1 ]] && exit 1
        [[ \$(<"$T_STATE/pacman_no_effect") == 1 ]] && exit 0
        for arg in "\$@"; do
            [[ \$arg == -* ]] && continue
            grep -qxF -- "\$arg" "$T_STATE/installed" || printf '%s\n' "\$arg" >>"$T_STATE/installed"
            [[ \$arg == *-headers ]] && continue
            if [[ \$arg == mainstream-performance-eac-nvidia-* ]]; then
                mkdir -p "$T_MODULES/\$(release_of mainstream-performance-eac)/extramodules"
                : >"$T_MODULES/\$(release_of mainstream-performance-eac)/extramodules/nvidia.ko.zst"
                continue
            fi
            dir="$T_MODULES/\$(release_of "\$arg")"
            mkdir -p "\$dir"
            : >"\$dir/vmlinuz"
            printf '%s\n' "\$arg" >"\$dir/pkgbase"
        done ;;
    -R)
        # A package that something installed still needs is refused, as pacman does.
        for arg in "\$@"; do
            [[ \$arg == -* ]] && continue
            grep -qxF -- "\$arg" "$T_STATE/needed" 2>/dev/null && exit 1
        done
        for arg in "\$@"; do
            [[ \$arg == -* ]] && continue
            grep -vxF -- "\$arg" "$T_STATE/installed" >"$T_STATE/installed.new" || true
            mv -f "$T_STATE/installed.new" "$T_STATE/installed"
        done ;;
    -Rns)
        [[ \$(<"$T_STATE/pacman_fail") == 1 ]] && exit 1
        for arg in "\$@"; do
            [[ \$arg == -* ]] && continue
            grep -vxF -- "\$arg" "$T_STATE/installed" >"$T_STATE/installed.new" || true
            mv -f "$T_STATE/installed.new" "$T_STATE/installed"
            [[ \$arg == *-headers || \$arg == mainstream-performance-eac-nvidia-* ]] || rm -rf "$T_MODULES/\$(release_of "\$arg")"
        done ;;
    *)
        echo "unexpected pacman operation \$op" >&2
        exit 99 ;;
esac
exit 0
STUB_END

for tool in limine-update limine-mkinitcpio limine-enroll-config; do
    cat >"$T_BIN/$tool" <<STUB_END
#!/usr/bin/env bash
echo "$tool \$*" >>"$T_STATE/calls.log"
exit 0
STUB_END
done
# The boot tools' entry tool takes the named entries out of this system's part of the
# menu, with the boot image each one names.
cat >"$T_BIN/limine-entry-tool" <<STUB_END
#!/usr/bin/env bash
echo "limine-entry-tool \$*" >>"$T_STATE/calls.log"
[[ \$(cat "$T_STATE/entry_tool_rc" 2>/dev/null || echo 0) == 0 ]] || exit 1
[[ \$1 == --remove-all ]] || exit 2
shift
conf="$ESP_T/limine.conf"
for name in "\$@"; do
    [[ \$name == --* ]] && continue
    awk -v n="\$name" '
        /^\/[^\/]/ { mine = (\$0 ~ /^\/\+Mainstream OS/) }
        /machine-id=/ { if (index(\$0, "machine-id=") && !index(\$0, "$ESP_UUID")) mine = 0 }
        /^[ \t]*\/\// { skip = mine && (\$0 ~ "^[ \t]*//" n "[ \t]*\$") }
        /^[ \t]*\/[^\/]/ { skip = 0 }
        !skip { print }' "\$conf" >"\$conf.tool" && mv "\$conf.tool" "\$conf"
    [[ " \$* " == *" --keep-files "* ]] || rm -f "$ESP_T/EFI/Linux/mainstream_\$name.efi"
done
exit 0
STUB_END
# sbctl's file database, kept in its own map form. Like sbctl 0.18, its JSON listing
# leaves out every listed file that no longer exists.
T_SBCTL_DB="$T_ROOT/var/lib/sbctl/files.json"
cat >"$T_BIN/sbctl" <<STUB_END
#!/usr/bin/env bash
echo "sbctl \$*" >>"$T_STATE/calls.log"
case "\$*" in
    "setup --print-config") printf 'keydir: /var/lib/sbctl/keys\nfiles_db: /var/lib/sbctl/files.json\n' ;;
    "--json list-files")
        while IFS= read -r f; do
            [[ -e "$T_ROOT\$f" ]] && printf '%s\n' "\$f"
        done < <(jq -r '.[].file' "$T_SBCTL_DB" 2>/dev/null) | jq -R '{file: .}' | jq -cs '.' ;;
    "remove-file "*)
        jq --arg f "\$2" 'del(.[\$f])' "$T_SBCTL_DB" >"$T_SBCTL_DB.new" && mv "$T_SBCTL_DB.new" "$T_SBCTL_DB" ;;
    *) exit 2 ;;
esac
STUB_END
# grub-mkconfig writes the menu for the kernels installed now.
cat >"$T_BIN/grub-mkconfig" <<STUB_END
#!/usr/bin/env bash
echo "grub-mkconfig \$*" >>"$T_STATE/calls.log"
[[ \$1 == -o ]] || exit 2
for d in "$T_MODULES"/*/; do
    [[ -r "\${d}pkgbase" ]] && printf 'linux /vmlinuz-%s\n' "\$(<"\${d}pkgbase")"
done >"\$2"
STUB_END
cat >"$T_BIN/lspci" <<STUB_END
#!/usr/bin/env bash
cat "$T_STATE/lspci" 2>/dev/null
exit 0
STUB_END
chmod +x "$T_BIN"/findmnt "$T_BIN"/uname "$T_BIN"/df "$T_BIN"/chattr "$T_BIN"/pacman "$T_BIN"/limine-* "$T_BIN"/lspci "$T_BIN"/sbctl "$T_BIN"/grub-mkconfig
refute "the real package manager cannot be reached from the test system" \
    env -i PATH="$T_BIN" bash -c 'command -v pacman | grep -q "^/usr"'

# Stand-ins for the shared GPU steps. Each records that it ran and with what.
write_gpu_libs() {
    cat >"$T_ROOT/usr/local/lib/gpu-config.sh" <<STUB_END
gpu_detect() {
    echo "gpu_detect" >>"$T_STATE/calls.log"
    HAS_NVIDIA=\$(<"$T_STATE/has_nvidia")
    return "\$(<"$T_STATE/gpu_detect_rc")"
}
gpu_classify_nvidia_driver() {
    echo "gpu_classify_nvidia_driver" >>"$T_STATE/calls.log"
    NVIDIA_DRIVER_FAMILY=nvidia-open
}
STUB_END
    cat >"$T_ROOT/usr/local/lib/gpu-driver-install.sh" <<STUB_END
gpu_nvidia_ensure_modules() {
    echo "gpu_nvidia_ensure_modules family=\$NVIDIA_DRIVER_FAMILY sudo=[\$GPU_SUDO] refresh=\$GPU_DB_REFRESH" >>"$T_STATE/calls.log"
    # A swap whose rollback failed: the module it was given to drop goes.
    [[ ! -f "$T_STATE/ensure_drops" ]] || rm -f -- "\$(<"$T_STATE/ensure_drops")"
    return "\$(<"$T_STATE/ensure_rc")"
}
STUB_END
}
write_gpu_libs

run_helper() {
    MAINSTREAM_KERNELS_TEST_ROOT="$T_ROOT" \
    MAINSTREAM_KERNELS_TEST_BIN="$T_BIN" \
    "$HELPER_SCRIPT" "$@"
}

calls() {  # how many logged tool calls match $1
    grep -c -- "$1" "$T_STATE/calls.log" || true
}

call_line() {  # the line of the first logged tool call matching $1
    grep -n -- "$1" "$T_STATE/calls.log" | head -n1 | cut -d: -f1
}

is_installed() {
    grep -qxF -- "$1" "$T_STATE/installed"
}

no_package_change() {
    [[ $(calls '^pacman -S \|^pacman -R') == 0 ]]
}

reason_of() {  # the one sentence a refused call prints
    stderr_of run_helper "$@"
}

PLAIN=mainstream
PERF=mainstream-performance

# 4.1 Bad usage and names
t_reset
expect_rc 2 "unknown subcommand exits 2" run_helper bogus-cmd "$PLAIN"
expect_rc 2 "no subcommand exits 2" run_helper
for verb in install remove next; do
    expect_rc 2 "$verb with no kernel exits 2" run_helper "$verb"
    expect_rc 2 "$verb with two kernels exits 2" run_helper "$verb" "$PLAIN" "$PERF"
    expect_rc 2 "$verb with an option after the kernel exits 2" run_helper "$verb" "$PLAIN" --force
done
SENTINEL="$TMP_BASE/metacharacter-ran"
for name in linux-lts linux-zen mainstream-headers mainstream-performance-headers \
            mainstream-anticheat LINUX-MAINSTREAM "" " " "mainstream " " mainstream" \
            mainstream-system mainstream-performance-eac-headers \
            linux-mainstream-headers linux-mainstream-performance-headers \
            "mainstream mainstream-headers" "mainstream;touch $SENTINEL" \
            "\$(touch $SENTINEL)" "\`touch $SENTINEL\`" "mainstream|touch $SENTINEL" \
            "mainstream&&touch $SENTINEL" "mainstream*" "linux-mainstrea?" \
            "../../$PLAIN" "/var/cache/pacman/pkg/mainstream-7.3.5-1-x86_64.pkg.tar.zst" \
            "./mainstream.pkg.tar.zst" "-U" "--overwrite=*" $'mainstream\nlinux' "mainstream'"; do
    for verb in install remove next; do
        expect_rc 2 "$verb refuses the name '${name//$'\n'/\\n}'" run_helper "$verb" "$name"
    done
done
check "a refused name runs nothing" test ! -s "$T_STATE/calls.log"
refute "a name with shell metacharacters is never run" test -e "$SENTINEL"
check "a refused name changes no package" no_package_change
check "the reason for a refusal reaches stderr as one line" \
    test "$(reason_of install linux-lts)" = "mainstream-kernels: this kernel cannot be installed on this system"
check "a name with a line break stays one line in the log" \
    test "$(grep -c 'invoked: install mainstream?linux' "$T_LOG")" = 1

# 4.2 install: every refusal
t_reset
echo overlay >"$T_STATE/fstype"
expect_rc 3 "install started from a snapshot exits 3" run_helper install "$PLAIN"
check "install from a snapshot names the snapshot as the reason" \
    grep -q '^mainstream-kernels: started from a snapshot' <<<"$(reason_of install "$PLAIN")"
check "nothing is installed from a snapshot" no_package_change
echo btrfs >"$T_STATE/fstype"
for subvol in /@/.snapshots/8/snapshot /.snapshots/8/snapshot /@.snapshots/12/snapshot; do
    echo "$subvol" >"$T_STATE/subvol"
    expect_rc 3 "install started on the snapshot subvolume $subvol exits 3" run_helper install "$PERF"
done
check "nothing is installed on a snapshot subvolume" no_package_change
echo /@ >"$T_STATE/subvol"

for tool in limine-update limine-mkinitcpio limine-enroll-config; do
    mv "$T_BIN/$tool" "$T_BIN/$tool.aside"
    expect_rc 3 "install without $tool exits 3" run_helper install "$PLAIN"
    mv "$T_BIN/$tool.aside" "$T_BIN/$tool"
done
check "nothing is installed without the Limine boot tools" no_package_change

for flag in avx avx2 bmi1 bmi2 f16c fma movbe xsave abm; do
    write_cpuinfo "$T_ROOT/proc/cpuinfo" "${V3_FLAGS/ $flag / }"
    expect_rc 5 "install of the performance kernel on a processor without $flag exits 5" run_helper install "$PERF"
done
write_cpuinfo "$T_ROOT/proc/cpuinfo" "${V3_FLAGS/ avx2/}"
expect_rc 5 "install of the performance kernel on a processor without AVX2 exits 5" run_helper install "$PERF"
check "the reason names the kernel and what it needs" \
    grep -q "^mainstream-kernels: this processor cannot run $PERF" <<<"$(reason_of install "$PERF")"
mv "$T_ROOT/proc/cpuinfo" "$T_ROOT/proc/cpuinfo.aside"
expect_rc 5 "install of the performance kernel on a processor that cannot be read exits 5" run_helper install "$PERF"
mv "$T_ROOT/proc/cpuinfo.aside" "$T_ROOT/proc/cpuinfo"
check "the performance kernel is never installed on a processor that cannot run it" no_package_change
check "the Mainstream kernel installs on a processor without AVX2" run_helper install "$PLAIN"
check "and it is installed" is_installed "$PLAIN"
write_cpuinfo "$T_ROOT/proc/cpuinfo" "${V3_FLAGS/ abm / lzcnt }"
t_reset
check "the performance kernel installs on a processor that names lzcnt in place of abm" run_helper install "$PERF"
write_cpuinfo "$T_ROOT/proc/cpuinfo" "$V3_FLAGS"

# The anti-cheat kernel needs the performance kernel's processor, and is refused where
# an NVIDIA driver is in use: it loads only modules signed with its own key.
EAC=mainstream-performance-eac
t_reset
printf '%s\n' "$EAC" "$EAC-headers" >>"$T_STATE/repo"
write_cpuinfo "$T_ROOT/proc/cpuinfo" "${V3_FLAGS/ avx2/}"
expect_rc 5 "install of the anti-cheat kernel on a processor without AVX2 exits 5" run_helper install "$EAC"
write_cpuinfo "$T_ROOT/proc/cpuinfo" "$V3_FLAGS"
# Drivers the anti-cheat kernel has no modules for.
for driver in nvidia nvidia-dkms nvidia-lts nvidia-470xx-dkms nvidia-390xx-dkms; do
    t_reset
    printf '%s\n' "$EAC" "$EAC-nvidia-open" "$EAC-nvidia-580xx" >>"$T_STATE/repo"
    printf '%s\n' "$driver" nvidia-utils >>"$T_STATE/installed"
    expect_rc 13 "install of the anti-cheat kernel beside $driver exits 13" run_helper install "$EAC"
    check "and nothing is installed beside $driver" no_package_change
done
# The open and 580xx drivers get the modules built with the kernel, once a repository
# offers them.
eac_modules_offered() {  # $1 = family, $2 = the userspace version the modules need
    local mods="$EAC-nvidia-${1#nvidia-}" user=nvidia-utils
    [[ $1 == nvidia-580xx ]] && user=nvidia-580xx-utils
    printf '%s\n' "$EAC" "$mods" >>"$T_STATE/repo"
    printf 'Name            : %s\nVersion         : 7.3.5-1\nDepends On      : %s=7.3.5-1  %s=%s\n' \
        "$mods" "$EAC" "$user" "$2" >"$T_STATE/si-$mods"
}
for driver in nvidia-open-dkms nvidia-open nvidia-580xx-dkms; do
    family=nvidia-open user=nvidia-utils ver=620.73.04
    [[ $driver == nvidia-580xx-* ]] && family=nvidia-580xx user=nvidia-580xx-utils ver=580.196.07
    mods="$EAC-nvidia-${family#nvidia-}"
    t_reset
    printf '%s\n' "$EAC" >>"$T_STATE/repo"
    printf '%s\n' "$driver" "$user" >>"$T_STATE/installed"
    printf '%s %s-1\n' "$user" "$ver" >"$T_STATE/versions"
    expect_rc 13 "install of the anti-cheat kernel beside $driver exits 13 while no repository offers $mods" \
        run_helper install "$EAC"
    check "the reason names the package" grep -q "no repository offers $mods yet" <<<"$(reason_of install "$EAC")"
    check "and nothing is installed" no_package_change
    t_reset
    eac_modules_offered "$family" "$ver"
    printf '%s\n' "$driver" "$user" >>"$T_STATE/installed"
    printf '%s %s-1\n' "$user" "$ver" >"$T_STATE/versions"
    check "the anti-cheat kernel installs beside $driver" run_helper install "$EAC"
    check "with $mods in the same transaction, and without headers" \
        test "$(calls "^pacman -S --needed --noconfirm $EAC $mods\$")" = 1
    check "and $mods is installed" is_installed "$mods"
    refute "and its headers are not" is_installed "$EAC-headers"
    check "its NVIDIA module counts" test -f "$T_MODULES/7.3.5-1-mainstream-performance-eac/extramodules/nvidia.ko.zst"
    # Built for another userspace: the system update comes first.
    t_reset
    eac_modules_offered "$family" "$ver.1"
    printf '%s\n' "$driver" "$user" >>"$T_STATE/installed"
    printf '%s %s-1\n' "$user" "$ver" >"$T_STATE/versions"
    expect_rc 14 "install beside $driver exits 14 when $mods needs another $user" run_helper install "$EAC"
    check "the reason says to update first" grep -q "update the system first" <<<"$(reason_of install "$EAC")"
    check "and nothing is installed, the userspace included" no_package_change
done
# A release in the dependency is matched exactly; a version without one matches any.
t_reset
eac_modules_offered nvidia-open 620.73.04-2
printf '%s\n' nvidia-open-dkms nvidia-utils >>"$T_STATE/installed"
printf 'nvidia-utils 620.73.04-1\n' >"$T_STATE/versions"
expect_rc 14 "a dependency on another release of the userspace exits 14" run_helper install "$EAC"
t_reset
eac_modules_offered nvidia-open 620.73.04-1
printf '%s\n' nvidia-open-dkms nvidia-utils >>"$T_STATE/installed"
printf 'nvidia-utils 620.73.04-1\n' >"$T_STATE/versions"
check "the same release installs" run_helper install "$EAC"
# The userspace only another package provides does not stand in for it.
t_reset
eac_modules_offered nvidia-open 620.73.04
printf '%s\n' nvidia-open-dkms nvidia-580xx-utils >>"$T_STATE/installed"
printf 'nvidia-580xx-utils 620.73.04-1\n' >"$T_STATE/versions"
expect_rc 14 "a missing userspace exits 14" run_helper install "$EAC"
rm -f "$T_STATE/versions" "$T_STATE"/si-*
t_reset
printf '%s\n' "$EAC" "$EAC-headers" >>"$T_STATE/repo"
printf '%s\n' nvidia-utils >>"$T_STATE/installed"
check "the anti-cheat kernel installs where no NVIDIA kernel driver is" run_helper install "$EAC"
refute "and without its headers, so DKMS never builds for it" is_installed "$EAC-headers"
check "it is installed by itself" test "$(calls "^pacman -S --needed --noconfirm $EAC\$")" = 1
# Headers an older install gave it come off before it installs, with a plain removal.
for headers in "$EAC-headers" "linux-$EAC-headers"; do
    t_reset
    printf '%s\n' "$EAC" >>"$T_STATE/repo"
    printf '%s\n' "$headers" >>"$T_STATE/installed"
    check "the anti-cheat kernel installs where $headers is left from before" run_helper install "$EAC"
    check "and $headers is removed with pacman -R" test "$(calls "^pacman -R --noconfirm $headers\$")" = 1
    refute "so it is gone" is_installed "$headers"
    check "before the kernel's own transaction" \
        test "$(call_line "^pacman -R --noconfirm")" -lt "$(call_line "^pacman -S --needed --noconfirm $EAC")"
done
t_reset
printf '%s\n' "$EAC" >>"$T_STATE/repo"
printf '%s\n' "$EAC-headers" >>"$T_STATE/installed"
printf '%s\n' "$EAC-headers" >"$T_STATE/needed"
check "headers another package needs do not stop the install" run_helper install "$EAC"
check "they stay installed" is_installed "$EAC-headers"
check "and the log says so once" test "$(grep -c "$EAC-headers stays installed" "$T_LOG")" = 1
check "nothing forces them off" test "$(calls '^pacman -R[a-z]*d')" = 0
rm -f "$T_STATE/needed"
t_reset
printf '%s\n' "$EAC" "$PERF-headers" >>"$T_STATE/repo"
check "without the old headers no removal runs" run_helper install "$EAC"
check "so pacman -R is never called" test "$(calls '^pacman -R ')" = 0
t_reset
printf '%s\n' "$EAC-headers" >>"$T_STATE/installed"
check "another kernel's install leaves them alone" run_helper install "$PERF"
check "so they stay" is_installed "$EAC-headers"
t_reset
printf '%s\n' "$EAC" >>"$T_STATE/repo"
check "a repository that offers no headers for the anti-cheat kernel still offers it" run_helper install "$EAC"
# DKMS builds NVIDIA's module for it too, but that module does not load there.
nvidia_module_counts() {  # $1 = kernel package
    (
        export MAINSTREAM_KERNELS_TEST_ROOT="$T_ROOT" MAINSTREAM_KERNELS_TEST_BIN="$T_BIN"
        # shellcheck source=/dev/null
        source "$HELPER_SCRIPT"
        kernel_has_nvidia_module "$1"
    )
}
mkdir -p "$T_MODULES/7.3.5-1-mainstream-performance-eac/updates/dkms"
: >"$T_MODULES/7.3.5-1-mainstream-performance-eac/updates/dkms/nvidia.ko.zst"
refute "a DKMS-built NVIDIA module does not count for the anti-cheat kernel" nvidia_module_counts "$EAC"
mkdir -p "$T_MODULES/7.3.5-1-mainstream-performance-eac/kernel/drivers/video"
: >"$T_MODULES/7.3.5-1-mainstream-performance-eac/kernel/drivers/video/nvidia.ko.zst"
refute "nor does one anywhere but extramodules" nvidia_module_counts "$EAC"
mkdir -p "$T_MODULES/7.3.5-1-mainstream-performance-eac/extramodules"
: >"$T_MODULES/7.3.5-1-mainstream-performance-eac/extramodules/nvidia.ko.zst"
check "the one its module package carries does" nvidia_module_counts "$EAC"
check "and on any other kernel a DKMS build counts" bash -c '
    mkdir -p "$1/7.3.5-1-mainstream-performance/updates/dkms" && : >"$1/7.3.5-1-mainstream-performance/vmlinuz" &&
    printf "mainstream-performance\n" >"$1/7.3.5-1-mainstream-performance/pkgbase" &&
    : >"$1/7.3.5-1-mainstream-performance/updates/dkms/nvidia.ko.zst"' _ "$T_MODULES"
check "so it counts there" nvidia_module_counts "$PERF"
t_reset
# Removing the kernel takes its modules with it.
t_install "$EAC" "$EAC-nvidia-open"
check "remove of the anti-cheat kernel succeeds" run_helper remove "$EAC"
check "with its NVIDIA modules in the same transaction" \
    test "$(calls "^pacman -Rns --noconfirm $EAC $EAC-nvidia-open\$")" = 1
refute "and the modules are gone" is_installed "$EAC-nvidia-open"
t_reset

t_reset
printf '%s\n' "$((NEEDED_BYTES - 1))" >"$T_STATE/esp_avail"
expect_rc 6 "install exits 6 when the EFI partition is one byte short of twice the image plus 32 MiB" \
    run_helper install "$PLAIN"
check "the reason gives the free space and the need" \
    grep -q '^mainstream-kernels: the EFI partition has 103 MiB free and another kernel needs 104 MiB$' <<<"$(reason_of install "$PLAIN")"
check "nothing is installed without room" no_package_change
check "the free space asked about is the EFI partition's" test "$(calls "^df -B1 --output=avail -- $ESP_T\$")" -ge 1
printf '%s\n' "$NEEDED_BYTES" >"$T_STATE/esp_avail"
check "install succeeds with exactly twice the image plus 32 MiB free" run_helper install "$PLAIN"
t_reset
printf '%s\n' "$((IMAGE_BYTES + 32 * 1024 * 1024))" >"$T_STATE/esp_avail"
expect_rc 6 "room for one copy of the image is not enough" run_helper install "$PLAIN"
printf 'not a number\n' >"$T_STATE/esp_avail"
expect_rc 6 "free space that cannot be read exits 6" run_helper install "$PLAIN"
printf '%s\n' "$((900 * 1024 * 1024))" >"$T_STATE/esp_avail"
mv "$ESP_T/EFI/Linux/mainstream_linux.efi" "$TMP_BASE/image.aside"
truncate -s "$((500 * 1024 * 1024))" "$ESP_T/EFI/Linux/mainstream_mainstream.efi"
expect_rc 6 "install exits 6 when no installed kernel's boot image can be found" run_helper install "$PLAIN"
check "the image of a kernel that is not installed is not measured" \
    grep -q "could not find an installed kernel's boot image" <<<"$(reason_of install "$PLAIN")"
rm "$ESP_T/EFI/Linux/mainstream_mainstream.efi"
mkdir -p "$ESP_T/0123abcd/linux"
truncate -s "$((16 * 1024 * 1024))" "$ESP_T/0123abcd/linux/vmlinuz-linux"
truncate -s "$((20 * 1024 * 1024))" "$ESP_T/0123abcd/linux/initramfs-linux.img"
printf '%s\n' "$((NEEDED_BYTES - 1))" >"$T_STATE/esp_avail"
expect_rc 6 "a kernel and initramfs kept apart are measured together: one byte short" run_helper install "$PLAIN"
printf '%s\n' "$NEEDED_BYTES" >"$T_STATE/esp_avail"
check "a kernel and initramfs kept apart are measured together: exactly enough" run_helper install "$PLAIN"
rm -rf "$ESP_T/0123abcd"
# A Mainstream-only install has no boot image of Arch's kernel. The room comes from
# the kernels it has.
t_mainstream_only
printf '%s\n' "$((NEEDED_BYTES - 1))" >"$T_STATE/esp_avail"
expect_rc 6 "without Arch's kernel the Mainstream kernel's image is measured: one byte short" run_helper install "$PERF"
printf '%s\n' "$NEEDED_BYTES" >"$T_STATE/esp_avail"
check "without Arch's kernel the Mainstream kernel's image is measured: exactly enough" run_helper install "$PERF"
mv "$TMP_BASE/image.aside" "$ESP_T/EFI/Linux/mainstream_linux.efi"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
truncate -s "$((IMAGE_BYTES + 1024 * 1024))" "$ESP_T/EFI/Linux/mainstream_mainstream.efi"
expect_rc 6 "the largest image of the installed kernels sets the room" run_helper install "$PERF"
rm "$ESP_T/EFI/Linux/mainstream_mainstream.efi"
printf '%s\n' "$((900 * 1024 * 1024))" >"$T_STATE/esp_avail"
mv "$ESP_T" "$ESP_T.aside"
t_reset
expect_rc 6 "install exits 6 when the EFI partition cannot be found" run_helper install "$PLAIN"
check "nothing is installed when the room cannot be measured" no_package_change
mv "$ESP_T.aside" "$ESP_T"
printf '%s\n' "$((900 * 1024 * 1024))" >"$T_STATE/esp_avail"

t_reset
grep -vxF "$PLAIN" "$T_STATE/repo" >"$T_STATE/repo.new"
mv "$T_STATE/repo.new" "$T_STATE/repo"
expect_rc 11 "install exits 11 when no repository offers the kernel" run_helper install "$PLAIN"
t_reset
grep -vxF "$PERF-headers" "$T_STATE/repo" >"$T_STATE/repo.new"
mv "$T_STATE/repo.new" "$T_STATE/repo"
expect_rc 11 "install exits 11 when no repository offers the kernel's headers" run_helper install "$PERF"
check "a kernel is never installed without its headers on offer" no_package_change

t_reset
echo 1 >"$T_STATE/pacman_fail"
expect_rc 4 "install exits 4 when the transaction fails" run_helper install "$PLAIN"
check "no driver step runs after a failed transaction" test "$(calls '^gpu_')" = 0
echo 0 >"$T_STATE/pacman_fail"
echo 1 >"$T_STATE/pacman_no_effect"
expect_rc 4 "install exits 4 when the transaction leaves the kernel not installed" run_helper install "$PLAIN"
check "no driver step runs for a kernel that is not there" test "$(calls '^gpu_')" = 0
echo 0 >"$T_STATE/pacman_no_effect"

# 4.3 install: the transaction and the driver step
t_reset
check "install succeeds on a fresh system" run_helper install "$PLAIN"
check "the transaction is the kernel and its headers, and nothing else" \
    test "$(grep -c '^pacman -S ' "$T_STATE/calls.log")" = 1 -a \
         "$(grep -cx "pacman -S --needed --noconfirm $PLAIN $PLAIN-headers" "$T_STATE/calls.log")" = 1
check "nothing is removed by an install" test "$(calls '^pacman -R')" = 0
check "no package file and no database refresh is ever asked for" test "$(calls '^pacman -U\|^pacman -Sy\|^pacman .* -U')" = 0
check "the kernel and its headers are installed" test -f "$T_MODULES/7.3.5-arch1-1-mainstream/vmlinuz" -a \
    "$(grep -cxF -e "$PLAIN" -e "$PLAIN-headers" "$T_STATE/installed")" = 2
check "the card is looked for after the transaction" \
    test "$(call_line '^pacman -S ')" -lt "$(call_line '^gpu_detect')"
check "no NVIDIA step runs without an NVIDIA card" test "$(calls '^gpu_classify\|^gpu_nvidia_ensure')" = 0
check "the boot menu's record is left alone by an install" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
check "the transaction is logged" grep -q "install: pacman -S --needed --noconfirm $PLAIN $PLAIN-headers" "$T_LOG"

t_reset
check "install of the performance kernel succeeds" run_helper install "$PERF"
check "its transaction is that kernel and its headers" \
    test "$(grep -c '^pacman -S ' "$T_STATE/calls.log")" = 1 -a \
         "$(grep -cx "pacman -S --needed --noconfirm $PERF $PERF-headers" "$T_STATE/calls.log")" = 1

t_reset
echo 1 >"$T_STATE/gpu_detect_rc"
echo true >"$T_STATE/has_nvidia"
check "install succeeds on a machine where no display device is found" run_helper install "$PLAIN"
check "no NVIDIA step runs when no display device is found" test "$(calls '^gpu_classify\|^gpu_nvidia_ensure')" = 0
echo 0 >"$T_STATE/gpu_detect_rc"

t_reset
check "install succeeds with an NVIDIA card" run_helper install "$PLAIN"
check "with an NVIDIA card every installed kernel is given a module, once" \
    test "$(grep -cx 'gpu_nvidia_ensure_modules family=nvidia-open sudo=\[\] refresh=false' "$T_STATE/calls.log")" = 1
check "the driver is classified before the modules are built" \
    test "$(call_line '^gpu_detect')" -lt "$(call_line '^gpu_classify')" -a \
         "$(call_line '^gpu_classify')" -lt "$(call_line '^gpu_nvidia_ensure')"
check "the modules are built after the kernel is in" \
    test "$(call_line '^pacman -S ')" -lt "$(call_line '^gpu_nvidia_ensure')"

t_reset
echo 1 >"$T_STATE/ensure_rc"
expect_rc 7 "install exits 7 when only the driver step fails" run_helper install "$PERF"
check "the kernel stays installed when the driver step fails" is_installed "$PERF"
check "its headers stay too" is_installed "$PERF-headers"
check "nothing is removed after a failed driver step" test "$(calls '^pacman -R')" = 0
t_reset
check "the reason names the kernel and says to stay on the current one" \
    grep -q "^mainstream-kernels: $PLAIN is installed, but the graphics driver could not be built for it; keep using the kernel you are on" \
        <<<"$(reason_of install "$PLAIN")"
# Another kernel left without a module does not fail the install of one that has its own.
t_reset
mkdir -p "$T_MODULES/7.3.5-1-mainstream-performance/updates/dkms"
: >"$T_MODULES/7.3.5-1-mainstream-performance/updates/dkms/nvidia.ko.zst"
: >"$T_LOG"
check "install succeeds when only another kernel is left without a module" run_helper install "$PERF"
check "the kernel left without one is logged" grep -q "install: linux has no NVIDIA module" "$T_LOG"
refute "the new kernel is not logged as without one" grep -q "install: $PERF has no NVIDIA module" "$T_LOG"
echo 0 >"$T_STATE/ensure_rc"
echo false >"$T_STATE/has_nvidia"

for lib in gpu-config.sh gpu-driver-install.sh; do
    t_reset
    echo true >"$T_STATE/has_nvidia"
    rm "$T_ROOT/usr/local/lib/$lib"
    : >"$TMP_BASE/stderr"
    install_rc=0
    run_helper install "$PLAIN" 2>"$TMP_BASE/stderr" >/dev/null || install_rc=$?
    assert_eq "$install_rc" "0" "install carries on without $lib"
    check "and says that $lib is missing" grep -q "^mainstream-kernels: /usr/local/lib/$lib is missing" "$TMP_BASE/stderr"
    check "and runs no driver step" test "$(calls '^gpu_')" = 0
    check "and the kernel is installed" is_installed "$PLAIN"
    write_gpu_libs
done
echo false >"$T_STATE/has_nvidia"

# A library that fails to load says nothing about a machine without NVIDIA's driver.
for lib in gpu-config.sh gpu-driver-install.sh; do
    t_reset
    printf 'return 1\n' >>"$T_ROOT/usr/local/lib/$lib"
    : >"$T_LOG"
    check "install succeeds with no NVIDIA driver when $lib fails to load" run_helper install "$PLAIN"
    check "the load failure is logged ($lib)" \
        grep -q "install: the graphics driver libraries could not be loaded" "$T_LOG"
    refute "and no kernel is logged as without a module ($lib)" grep -q "has no NVIDIA module" "$T_LOG"
    t_reset
    printf '%s\n' nvidia-open-dkms nvidia-utils >>"$T_STATE/installed"
    : >"$T_LOG"
    expect_rc 7 "install exits 7 when $lib fails to load, NVIDIA's driver is installed and the kernel has no module" \
        run_helper install "$PLAIN"
    check "the kernels without one are logged ($lib)" grep -q "install: $PLAIN has no NVIDIA module" "$T_LOG"
    t_reset
    printf '%s\n' nvidia-open-dkms nvidia-utils >>"$T_STATE/installed"
    mkdir -p "$T_MODULES/7.3.5-arch1-1-mainstream/updates/dkms"
    : >"$T_MODULES/7.3.5-arch1-1-mainstream/updates/dkms/nvidia.ko.zst"
    check "install succeeds when $lib fails to load and the kernel has its module" run_helper install "$PLAIN"
    write_gpu_libs
done

# The driver step must not take a module away from a kernel that had one.
nvidia_tree() {  # $1 = release: a DKMS-built NVIDIA module in it
    mkdir -p "$T_MODULES/$1/updates/dkms"
    : >"$T_MODULES/$1/updates/dkms/nvidia.ko.zst"
}
for ensure in 1 0; do
    t_reset
    echo true >"$T_STATE/has_nvidia"
    echo "$ensure" >"$T_STATE/ensure_rc"
    nvidia_tree 7.3.5-arch1-1
    nvidia_tree 7.3.5-1-mainstream-performance
    printf '%s\n' "$T_MODULES/7.3.5-arch1-1/updates/dkms/nvidia.ko.zst" >"$T_STATE/ensure_drops"
    : >"$T_LOG"
    expect_rc 15 "install exits 15 when another kernel loses its module (driver step rc $ensure)" run_helper install "$PERF"
    check "the kernel that lost it is logged (driver step rc $ensure)" grep -q "install: linux lost its NVIDIA module" "$T_LOG"
    check "the new kernel stays installed (driver step rc $ensure)" is_installed "$PERF"
done
t_reset
echo true >"$T_STATE/has_nvidia"
echo 1 >"$T_STATE/ensure_rc"
nvidia_tree 7.3.5-arch1-1
nvidia_tree 7.3.5-1-mainstream-performance
printf '%s\n' "$T_MODULES/7.3.5-arch1-1/updates/dkms/nvidia.ko.zst" >"$T_STATE/ensure_drops"
check "the reason names the kernel that lost its module" \
    grep -q "^mainstream-kernels: $PERF is installed, but linux lost the NVIDIA module it had; do not start linux" \
        <<<"$(reason_of install "$PERF")"
# The new kernel without its module is still exit 7, before any other loss.
t_reset
echo true >"$T_STATE/has_nvidia"
nvidia_tree 7.3.5-arch1-1
printf '%s\n' "$T_MODULES/7.3.5-arch1-1/updates/dkms/nvidia.ko.zst" >"$T_STATE/ensure_drops"
expect_rc 7 "install exits 7 when the new kernel has no module and another lost its own" run_helper install "$PERF"
# A kernel that keeps its module, or a package replaced under its old name, is no loss.
rm -f "$T_STATE/ensure_drops"
t_reset
echo true >"$T_STATE/has_nvidia"
nvidia_tree 7.3.5-arch1-1
nvidia_tree 7.3.5-1-mainstream-performance
check "install succeeds when every kernel keeps its module" run_helper install "$PERF"
t_reset
rm -rf "${T_MODULES:?}"/*
: >"$T_STATE/installed"
t_install linux linux-headers linux-mainstream linux-mainstream-headers
nvidia_tree 7.3.5-arch1-1-mainstream
check "install of today's package over the old one is no loss of a module" run_helper install "$PLAIN"
# The kernel being installed is judged by its own driver step, not as another
# kernel's loss: reinstalling one that had a module, with a driver step that succeeds.
t_reset
echo true >"$T_STATE/has_nvidia"
echo 0 >"$T_STATE/ensure_rc"
nvidia_tree 7.3.5-arch1-1
printf '%s\n' "$T_MODULES/7.3.5-arch1-1/updates/dkms/nvidia.ko.zst" >"$T_STATE/ensure_drops"
: >"$T_LOG"
: >"$TMP_BASE/stderr"
self_rc=0
run_helper install linux 2>"$TMP_BASE/stderr" >/dev/null || self_rc=$?
assert_eq "$self_rc" "0" "reinstalling a kernel whose own module the driver step took away is not exit 15"
refute "and it is not logged as a lost module" grep -q "lost its NVIDIA module" "$T_LOG"
refute "and nothing says a kernel lost its module" grep -q "lost the NVIDIA module" "$TMP_BASE/stderr"
rm -f "$T_STATE/ensure_drops"
# A driver step that returns 3 failed like any other, and is not a library that
# could not be loaded.
t_reset
echo true >"$T_STATE/has_nvidia"
echo 3 >"$T_STATE/ensure_rc"
: >"$T_LOG"
expect_rc 7 "install exits 7 when the driver step returns 3 and the new kernel has no module" run_helper install "$PERF"
refute "that is not taken for libraries that could not be loaded" \
    grep -q "the graphics driver libraries could not be loaded" "$T_LOG"
check "the kernel left without a module is logged" grep -q "install: $PERF has no NVIDIA module" "$T_LOG"
echo 0 >"$T_STATE/ensure_rc"
echo false >"$T_STATE/has_nvidia"

# Arch's kernel comes from Arch's repositories like the others come from theirs.
t_mainstream_only
check "install of Arch's kernel succeeds on a Mainstream-only system" run_helper install linux
check "its transaction is Arch's kernel and its headers" \
    test "$(grep -c '^pacman -S ' "$T_STATE/calls.log")" = 1 -a \
         "$(grep -cx "pacman -S --needed --noconfirm linux linux-headers" "$T_STATE/calls.log")" = 1
check "Arch's kernel and its headers are installed" test -f "$T_MODULES/7.3.5-arch1-1/vmlinuz" -a \
    "$(grep -cxF -e linux -e linux-headers "$T_STATE/installed")" = 2
check "the boot menu's record is left alone by installing Arch's kernel" entry_var_is "$T_VAR" "$MENU_PARENT/$PLAIN"
t_mainstream_only
write_cpuinfo "$T_ROOT/proc/cpuinfo" "${V3_FLAGS/ avx2/}"
check "Arch's kernel installs on a processor without AVX2" run_helper install linux
write_cpuinfo "$T_ROOT/proc/cpuinfo" "$V3_FLAGS"
t_mainstream_only
grep -vxF linux-headers "$T_STATE/repo" >"$T_STATE/repo.new"
mv "$T_STATE/repo.new" "$T_STATE/repo"
expect_rc 11 "install of Arch's kernel exits 11 when no repository offers its headers" run_helper install linux
check "Arch's kernel is never installed without its headers on offer" no_package_change

# 4.4 remove
t_reset
t_install "$PLAIN" "$PLAIN-headers" "$PERF" "$PERF-headers"
expect_rc 8 "remove refuses Arch's kernel while it is the kernel running now" run_helper remove linux
echo overlay >"$T_STATE/fstype"
expect_rc 3 "remove started from a snapshot exits 3" run_helper remove "$PLAIN"
echo btrfs >"$T_STATE/fstype"
mv "$T_BIN/limine-update" "$T_BIN/limine-update.aside"
expect_rc 3 "remove without the Limine boot tools exits 3" run_helper remove "$PLAIN"
mv "$T_BIN/limine-update.aside" "$T_BIN/limine-update"

printf '7.3.5-arch1-1-mainstream\n' >"$T_STATE/release"
expect_rc 8 "remove refuses the kernel that is running now" run_helper remove "$PLAIN"
check "the reason says to restart with another kernel" \
    grep -q "^mainstream-kernels: $PLAIN is the kernel running now" <<<"$(reason_of remove "$PLAIN")"
# Updated under the running kernel: the tree of the running release is gone.
mv "$T_MODULES/7.3.5-arch1-1-mainstream" "$T_MODULES/7.3.6-arch1-1-mainstream"
expect_rc 8 "remove refuses the running kernel when its module tree is gone" run_helper remove "$PLAIN"
mv "$T_MODULES/7.3.6-arch1-1-mainstream" "$T_MODULES/7.3.5-arch1-1-mainstream"
printf '7.3.5-1-mainstream-performance\n' >"$T_STATE/release"
mv "$T_MODULES/7.3.5-1-mainstream-performance" "$T_MODULES/7.3.6-1-mainstream-performance"
expect_rc 8 "the same for the performance kernel" run_helper remove "$PERF"
mv "$T_MODULES/7.3.6-1-mainstream-performance" "$T_MODULES/7.3.5-1-mainstream-performance"
check "the running kernel is never removed" no_package_change
printf '7.3.5-arch1-1\n' >"$T_STATE/release"

# Arch's kernel goes like the others once another kernel runs.
t_reset
t_install "$PLAIN" "$PLAIN-headers"
printf '7.3.5-arch1-1-mainstream\n' >"$T_STATE/release"
check "remove of Arch's kernel succeeds while another kernel is running" run_helper remove linux
check "the removal is Arch's kernel and its headers, and nothing else" \
    test "$(grep -c '^pacman -R' "$T_STATE/calls.log")" = 1 -a \
         "$(grep -cx "pacman -Rns --noconfirm linux linux-headers" "$T_STATE/calls.log")" = 1
refute "Arch's kernel is gone" is_installed linux
check "the boot menu goes to the Mainstream kernel" entry_var_is "$T_VAR" "$MENU_PARENT/$PLAIN"
# The only kernel stays, Arch's too.
t_reset
printf '6.12.1-1-lts\n' >"$T_STATE/release"
expect_rc 8 "remove refuses Arch's kernel when it is the only kernel" run_helper remove linux
check "the reason says no kernel would be left" \
    grep -q "^mainstream-kernels: removing linux would leave this system with no kernel$" <<<"$(reason_of remove linux)"
check "the only kernel is never removed" no_package_change

# A T2 Mac keeps a Mainstream kernel: Arch's has no T2 drivers.
t_reset
t_install "$PLAIN" "$PLAIN-headers"
printf '%s\n' '00:00.0 0600: 8086:3e30' '02:00.1 0880: 106b:1801 (rev 01)' >"$T_STATE/lspci"
expect_rc 8 "remove refuses the last Mainstream kernel on a T2 Mac" run_helper remove "$PLAIN"
check "the reason names the Mac's keyboard and trackpad" \
    grep -q "^mainstream-kernels: removing $PLAIN would leave this Mac's keyboard and trackpad without a driver$" <<<"$(reason_of remove "$PLAIN")"
check "the last Mainstream kernel stays on a T2 Mac" is_installed "$PLAIN"
rm -f "$T_STATE/lspci"

t_reset
expect_rc 8 "remove refuses a kernel that is not installed" run_helper remove "$PLAIN"
check "the reason says it is not installed" \
    grep -q "^mainstream-kernels: $PLAIN is not installed$" <<<"$(reason_of remove "$PLAIN")"
check "nothing is removed for a kernel that is not installed" no_package_change

# The standard kernel removed by hand, and the one kernel left started from another
# release of itself.
t_reset
t_install "$PLAIN" "$PLAIN-headers"
rm -rf "$T_MODULES/7.3.5-arch1-1"
printf '7.3.4-arch1-1\n' >"$T_STATE/release"
expect_rc 8 "remove refuses a removal that would leave no kernel" run_helper remove "$PLAIN"
check "the reason says no kernel would be left" \
    grep -q "^mainstream-kernels: removing $PLAIN would leave this system with no kernel$" <<<"$(reason_of remove "$PLAIN")"
check "the last kernel is never removed" no_package_change
# A tree with headers only is not a kernel that can start the system.
mkdir -p "$T_MODULES/7.3.5-arch1-1"
printf 'linux\n' >"$T_MODULES/7.3.5-arch1-1/pkgbase"
expect_rc 8 "a module tree with no kernel image does not count as a kernel" run_helper remove "$PLAIN"

t_reset
t_install "$PLAIN" "$PLAIN-headers" "$PERF" "$PERF-headers"
write_entry_var "$T_VAR" "$MENU_PARENT/$PERF"
check "remove succeeds for an installed kernel that is not running" run_helper remove "$PLAIN"
check "the removal is the kernel and its headers, and nothing else" \
    test "$(grep -c '^pacman -R' "$T_STATE/calls.log")" = 1 -a \
         "$(grep -cx "pacman -Rns --noconfirm $PLAIN $PLAIN-headers" "$T_STATE/calls.log")" = 1
check "nothing is installed by a removal" test "$(calls '^pacman -S ')" = 0
refute "the kernel is gone" is_installed "$PLAIN"
check "the other kernels stay" test -f "$T_MODULES/7.3.5-arch1-1/vmlinuz" -a -f "$T_MODULES/7.3.5-1-mainstream-performance/vmlinuz"
check "a remembered entry of another kernel is left alone" entry_var_is "$T_VAR" "$MENU_PARENT/$PERF"
check "and the firmware variable is not touched for it" test "$(calls '^chattr')" = 0

t_reset
t_install "$PLAIN"
check "remove succeeds for a kernel whose headers are not installed" run_helper remove "$PLAIN"
check "the headers are not named when they are not installed" \
    test "$(grep -cx "pacman -Rns --noconfirm $PLAIN" "$T_STATE/calls.log")" = 1

t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_entry_var "$T_VAR" "$MENU_PARENT/$PLAIN"
check "remove succeeds for the kernel the boot menu remembers" run_helper remove "$PLAIN"
check "the boot menu is pointed back at the standard kernel, byte for byte" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
check "the record is rewritten after the removal" \
    test "$(call_line '^pacman -Rns')" -lt "$(call_line '^chattr -i')"

t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_entry_var "$T_VAR" "$MENU_PARENT/$PLAIN"
echo 1 >"$T_STATE/pacman_fail"
expect_rc 4 "remove exits 4 when the transaction fails" run_helper remove "$PLAIN"
check "the boot menu still remembers a kernel that could not be removed" entry_var_is "$T_VAR" "$MENU_PARENT/$PLAIN"
echo 0 >"$T_STATE/pacman_fail"

t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_entry_var "$T_VAR" "$MENU_PARENT/Snapshots/2026-11-22 10:00:00/$PLAIN"
cp "$T_VAR" "$TMP_BASE/var.before"
check "remove succeeds while the boot menu remembers a snapshot" run_helper remove "$PLAIN"
check "a remembered snapshot is left for the startup service to replace" cmp -s "$T_VAR" "$TMP_BASE/var.before"

t_reset
t_install "$PLAIN" "$PLAIN-headers"
rm -rf "$T_EFIVARS"
check "remove succeeds on a system without UEFI" run_helper remove "$PLAIN"
mkdir -p "$T_EFIVARS"

# The default entry ./setup writes as a path names the removed kernel's entry.
T_CONF="$ESP_T/limine.conf"
write_conf() {  # $1 = the default_entry value
    printf 'timeout: 5\nremember_last_entry: yes\ndefault_entry: %s\n\n/+Mainstream OS\\\\\n    //linux\n        protocol: efi\n    //Snapshots\n' "$1" >"$T_CONF"
}
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
check "remove succeeds when the default entry names the kernel" run_helper remove "$PLAIN"
check "the default entry is pointed at the standard kernel in the same block" \
    grep -qxF 'default_entry: Mainstream OS\\/linux' "$T_CONF"
check "only that line changes" test "$(grep -c '' "$T_CONF")" = 8 -a "$(grep -c "$PLAIN" "$T_CONF")" = 0
check "the menu is changed after the removal" \
    test "$(grep -c '^pacman -Rns' "$T_STATE/calls.log")" = 1
check "no checksum is enrolled where the setting is off" test "$(calls '^limine-enroll-config')" = 0
refute "no work file is left beside the menu" test -e "$T_CONF.mainstream-kernels"
printf 'ENABLE_ENROLL_LIMINE_CONFIG=yes\n' >>"$T_ROOT/etc/default/limine"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
check "remove succeeds with the menu's checksum enrolled" run_helper remove "$PLAIN"
check "the new checksum is enrolled" test "$(calls '^limine-enroll-config')" = 1
# The other copies of Limine follow the enrollment, which runs no hooks. Like the
# hooks limine-entry-tool runs, they run under the boot partition's lock: each stub
# logs whether it could take that lock itself.
T_BOOT_LOCK="$T_ROOT/run/lock/boot-partition.lock"
mkdir -p "$T_ROOT/usr/lib/mainstream"
cat >"$T_ROOT/usr/lib/mainstream/limine-signed-copies" <<STUB_END
#!/usr/bin/env bash
exec {fd}>>"$T_BOOT_LOCK"
if flock -n "\$fd"; then lock=free; else lock=held; fi
echo "limine-signed-copies \$* lock=\$lock" >>"$T_STATE/calls.log"
exit "\$(cat "$T_STATE/copies_rc" 2>/dev/null || echo 0)"
STUB_END
chmod +x "$T_ROOT/usr/lib/mainstream/limine-signed-copies"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
check "remove succeeds with the other copies of Limine to update" run_helper remove "$PLAIN"
check "the other copies of Limine are updated once" test "$(calls '^limine-signed-copies')" = 1
check "after the new checksum is enrolled" \
    test "$(call_line '^limine-enroll-config')" -lt "$(call_line '^limine-signed-copies')"
check "while the boot partition's lock is held" test "$(calls '^limine-signed-copies.* lock=held$')" = 1
assert_eq "$(stat -c %a "$T_BOOT_LOCK")" "600" "and no account can open that lock"
check "which is free again afterwards" flock -n "$T_BOOT_LOCK" true
echo 1 >"$T_STATE/copies_rc"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
: >"$TMP_BASE/stderr"
copies_rc=0
run_helper remove "$PLAIN" 2>"$TMP_BASE/stderr" >/dev/null || copies_rc=$?
assert_eq "$copies_rc" "0" "remove still succeeds when the other copies cannot be updated"
check "that is logged" grep -q "The other copies of Limine could not be updated." "$T_LOG"
check "and the default entry is still moved" grep -qxF 'default_entry: Mainstream OS\\/linux' "$T_CONF"
refute "and nothing says it could not be moved" grep -q "default entry could not be pointed" "$TMP_BASE/stderr"
rm -f "$T_STATE/copies_rc"
grep -v '^ENABLE_ENROLL_LIMINE_CONFIG=' "$T_ROOT/etc/default/limine" >"$TMP_BASE/limine.new"
mv "$TMP_BASE/limine.new" "$T_ROOT/etc/default/limine"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
check "remove succeeds with no checksum enrolled and the copies tool present" run_helper remove "$PLAIN"
check "the other copies are left to their hooks when nothing is enrolled" test "$(calls '^limine-signed-copies')" = 0
# An old EFI partition not yet retired after a resize mirrors the menu through its
# boot hook, which no tool runs for this change. The other boot hooks stay out of it.
T_HOOKS="$T_ROOT/etc/boot/hooks/post.d"
mkdir -p "$T_HOOKS"
for hook in 96-mainstream-efi-old 97-mainstream-anticheat; do
    cat >"$T_HOOKS/$hook" <<STUB_END
#!/usr/bin/env bash
exec {fd}>>"$T_BOOT_LOCK"
if flock -n "\$fd"; then lock=free; else lock=held; fi
echo "$hook \$* lock=\$lock" >>"$T_STATE/calls.log"
exit "\$(cat "$T_STATE/hook_rc" 2>/dev/null || echo 0)"
STUB_END
    chmod +x "$T_HOOKS/$hook"
done
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
check "remove succeeds with an old EFI partition to mirror" run_helper remove "$PLAIN"
check "the old partition's hook runs once when the default entry moves" test "$(calls '^96-mainstream-efi-old')" = 1
check "after the menu changed" \
    test "$(call_line '^pacman -Rns')" -lt "$(call_line '^96-mainstream-efi-old')"
check "no other boot hook runs" test "$(calls '^97-mainstream-anticheat')" = 0
check "the old partition's hook runs while the boot partition's lock is held" \
    test "$(calls '^96-mainstream-efi-old.* lock=held$')" = 1
printf 'ENABLE_ENROLL_LIMINE_CONFIG=yes\n' >>"$T_ROOT/etc/default/limine"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
check "remove succeeds with the checksum enrolled and an old EFI partition" run_helper remove "$PLAIN"
check "the old partition's hook runs after the enrollment and the other copies" \
    test "$(calls '^96-mainstream-efi-old')" = 1 -a \
         "$(call_line '^limine-enroll-config')" -lt "$(call_line '^96-mainstream-efi-old')" -a \
         "$(call_line '^limine-signed-copies')" -lt "$(call_line '^96-mainstream-efi-old')"
check "both under the boot partition's lock" \
    test "$(calls '^limine-signed-copies.* lock=held$')" = 1 -a "$(calls '^96-mainstream-efi-old.* lock=held$')" = 1
# A checksum that cannot be enrolled leaves the menu moved, says the step failed and
# runs neither tool after it.
mv "$T_BIN/limine-enroll-config" "$TMP_BASE/limine-enroll-config.aside"
cat >"$T_BIN/limine-enroll-config" <<STUB_END
#!/usr/bin/env bash
echo "limine-enroll-config \$*" >>"$T_STATE/calls.log"
exit 1
STUB_END
chmod +x "$T_BIN/limine-enroll-config"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
: >"$TMP_BASE/stderr"
enroll_rc=0
run_helper remove "$PLAIN" 2>"$TMP_BASE/stderr" >/dev/null || enroll_rc=$?
assert_eq "$enroll_rc" "0" "remove still succeeds when the checksum cannot be enrolled"
check "the default entry is moved all the same" grep -qxF 'default_entry: Mainstream OS\\/linux' "$T_CONF"
check "and the step is reported as failed" grep -q "default entry could not be pointed at linux" "$TMP_BASE/stderr"
check "and neither the other copies nor the old partition's hook run after it" \
    test "$(calls '^limine-signed-copies\|^96-mainstream-efi-old')" = 0
check "and the boot partition's lock is free again" flock -n "$T_BOOT_LOCK" true
mv -f "$TMP_BASE/limine-enroll-config.aside" "$T_BIN/limine-enroll-config"
echo 1 >"$T_STATE/hook_rc"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
: >"$TMP_BASE/stderr"
hook_rc=0
run_helper remove "$PLAIN" 2>"$TMP_BASE/stderr" >/dev/null || hook_rc=$?
assert_eq "$hook_rc" "0" "remove still succeeds when the old partition cannot be mirrored"
check "that is logged" grep -q "The old EFI partition's boot menu could not be updated." "$T_LOG"
refute "and nothing says the default entry could not be moved" grep -q "default entry could not be pointed" "$TMP_BASE/stderr"
rm -f "$T_STATE/hook_rc"
grep -v '^ENABLE_ENROLL_LIMINE_CONFIG=' "$T_ROOT/etc/default/limine" >"$TMP_BASE/limine.new"
mv "$TMP_BASE/limine.new" "$T_ROOT/etc/default/limine"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PERF"
check "remove succeeds with a default entry that stays" run_helper remove "$PLAIN"
check "the old partition's hook does not run when the menu is unchanged" test "$(calls '^96-mainstream-efi-old')" = 0
chmod -x "$T_HOOKS/96-mainstream-efi-old"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
check "remove succeeds with a hook that is not executable" run_helper remove "$PLAIN"
check "and does not run it" test "$(calls '^96-mainstream-efi-old')" = 0
rm -rf "${T_HOOKS:?}"
rm -f "$T_ROOT/usr/lib/mainstream/limine-signed-copies"
for value in 2 "Mainstream OS\\\\/linux" "Mainstream OS\\\\/$PERF"; do
    t_reset
    t_install "$PLAIN" "$PLAIN-headers" "$PERF" "$PERF-headers"
    write_conf "$value"
    cp "$T_CONF" "$TMP_BASE/conf.before"; : >"$T_LOG"
    check "remove succeeds with default_entry: $value" run_helper remove "$PLAIN"
    check "a default entry that is a number or another kernel is left alone ($value)" cmp -s "$T_CONF" "$TMP_BASE/conf.before"
    refute "and nothing says it was changed ($value)" grep -q "default entry names" "$T_LOG"
done
# An entry body that mentions the kernel is not the setting.
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
printf '    //x\n        default_entry: Mainstream OS/%s\n' "$PLAIN" >>"$T_CONF"
check "remove succeeds with the name inside an entry" run_helper remove "$PLAIN"
check "only the header line is changed" test "$(grep -c "/$PLAIN" "$T_CONF")" = 1 -a "$(grep -c '^default_entry: Mainstream OS.*/linux$' "$T_CONF")" = 1
# Without Arch's kernel the menu goes to the best kernel that is left.
t_mainstream_only
t_install "$PERF" "$PERF-headers"
printf '7.3.5-1-mainstream-performance\n' >"$T_STATE/release"
write_conf "Mainstream OS\\\\/$PLAIN"
check "remove succeeds without the standard kernel" run_helper remove "$PLAIN"
check "the default entry is pointed at the performance kernel without the standard kernel" \
    grep -qxF "default_entry: Mainstream OS\\\\/$PERF" "$T_CONF"
check "the remembered entry is pointed at the performance kernel too" entry_var_is "$T_VAR" "$MENU_PARENT/$PERF"
check "and the log names it" grep -q "remove: the boot menu starts $PERF next" "$T_LOG"
# The best kernel left: performance, then Mainstream, then Arch's, and one with the
# NVIDIA module where another kernel has one.
t_reset
t_install "$PLAIN" "$PLAIN-headers" "$PERF" "$PERF-headers"
write_entry_var "$T_VAR" "$MENU_PARENT/$PERF"
write_conf "Mainstream OS\\\\/$PERF"
check "remove succeeds for the remembered performance kernel" run_helper remove "$PERF"
check "the Mainstream kernel comes before Arch's" entry_var_is "$T_VAR" "$MENU_PARENT/$PLAIN"
check "in the default entry too" grep -qxF "default_entry: Mainstream OS\\\\/$PLAIN" "$T_CONF"
t_reset
t_install "$PLAIN" "$PLAIN-headers" "$PERF" "$PERF-headers"
mkdir -p "$T_MODULES/7.3.5-arch1-1/updates/dkms" "$T_MODULES/7.3.5-1-mainstream-performance/updates/dkms"
: >"$T_MODULES/7.3.5-arch1-1/updates/dkms/nvidia.ko.zst"
: >"$T_MODULES/7.3.5-1-mainstream-performance/updates/dkms/nvidia.ko.zst"
write_entry_var "$T_VAR" "$MENU_PARENT/$PERF"
check "remove succeeds with the NVIDIA module on Arch's kernel and not on the Mainstream one" run_helper remove "$PERF"
check "the kernel with the NVIDIA module is the one the menu goes to" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
# None of the three left: the kernel that is.
t_mainstream_only
t_install linux-t2
printf '6.0.0-linux-t2\n' >"$T_STATE/release"
write_conf "Mainstream OS\\\\/$PLAIN"
check "remove succeeds with only another kernel left" run_helper remove "$PLAIN"
check "the menu goes to that kernel" entry_var_is "$T_VAR" "$MENU_PARENT/linux-t2"
check "in the default entry too" grep -qxF "default_entry: Mainstream OS\\\\/linux-t2" "$T_CONF"
# A menu that is a symlink is not written through.
t_reset
t_install "$PLAIN" "$PLAIN-headers"
write_conf "Mainstream OS\\\\/$PLAIN"
mv "$T_CONF" "$TMP_BASE/conf.target"; ln -s "$TMP_BASE/conf.target" "$T_CONF"
check "remove succeeds with a symlinked menu" run_helper remove "$PLAIN"
check "a symlinked menu is not written" grep -qF "/$PLAIN" "$TMP_BASE/conf.target"
check "nor replaced" test -L "$T_CONF"
rm -f "$T_CONF"

# 4.5 next
t_reset
t_install "$PLAIN" "$PLAIN-headers" "$PERF" "$PERF-headers"
check "next succeeds for an installed kernel" run_helper next "$PERF"
check "next writes the parent the record had, then the kernel, byte for byte" \
    entry_var_is "$T_VAR" "$MENU_PARENT/$PERF"
check "the record is 4 attribute bytes, the entry and one zero byte" \
    test "$(stat -c %s "$T_VAR")" = "$((4 + ${#MENU_PARENT} + 1 + ${#PERF} + 1))"
check "the immutable flag is lifted before the write" test "$(grep -cx "chattr -i -- $T_VAR" "$T_STATE/calls.log")" = 1
check "next changes no package" no_package_change
check "next to the Mainstream kernel" run_helper next "$PLAIN"
check "replaces the kernel and keeps the parent" entry_var_is "$T_VAR" "$MENU_PARENT/$PLAIN"
check "next to the standard kernel, to go back" run_helper next linux
check "writes the standard kernel's entry" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
: >"$T_STATE/calls.log"
check "next to the kernel that is already next succeeds" run_helper next linux
check "and writes nothing" test "$(calls '^chattr')" = 0

# The attributes the firmware gave the variable are kept, whatever they are.
printf '\x27\x00\x00\x80%s\0' 'Another Name/linux' >"$T_VAR"
check "next succeeds with other attributes and another parent" run_helper next "$PLAIN"
check "the attributes and the parent are kept as they were" \
    cmp -s "$T_VAR" <(printf '\x27\x00\x00\x80%s\0' "Another Name/$PLAIN")
printf '\x07\x00\x00\x00%s\0' 'Top/Sub Menu/100% /linux' >"$T_VAR"
check "next succeeds under a deeper parent with a percent sign" run_helper next "$PERF"
check "only the last part of the path is replaced" entry_var_is "$T_VAR" "Top/Sub Menu/100% /$PERF"

# On an EFI partition shared with another system, only this system's entries count.
printf '/+Mainstream OS\\\\\n    //linux\n    //%s\n    //Snapshots\n/Arch Linux\n    //linux\n        protocol: linux\n' \
    "$PLAIN" >"$T_CONF"
write_entry_var "$T_VAR" "Arch Linux/linux"
expect_rc 9 "next refuses while the boot menu remembers another system's kernel" run_helper next "$PLAIN"
check "another system's record is unchanged" entry_var_is "$T_VAR" "Arch Linux/linux"
write_entry_var "$T_VAR" "Top/Sub Menu/100% /linux"
expect_rc 9 "next refuses an entry outside this system's top-level entry" run_helper next "$PLAIN"
write_entry_var "$T_VAR" "$MENU_PARENT/linux"
check "next succeeds for this system's entry beside another system's" run_helper next "$PLAIN"
check "and writes this system's entry" entry_var_is "$T_VAR" "$MENU_PARENT/$PLAIN"
write_entry_var "$T_VAR" 'Mainstream OS\\/linux'
check "next takes this system's entry as the menu writes its name" run_helper next "$PLAIN"
# With a machine ID, the entry carrying it is this system's whatever its title.
printf '%s\n' "$ESP_UUID" >"$T_ROOT/etc/machine-id"
printf '/+Renamed\n    comment: machine-id=%s\n    //linux\n/+Mainstream OS\\\\\n    comment: machine-id=%s\n    //linux\n' \
    "$ESP_UUID" ffffffffffffffffffffffffffffffff >"$T_CONF"
write_entry_var "$T_VAR" "Renamed/linux"
check "next succeeds in the entry with this machine's ID" run_helper next "$PLAIN"
check "and keeps that entry" entry_var_is "$T_VAR" "Renamed/$PLAIN"
write_entry_var "$T_VAR" "$MENU_PARENT/linux"
expect_rc 9 "next refuses the entry of another machine with the same title" run_helper next "$PLAIN"
check "that machine's record is unchanged" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
printf '/+A/B\n    comment: machine-id=%s\n    //linux\n' "$ESP_UUID" >"$T_CONF"
write_entry_var "$T_VAR" 'A\/B/linux'
check "next takes this system's entry with a slash in its title as the menu writes it" run_helper next "$PLAIN"
check "and keeps that escaped parent" entry_var_is "$T_VAR" "A\\/B/$PLAIN"
# Limine starts the first top-level entry a remembered path names, so the same title
# is this system's only where its first entry is.
printf '/+Mainstream OS\\\\\n    comment: machine-id=%s\n    //linux\n/+Mainstream OS\\\\\n    comment: machine-id=%s\n    //linux\n' \
    ffffffffffffffffffffffffffffffff "$ESP_UUID" >"$T_CONF"
write_entry_var "$T_VAR" "$MENU_PARENT/linux"
expect_rc 9 "next refuses a title whose first entry is another system's" run_helper next "$PLAIN"
check "that record is unchanged" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
printf '/+Mainstream OS\\\\\n    comment: machine-id=%s\n    //linux\n/+Mainstream OS\\\\\n    comment: machine-id=%s\n    //linux\n' \
    "$ESP_UUID" ffffffffffffffffffffffffffffffff >"$T_CONF"
check "next succeeds where this system's entry comes first under the shared title" run_helper next "$PLAIN"
check "and writes that entry" entry_var_is "$T_VAR" "$MENU_PARENT/$PLAIN"
rm -f "$T_ROOT/etc/machine-id"
# remove leaves another system's record alone too.
printf '/+Mainstream OS\\\\\n    //linux\n    //%s\n/Arch Linux\n    //%s\n' "$PLAIN" "$PLAIN" >"$T_CONF"
write_entry_var "$T_VAR" "Arch Linux/$PLAIN"
check "remove succeeds while another system's entry of that name is remembered" run_helper remove "$PLAIN"
check "and leaves that record alone" entry_var_is "$T_VAR" "Arch Linux/$PLAIN"
t_reset
t_install "$PLAIN" "$PLAIN-headers" "$PERF" "$PERF-headers"
write_entry_var "$T_VAR" "$MENU_PARENT/$PLAIN"
check "remove succeeds while this system's entry is remembered beside another system's" run_helper remove "$PLAIN"
check "and points this system's record at the kernel left" entry_var_is "$T_VAR" "$MENU_PARENT/$PERF"
rm -f "$T_CONF"

t_reset
t_install "$PLAIN" "$PLAIN-headers"
expect_rc 9 "next refuses a kernel that is not installed" run_helper next "$PERF"
check "the record is unchanged" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
# The package is there and its kernel image is not.
rm "$T_MODULES/7.3.5-arch1-1-mainstream/vmlinuz"
expect_rc 9 "next refuses a kernel package with no kernel image" run_helper next "$PLAIN"
: >"$T_MODULES/7.3.5-arch1-1-mainstream/vmlinuz"

for entry in "$MENU_PARENT/Snapshots/2026-11-22 10:00:00/linux" "$MENU_PARENT/Snapshots/41/$PLAIN"; do
    write_entry_var "$T_VAR" "$entry"
    expect_rc 9 "next refuses while the boot menu remembers the snapshot entry '${entry#"$MENU_PARENT"}'" run_helper next "$PLAIN"
    check "the snapshot record is unchanged" entry_var_is "$T_VAR" "$entry"
done
check "the reason names the snapshot" \
    grep -q '^mainstream-kernels: the boot menu remembers a snapshot' <<<"$(reason_of next "$PLAIN")"
for entry in "Windows Boot Manager" "Other System/Fallback" "/linux" "linux" "$MENU_PARENT/"; do
    write_entry_var "$T_VAR" "$entry"
    expect_rc 9 "next refuses while the boot menu remembers '$entry'" run_helper next "$PLAIN"
    check "that record is unchanged" entry_var_is "$T_VAR" "$entry"
done
printf '\x07\x00\x00\x00' >"$T_VAR"
expect_rc 9 "next refuses an empty record" run_helper next "$PLAIN"
printf '\x07\x00' >"$T_VAR"
expect_rc 9 "next refuses a record cut short" run_helper next "$PLAIN"
: >"$T_STATE/calls.log"
rm -f "$T_VAR"
expect_rc 9 "next refuses when the firmware has no record" run_helper next "$PLAIN"
refute "and makes none" test -e "$T_VAR"
write_entry_var "$TMP_BASE/var.elsewhere" "$MENU_PARENT/linux"
ln -s "$TMP_BASE/var.elsewhere" "$T_VAR"
expect_rc 9 "next refuses a symlink in place of the record" run_helper next "$PLAIN"
check "and the file behind it is unchanged" entry_var_is "$TMP_BASE/var.elsewhere" "$MENU_PARENT/linux"
rm -f "$T_VAR"
rm -rf "$T_EFIVARS"
expect_rc 9 "next refuses on a system that does not start through UEFI" run_helper next "$PLAIN"
check "the reason says where to choose instead" \
    grep -q '^mainstream-kernels: this computer does not start through UEFI.*choose the kernel in the boot menu$' <<<"$(reason_of next "$PLAIN")"
mkdir -p "$T_EFIVARS"
check "nothing is written by a refused next" test "$(calls '^chattr')" = 0

t_reset
t_install "$PLAIN" "$PLAIN-headers"
echo overlay >"$T_STATE/fstype"
expect_rc 3 "next started from a snapshot exits 3" run_helper next "$PLAIN"
check "the record is unchanged from a snapshot" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
echo btrfs >"$T_STATE/fstype"

# Another installed kernel as the remembered entry is a place in the menu like any other.
t_install linux-lts
write_entry_var "$T_VAR" "$MENU_PARENT/linux-lts"
check "next succeeds when the boot menu remembers another installed kernel" run_helper next "$PLAIN"
check "and replaces it" entry_var_is "$T_VAR" "$MENU_PARENT/$PLAIN"
expect_rc 2 "that other kernel is still not one this helper handles" run_helper next linux-lts

# A kernel without the NVIDIA module the other kernels have would start without graphics.
t_reset
t_install "$PLAIN" "$PLAIN-headers" "$PERF" "$PERF-headers"
mkdir -p "$T_MODULES/7.3.5-arch1-1/extramodules" "$T_MODULES/7.3.5-1-mainstream-performance/updates/dkms"
: >"$T_MODULES/7.3.5-arch1-1/extramodules/nvidia.ko.zst"
expect_rc 12 "next refuses a kernel with no NVIDIA module while another kernel has one" run_helper next "$PLAIN"
check "the record is unchanged" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
check "the reason says to stay on the current kernel" \
    grep -q "^mainstream-kernels: the graphics driver is not built for $PLAIN; keep using the kernel you are on$" <<<"$(reason_of next "$PLAIN")"
: >"$T_MODULES/7.3.5-1-mainstream-performance/updates/dkms/nvidia.ko.zst"
check "next succeeds for a kernel that has its NVIDIA module" run_helper next "$PERF"
rm "$T_MODULES/7.3.5-arch1-1/extramodules/nvidia.ko.zst" "$T_MODULES/7.3.5-1-mainstream-performance/updates/dkms/nvidia.ko.zst"
check "next succeeds when no kernel has an NVIDIA module" run_helper next "$PLAIN"

if [[ $EUID -ne 0 ]]; then
    t_reset
    t_install "$PLAIN" "$PLAIN-headers"
    chmod 444 "$T_VAR"
    expect_rc 1 "next exits 1 when the firmware does not take the write" run_helper next "$PLAIN"
    chmod 644 "$T_VAR"
fi

# 4.6 Nothing runs beside another change
t_reset
t_install "$PLAIN" "$PLAIN-headers"
: >"$T_ROOT/var/lib/pacman/db.lck"
for verb in install remove next; do
    expect_rc 10 "$verb exits 10 while the package database is locked" run_helper "$verb" "$PLAIN"
done
check "the reason says another package change is running" \
    grep -q '^mainstream-kernels: another package change is still running' <<<"$(reason_of install "$PERF")"
rm -f "$T_ROOT/var/lib/pacman/db.lck"
# A snapshot carries the lock of the transaction it was taken in.
echo overlay >"$T_STATE/fstype"
: >"$T_ROOT/var/lib/pacman/db.lck"
for verb in install remove next; do
    expect_rc 3 "$verb started from a snapshot that holds the package lock exits 3" run_helper "$verb" "$PLAIN"
done
rm -f "$T_ROOT/var/lib/pacman/db.lck"
echo btrfs >"$T_STATE/fstype"
for lock in mainstream-kernels.lock mainstream-system-security.lock mainstream-update.lock; do
    exec {held}>>"$T_ROOT/run/lock/$lock"
    flock -n "$held"
    for verb in install remove next; do
        expect_rc 10 "$verb exits 10 while $lock is held" run_helper "$verb" "$PLAIN"
    done
    exec {held}>&-
done
check "nothing is changed beside another change" test "$(calls '^pacman -S \|^pacman -R\|^chattr')" = 0
check "the kernel is still installed and the record unchanged" \
    test "$(grep -cxF "$PLAIN" "$T_STATE/installed")" = 1 -a "$(od -An -tx1 "$T_VAR")" = "$(write_entry_var /dev/stdout "$MENU_PARENT/linux" | od -An -tx1)"
check "the locks are free again afterwards" run_helper next "$PLAIN"
chmod 644 "$T_ROOT/run/lock/mainstream-kernels.lock" "$T_ROOT/run/lock/mainstream-system-security.lock"
run_helper next "$PLAIN" >/dev/null 2>&1 || true
assert_eq "$(stat -c %a "$T_ROOT/run/lock/mainstream-kernels.lock" "$T_ROOT/run/lock/mainstream-system-security.lock" | xargs)" \
    "600 600" "an account can't open the locks only root takes"

# 4.7 A symlink in place of a file the helper writes is refused and left alone
SYM_TARGET="$TMP_BASE/symlink-victim"
printf 'ORIGINAL_CONTENT\n' >"$SYM_TARGET"
: >"$T_ROOT/run/lock/mainstream-update.lock"
: >"$T_ROOT/run/lock/mainstream-system-security.lock"

refuses_symlink() {  # $1 = path under the test root; the rest is the helper call to try
    local path="$T_ROOT$1"
    shift
    mv "$path" "$path.real"
    ln -s "$SYM_TARGET" "$path"
    expect_rc 1 "a symlink at ${path#"$T_ROOT"} is refused" "$@"
    assert_eq "$(<"$SYM_TARGET")" "ORIGINAL_CONTENT" "the file behind ${path#"$T_ROOT"} is untouched"
    rm -f "$path"
    mv "$path.real" "$path"
}

refuses_symlink /var/log/mainstream/mainstream-kernels.log run_helper next linux
refuses_symlink /run/lock/mainstream-kernels.lock run_helper next linux
refuses_symlink /run/lock/mainstream-system-security.lock run_helper install "$PERF"
refuses_symlink /run/lock/mainstream-update.lock run_helper remove "$PLAIN"

# 4.8 Mainstream's kernels under the package names they had before
OLD_PLAIN=linux-mainstream
OLD_PERF=linux-mainstream-performance
t_reset
check "install takes the old name of a kernel" run_helper install "$OLD_PLAIN"
check "and installs the package the repositories offer today" \
    test "$(calls "^pacman -S --needed --noconfirm $PLAIN $PLAIN-headers\$")" = 1
check "under today's name" is_installed "$PLAIN"
t_reset
printf '%s\n' linux linux-headers "$OLD_PLAIN" "$OLD_PLAIN-headers" "$OLD_PERF" "$OLD_PERF-headers" >"$T_STATE/repo"
check "install of today's name works while the repositories carry the old one" run_helper install "$PERF"
check "and installs the package under the old name" \
    test "$(calls "^pacman -S --needed --noconfirm $OLD_PERF $OLD_PERF-headers\$")" = 1
check "which is then installed" is_installed "$OLD_PERF"
t_reset
printf '%s\n' linux linux-headers "$OLD_PLAIN" >"$T_STATE/repo"
expect_rc 11 "install exits 11 when only an old kernel without its headers is on offer" run_helper install "$PLAIN"

t_reset
t_install "$OLD_PLAIN" "$OLD_PLAIN-headers"
check "remove takes today's name of a kernel installed under its old one" run_helper remove "$PLAIN"
check "and removes the installed package with its headers" \
    test "$(calls "^pacman -Rns --noconfirm $OLD_PLAIN $OLD_PLAIN-headers\$")" = 1
refute "which is gone" is_installed "$OLD_PLAIN"
t_reset
t_install "$PLAIN" "$PLAIN-headers"
check "remove takes the old name of a kernel installed under today's" run_helper remove "$OLD_PLAIN"
check "and removes today's package" test "$(calls "^pacman -Rns --noconfirm $PLAIN $PLAIN-headers\$")" = 1
t_reset
t_install "$OLD_PLAIN" "$OLD_PLAIN-headers"
printf '7.3.5-arch1-1-mainstream\n' >"$T_STATE/release"
expect_rc 8 "remove refuses the running kernel by today's name" run_helper remove "$PLAIN"
expect_rc 8 "and by its old name" run_helper remove "$OLD_PLAIN"
rm -rf "$T_MODULES/7.3.5-arch1-1-mainstream"
printf '%s\n' "$OLD_PLAIN" >>"$T_STATE/installed"
expect_rc 8 "and once its module tree is gone, by its release" run_helper remove "$PLAIN"
check "the running kernel is never removed" no_package_change
t_reset
t_install "$OLD_PLAIN" "$OLD_PLAIN-headers"
write_entry_var "$T_VAR" "$MENU_PARENT/$OLD_PLAIN"
check "remove of a kernel the boot menu starts next under its old name" run_helper remove "$PLAIN"
check "points the menu at the standard kernel" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
printf '%s\n' '00:00.0 0600: 8086:3e30' '02:00.1 0880: 106b:1801 (rev 01)' >"$T_STATE/lspci"
t_reset
t_install "$OLD_PLAIN" "$OLD_PLAIN-headers" "$PERF" "$PERF-headers"
check "a T2 Mac may lose one Mainstream kernel while one under the old name stays" run_helper remove "$PERF"
t_reset
t_install "$OLD_PLAIN" "$OLD_PLAIN-headers"
expect_rc 8 "a T2 Mac keeps its last Mainstream kernel under the old name" run_helper remove "$PLAIN"
rm -f "$T_STATE/lspci"

t_reset
t_install "$OLD_PLAIN" "$OLD_PLAIN-headers"
check "next takes today's name of a kernel installed under its old one" run_helper next "$PLAIN"
check "and names the entry its package has" entry_var_is "$T_VAR" "$MENU_PARENT/$OLD_PLAIN"
check "next back to the standard kernel from an entry with the old name" run_helper next linux
check "is stored" entry_var_is "$T_VAR" "$MENU_PARENT/linux"
t_reset
t_install "$PERF" "$PERF-headers"
check "next takes the old name of a kernel installed under today's" run_helper next "$OLD_PERF"
check "and names today's entry" entry_var_is "$T_VAR" "$MENU_PARENT/$PERF"
expect_rc 9 "next refuses a kernel installed under neither name" run_helper next "$PLAIN"

# 4.9 The rename's migration after the package update
printf '%s\n' "$ESP_UUID" >"$T_ROOT/etc/machine-id"
T_CONF="$ESP_T/limine.conf"
OTHER_ID=ffffffffffffffffffffffffffffffff
migrate() {
    (
        export MAINSTREAM_KERNELS_TEST_ROOT="$T_ROOT" MAINSTREAM_KERNELS_TEST_BIN="$T_BIN"
        # shellcheck source=/dev/null
        source "$HELPER_SCRIPT"
        migrate_renamed_kernels
    )
}
# A system the ISO set up with the old packages, before the update. Its menu is the
# installer's: the system's entry carries no machine ID ($1 = id gives it one, the
# way limine-entry-tool writes it). Another Mainstream install and Windows share the
# partition, each with an entry named like the old kernel.
m_old_system() {
    t_reset
    rm -rf "${T_MODULES:?}"/*
    : >"$T_STATE/installed"
    t_install linux linux-headers "$OLD_PLAIN" "$OLD_PLAIN-headers"
    printf 'mainstream-image\n' >"$T_MODULES/7.3.5-arch1-1-mainstream/vmlinuz"
    printf '%s\n' 'TARGET_OS_NAME="Mainstream OS\\"' 'ESP_PATH="/boot/efi"' ENABLE_UKI=yes \
        'CUSTOM_UKI_NAME="mainstream"' "BOOT_ORDER=\"$OLD_PLAIN, *, *fallback, Snapshots\"" >"$T_ROOT/etc/default/limine"
    printf 'timeout: 5\nremember_last_entry: yes\ndefault_entry: Mainstream OS\\\\/%s\n\n/+Mainstream OS\\\\\n' "$OLD_PLAIN" >"$T_CONF"
    [[ ${1:-} == id ]] && printf '    comment: Mainstream OS machine-id=%s\n' "$ESP_UUID" >>"$T_CONF"
    printf '    //%s\n        protocol: efi\n        path: boot():/EFI/Linux/mainstream_%s.efi\n' \
        "$OLD_PLAIN" "$OLD_PLAIN" linux linux >>"$T_CONF"
    printf '    //Snapshots\n/+Mainstream OS\\\\\n    comment: machine-id=%s\n    //%s\n        path: boot():/EFI/Linux/other_%s.efi\n' \
        "$OTHER_ID" "$OLD_PLAIN" "$OLD_PLAIN" >>"$T_CONF"
    printf '/Windows\n    //%s\n        path: boot():/EFI/windows_%s.efi\n' "$OLD_PLAIN" "$OLD_PLAIN" >>"$T_CONF"
    : >"$ESP_T/EFI/Linux/mainstream_$OLD_PLAIN.efi"
    write_entry_var "$T_VAR" "$MENU_PARENT/$OLD_PLAIN"
    mkdir -p "$T_ROOT/etc/mkinitcpio.d" "$T_ROOT/boot" "${T_SBCTL_DB%/*}"
    rm -rf "$T_ROOT"/etc/mkinitcpio.d/* "$T_ROOT"/boot/vmlinuz-* "$T_ROOT"/boot/initramfs-* "$T_ROOT/boot/grub" \
        "$T_ROOT/var/lib/mainstream" "$T_ROOT/var/log/pacman.log" "$ESP_T/loader"
    printf "PRESETS=('default')\nALL_kver='/boot/vmlinuz-%s'\ndefault_config='/etc/mkinitcpio.conf'\ndefault_image='/boot/initramfs-%s.img'\n" \
        "$OLD_PLAIN" "$OLD_PLAIN" >"$T_ROOT/etc/mkinitcpio.d/$OLD_PLAIN.preset"
    printf 'old-image\n' >"$T_ROOT/boot/vmlinuz-$OLD_PLAIN"
    : >"$T_ROOT/boot/initramfs-$OLD_PLAIN.img"
    jq -n --arg old "$OLD_PLAIN" '[
            "/boot/efi/EFI/Linux/mainstream_" + $old + ".efi", "/boot/vmlinuz-" + $old,
            "/boot/efi/EFI/limine/limine_x64.efi", "/boot/efi/EFI/Linux/mainstream_" + $old + "-performance.efi"]
        | map({(.): {file: ., output_file: .}}) | add' >"$T_SBCTL_DB"
    : >"$T_STATE/owned"
    : >"$T_STATE/calls.log"
    echo 0 >"$T_STATE/entry_tool_rc"
}
# The update swapped the package for today's, which got its entry and image from the
# install hook. With a new release, as the renamed packages ship, the removal hooks
# took the old entry, image, preset and /boot copies away ($1 = hooks); with the same
# release they never ran and all of it is left.
m_swap_plain() {
    grep -vxF -e "$OLD_PLAIN" -e "$OLD_PLAIN-headers" "$T_STATE/installed" >"$T_STATE/installed.new"
    mv "$T_STATE/installed.new" "$T_STATE/installed"
    printf '%s\n' "$PLAIN" "$PLAIN-headers" >>"$T_STATE/installed"
    if [[ ${1:-} == hooks ]]; then
        rm -rf "$T_MODULES/7.3.5-arch1-1-mainstream"
        mkdir -p "$T_MODULES/7.3.5-arch1-3-mainstream"
        printf 'mainstream-image\n' >"$T_MODULES/7.3.5-arch1-3-mainstream/vmlinuz"
        printf '%s\n' "$PLAIN" >"$T_MODULES/7.3.5-arch1-3-mainstream/pkgbase"
        drop_first_entry "$OLD_PLAIN"
        rm -f "$ESP_T/EFI/Linux/mainstream_$OLD_PLAIN.efi" "$T_ROOT/boot/vmlinuz-$OLD_PLAIN" "$T_ROOT/boot/initramfs-$OLD_PLAIN.img"
        mv "$T_ROOT/etc/mkinitcpio.d/$OLD_PLAIN.preset" "$T_ROOT/etc/mkinitcpio.d/$OLD_PLAIN.preset.pacsave"
    else
        printf '%s\n' "$PLAIN" >"$T_MODULES/7.3.5-arch1-1-mainstream/pkgbase"
    fi
    # limine-entry-tool names it mainstream.efi: the kernel's name starts with the prefix.
    sed -i "s|^    //linux\$|    //$PLAIN\n        protocol: efi\n        path: boot():/EFI/Linux/$PLAIN.efi\n    //linux|" "$T_CONF"
    : >"$ESP_T/EFI/Linux/$PLAIN.efi"
}
limine_default_has() { grep -qxF -- "$1" "$T_ROOT/etc/default/limine"; }
drop_first_entry() {  # $1 = entry name: its first entry in the menu, as a hook or a failed build leaves it
    awk -v n="    //$1" '$0 == n && !done { skip = 1; done = 1; next }
        skip && /^ *\/\/|^\// { skip = 0 } !skip { print }' "$T_CONF" >"$T_CONF.new" && mv "$T_CONF.new" "$T_CONF"
}
sbctl_lists() { jq -e --arg f "$1" 'has($f)' "$T_SBCTL_DB" >/dev/null; }
settings_stay_old() {
    limine_default_has "BOOT_ORDER=\"$OLD_PLAIN, *, *fallback, Snapshots\"" \
        && grep -qxF "default_entry: Mainstream OS\\\\/$OLD_PLAIN" "$T_CONF" \
        && entry_var_is "$T_VAR" "$MENU_PARENT/$OLD_PLAIN"
}
settings_moved() {
    limine_default_has "BOOT_ORDER=\"$PLAIN, *, *fallback, Snapshots\"" \
        && grep -qxF "default_entry: Mainstream OS\\\\/$PLAIN" "$T_CONF" \
        && entry_var_is "$T_VAR" "$MENU_PARENT/$PLAIN"
}

m_old_system
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc|$out" "0|" "with the old package still installed nothing is migrated"
check "its BOOT_ORDER, default entry and boot record stay" settings_stay_old
check "its entry stays" grep -qxF "    //$OLD_PLAIN" "$T_CONF"
check "its preset stays" test -f "$T_ROOT/etc/mkinitcpio.d/$OLD_PLAIN.preset"
check "no tool is run" test "$(calls '^limine-entry-tool\|^sbctl remove\|^grub-mkconfig')" = 0

# The swap as the renamed packages ship it: a new release, cleaned up by the hooks.
m_swap_plain hooks
# Both packages at once, which their conflict should prevent: the old one still counts.
printf '%s\n' "$OLD_PLAIN" >>"$T_STATE/installed"
assert_eq "$(migrate)" "" "with the old package installed beside today's nothing is migrated"
grep -vxF "$OLD_PLAIN" "$T_STATE/installed" >"$T_STATE/installed.new"
mv "$T_STATE/installed.new" "$T_STATE/installed"
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc" "0" "after a swap the hooks cleaned up, the migration succeeds"
check "BOOT_ORDER, the default entry and the boot record name today's package" settings_moved
assert_eq "$(grep -c '' <<<"$out")" "4" "and those three and sbctl's list are all it changes"
refute "sbctl no longer lists the image the hooks removed" sbctl_lists "/boot/efi/EFI/Linux/mainstream_$OLD_PLAIN.efi"
check "no entry tool is needed" test "$(calls '^limine-entry-tool')" = 0
check "the preset the hook kept aside is left alone" test -f "$T_ROOT/etc/mkinitcpio.d/$OLD_PLAIN.preset.pacsave"
refute "and no preset is made" test -e "$T_ROOT/etc/mkinitcpio.d/$PLAIN.preset"
check "the other systems' entries stay" test "$(grep -c "//$OLD_PLAIN\$" "$T_CONF")" = 2
: >"$T_STATE/calls.log"
cp "$T_CONF" "$TMP_BASE/conf.after"
assert_eq "$(migrate)" "" "a second run finds nothing to migrate"
check "and changes nothing" cmp -s "$T_CONF" "$TMP_BASE/conf.after"

# The same release: the hooks never ran, so the old entry and files are left as well.
for shape in iso id; do
    m_old_system "$shape"
    m_swap_plain
    out=$(migrate) && rc=0 || rc=$?
    assert_eq "$rc" "0" "the migration succeeds after a swap the hooks missed ($shape menu)"
    check "BOOT_ORDER, the default entry and the boot record move ($shape menu)" settings_moved
    check "the old entries are removed by the boot tools ($shape menu)" \
        test "$(calls "^limine-entry-tool --remove-all $OLD_PLAIN $OLD_PLAIN-fallback --quiet\$")" = 1
    assert_eq "$(sed '/^\/Windows/,$d' "$T_CONF" | sed '/machine-id='"$OTHER_ID"'/,$d' | grep -c "//$OLD_PLAIN\$")" "0" \
        "this system's old entry is gone ($shape menu)"
    check "the other systems' entries stay ($shape menu)" test "$(grep -c "//$OLD_PLAIN\$" "$T_CONF")" = 2
    refute "the old boot image is gone ($shape menu)" test -e "$ESP_T/EFI/Linux/mainstream_$OLD_PLAIN.efi"
    check "today's boot image stays ($shape menu)" test -e "$ESP_T/EFI/Linux/$PLAIN.efi"
    refute "sbctl no longer lists the removed image ($shape menu)" sbctl_lists "/boot/efi/EFI/Linux/mainstream_$OLD_PLAIN.efi"
done
check "the preset has today's name" test -f "$T_ROOT/etc/mkinitcpio.d/$PLAIN.preset"
refute "and the old one is gone" test -e "$T_ROOT/etc/mkinitcpio.d/$OLD_PLAIN.preset"
assert_eq "$(cat "$T_ROOT/etc/mkinitcpio.d/$PLAIN.preset")" \
    "$(printf "PRESETS=('default')\nALL_kver='/boot/vmlinuz-%s'\ndefault_config='/etc/mkinitcpio.conf'\ndefault_image='/boot/initramfs-%s.img'" "$PLAIN" "$PLAIN")" \
    "the preset names today's kernel and image files"
assert_eq "$(cat "$T_ROOT/boot/vmlinuz-$PLAIN" 2>/dev/null)" "mainstream-image" \
    "the kernel the preset names is copied from the package"
refute "the old kernel copy in /boot is gone" test -e "$T_ROOT/boot/vmlinuz-$OLD_PLAIN"
refute "and its initramfs" test -e "$T_ROOT/boot/initramfs-$OLD_PLAIN.img"
assert_eq "$(jq -c 'keys' "$T_SBCTL_DB")" \
    '["/boot/efi/EFI/Linux/mainstream_linux-mainstream-performance.efi","/boot/efi/EFI/limine/limine_x64.efi"]' \
    "sbctl's database drops the old files that are gone, and no other"
check "each change is reported" test "$(grep -c '' <<<"$out")" -ge 6
check "the settings are moved before the old entries go" \
    test "$(grep -n 'boot record' <<<"$out" | cut -d: -f1)" -lt "$(grep -n 'Removed the boot menu entries' <<<"$out" | cut -d: -f1)"
refute "no work file is left" test -e "$T_ROOT/etc/default/limine.mainstream-kernels" -o \
    -e "$T_ROOT/etc/mkinitcpio.d/$PLAIN.preset.mainstream-kernels"
: >"$T_STATE/calls.log"
cp "$T_CONF" "$TMP_BASE/conf.after"
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc|$out" "0|" "a second run finds nothing to migrate"
check "and changes nothing" cmp -s "$T_CONF" "$TMP_BASE/conf.after"
check "and runs no tool" test "$(calls '^limine-entry-tool\|^sbctl remove')" = 0

# Half migrated: the plain kernel is swapped, the performance kernel is not yet.
m_old_system
t_install "$OLD_PERF" "$OLD_PERF-headers"
printf '%s\n' 'TARGET_OS_NAME="Mainstream OS\\"' 'ESP_PATH="/boot/efi"' \
    "BOOT_ORDER=\"$OLD_PERF,$OLD_PLAIN, *fallback\"" >"$T_ROOT/etc/default/limine"
write_entry_var "$T_VAR" "$MENU_PARENT/$OLD_PERF"
sed -i "0,/^    \/\/linux\$/s||    //$OLD_PERF\n        path: boot():/EFI/Linux/mainstream_$OLD_PERF.efi\n    //linux|" "$T_CONF"
m_swap_plain
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc" "0" "a half swapped system migrates"
check "only the swapped kernel's name changes in BOOT_ORDER" limine_default_has "BOOT_ORDER=\"$OLD_PERF,$PLAIN, *fallback\""
check "the record of the kernel not yet swapped stays" entry_var_is "$T_VAR" "$MENU_PARENT/$OLD_PERF"
check "its entry stays" grep -qxF "    //$OLD_PERF" "$T_CONF"
check "only the swapped kernel's entries are removed" \
    test "$(calls '^limine-entry-tool')" = 1 -a "$(calls "^limine-entry-tool --remove-all $OLD_PLAIN ")" = 1

# Half migrated the other way: an earlier run moved the settings, the old entry is left.
m_old_system
m_swap_plain
printf '%s\n' 'TARGET_OS_NAME="Mainstream OS\\"' 'ESP_PATH="/boot/efi"' "BOOT_ORDER=\"$PLAIN, *\"" >"$T_ROOT/etc/default/limine"
write_entry_var "$T_VAR" "$MENU_PARENT/$PLAIN-fallback"
rm -f "$T_ROOT/etc/mkinitcpio.d/$OLD_PLAIN.preset"
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc" "0" "a system with the old entry left migrates"
check "the entries are removed" test "$(calls '^limine-entry-tool')" = 1
refute "and nothing about BOOT_ORDER is said" grep -q BOOT_ORDER <<<"$out"

# The fallback entry's record follows too.
m_old_system
m_swap_plain hooks
write_entry_var "$T_VAR" "$MENU_PARENT/$OLD_PLAIN-fallback"
migrate >/dev/null
check "a record of the old fallback entry names today's fallback entry" entry_var_is "$T_VAR" "$MENU_PARENT/$PLAIN-fallback"
# Another system's record of an entry named like the old kernel stays.
m_old_system
m_swap_plain hooks
write_entry_var "$T_VAR" "Windows/$OLD_PLAIN"
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc" "0" "a system whose boot record names another system's entry migrates"
check "and leaves that record alone" entry_var_is "$T_VAR" "Windows/$OLD_PLAIN"
refute "and says nothing about it" grep -q "boot record" <<<"$out"

# Today's package has no entry yet: nothing moves, so no setting names a missing entry
# and the kernel keeps the entry it has.
for shape in iso id; do
    m_old_system "$shape"
    m_swap_plain
    drop_first_entry "$PLAIN"
    out=$(migrate) && rc=0 || rc=$?
    assert_eq "$rc|$out" "0|" "nothing is migrated before today's entry exists ($shape menu)"
    check "BOOT_ORDER, the default entry and the boot record stay ($shape menu)" settings_stay_old
    check "the old entry stays ($shape menu)" grep -qxF "    //$OLD_PLAIN" "$T_CONF"
    check "and the tool is not run ($shape menu)" test "$(calls '^limine-entry-tool')" = 0
    check "its boot image stays ($shape menu)" test -e "$ESP_T/EFI/Linux/mainstream_$OLD_PLAIN.efi"
    check "and sbctl keeps signing it ($shape menu)" sbctl_lists "/boot/efi/EFI/Linux/mainstream_$OLD_PLAIN.efi"
done
# An entry by today's name in another system's part does not count.
m_old_system id
m_swap_plain
drop_first_entry "$PLAIN"
sed -i "s|^    //$OLD_PLAIN\$|    //$PLAIN|2" "$T_CONF"
assert_eq "$(migrate)" "" "today's name in another system's part of the menu moves nothing"

# The Kernel page's own pacman runs the hook with PKEXEC_UID kept: it steps aside
# without failing, so pacman reports no failed hook, and nothing moves.
m_old_system
m_swap_plain
out=$(
    export MAINSTREAM_KERNELS_TEST_ROOT="$T_ROOT" MAINSTREAM_KERNELS_TEST_BIN="$T_BIN"
    # shellcheck source=/dev/null
    source "$HELPER_SCRIPT"
    export PKEXEC_UID=1000
    cmd_migrate
) && rc=0 || rc=$?
assert_eq "$rc|$out" "0|" "migrate under pkexec steps aside without failing"
refute "and moves nothing" settings_moved

# The entry tool fails: reported, and the files the menu still names stay.
m_old_system
m_swap_plain
echo 1 >"$T_STATE/entry_tool_rc"
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc" "1" "a failed entry removal is reported"
check "the boot image the old entry names stays" test -e "$ESP_T/EFI/Linux/mainstream_$OLD_PLAIN.efi"
check "the settings were still moved" settings_moved

# Leftovers no entry names: an image, a kernel directory, and a file a package owns.
m_old_system
m_swap_plain
drop_first_entry "$OLD_PLAIN"
mkdir -p "$ESP_T/$ESP_UUID/$OLD_PLAIN" "$ESP_T/$ESP_UUID/$OLD_PERF"
: >"$ESP_T/$ESP_UUID/$OLD_PLAIN/vmlinuz-$OLD_PLAIN"
: >"$ESP_T/$ESP_UUID/$OLD_PERF/vmlinuz-$OLD_PERF"
printf '%s\n' "/boot/initramfs-$OLD_PLAIN.img" >"$T_STATE/owned"
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc" "0" "leftover files are cleaned"
refute "an old image no entry names is removed" test -e "$ESP_T/EFI/Linux/mainstream_$OLD_PLAIN.efi"
refute "the old kernel directory is removed" test -e "$ESP_T/$ESP_UUID/$OLD_PLAIN"
check "a directory of a longer name stays" test -e "$ESP_T/$ESP_UUID/$OLD_PERF/vmlinuz-$OLD_PERF"
check "a file a package owns stays" test -e "$T_ROOT/boot/initramfs-$OLD_PLAIN.img"
rm -rf "${ESP_T:?}/$ESP_UUID"
# A prefix the old name starts with leaves the image under the old name alone.
m_old_system
m_swap_plain
drop_first_entry "$OLD_PLAIN"
sed -i 's/^CUSTOM_UKI_NAME=.*/CUSTOM_UKI_NAME="linux"/' "$T_ROOT/etc/default/limine"
: >"$ESP_T/EFI/Linux/$OLD_PLAIN.efi"
migrate >/dev/null
refute "an old image named as limine-entry-tool names it under that prefix is removed" test -e "$ESP_T/EFI/Linux/$OLD_PLAIN.efi"

# A preset for today's name already exists: the old one only goes.
m_old_system
m_swap_plain
printf 'kept\n' >"$T_ROOT/etc/mkinitcpio.d/$PLAIN.preset"
migrate >/dev/null
assert_eq "$(cat "$T_ROOT/etc/mkinitcpio.d/$PLAIN.preset")" "kept" "an existing preset for today's name is kept"
refute "and the old preset goes" test -e "$T_ROOT/etc/mkinitcpio.d/$OLD_PLAIN.preset"

# Other boot loaders. GRUB's menu is made again while it names the old kernel.
m_old_system
m_swap_plain hooks
rm -f "$T_CONF" "$T_ROOT/etc/default/limine"
mkdir -p "$T_ROOT/boot/grub"
printf 'linux /vmlinuz-%s\nlinux /vmlinuz-linux\n' "$OLD_PLAIN" >"$T_ROOT/boot/grub/grub.cfg"
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc" "0" "a GRUB system migrates"
check "grub-mkconfig writes the menu" test "$(calls "^grub-mkconfig -o $T_ROOT/boot/grub/grub.cfg\$")" = 1
check "which starts today's kernel" grep -qxF "linux /vmlinuz-$PLAIN" "$T_ROOT/boot/grub/grub.cfg"
check "and says so" grep -q 'Regenerated the GRUB menu' <<<"$out"
: >"$T_STATE/calls.log"
assert_eq "$(migrate)" "" "a second run leaves GRUB alone"
check "with no grub-mkconfig run" test "$(calls '^grub-mkconfig')" = 0
printf 'linux /vmlinuz-%s\n' "$OLD_PLAIN" >"$T_ROOT/boot/grub/grub.cfg"
mv "$T_BIN/grub-mkconfig" "$T_BIN/grub-mkconfig.aside"
out=$(migrate) && rc=0 || rc=$?
mv "$T_BIN/grub-mkconfig.aside" "$T_BIN/grub-mkconfig"
assert_eq "$rc" "1" "without grub-mkconfig the GRUB step is reported"
check "with the command to run" grep -qF 'run: sudo grub-mkconfig -o /boot/grub/grub.cfg' <<<"$out"
rm -rf "$T_ROOT/boot/grub"

# A systemd-boot entry is named for the person to change.
m_old_system
m_swap_plain hooks
rm -f "$T_CONF" "$T_ROOT/etc/default/limine"
mkdir -p "$ESP_T/loader/entries"
printf 'title Mainstream\nlinux /vmlinuz-%s\ninitrd /initramfs-%s.img\n' "$OLD_PLAIN" "$OLD_PLAIN" >"$ESP_T/loader/entries/mainstream.conf"
printf 'title Arch\nlinux /vmlinuz-linux\n' >"$ESP_T/loader/entries/arch.conf"
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc" "0" "a systemd-boot system migrates"
check "the entry that starts the old kernel is named" \
    grep -qF "The boot entry /boot/efi/loader/entries/mainstream.conf still starts $OLD_PLAIN; point it at vmlinuz-$PLAIN and initramfs-$PLAIN.img" <<<"$out"
refute "and no other entry" grep -q 'arch.conf' <<<"$out"
rm -rf "$ESP_T/loader"

# Any other boot loader: named once, where pacman removed the old package here.
m_old_system
m_swap_plain hooks
rm -f "$T_CONF" "$T_ROOT/etc/default/limine" "$T_VAR"
echo '{}' >"$T_SBCTL_DB"
assert_eq "$(migrate)" "" "with no sign of the old package, another loader is not asked about"
mkdir -p "$T_ROOT/var/log"
printf '[2026-11-26T10:00:00-0600] [ALPM] removed %s (7.3.6.arch1-2)\n' "$OLD_PLAIN" >"$T_ROOT/var/log/pacman.log"
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc" "0" "another loader's system migrates"
check "the person is told what to point at today's kernel" grep -qF "starts /boot/vmlinuz-$OLD_PLAIN, point it at /boot/vmlinuz-$PLAIN" <<<"$out"
assert_eq "$(migrate)" "" "and told once"

# Nothing ever named the old packages.
t_reset
t_install "$PLAIN" "$PLAIN-headers"
printf '%s\n' 'TARGET_OS_NAME="Mainstream OS\\"' 'ESP_PATH="/boot/efi"' "BOOT_ORDER=\"$PLAIN, *\"" >"$T_ROOT/etc/default/limine"
printf '/+Mainstream OS\\\\\n    //%s\n' "$PLAIN" >"$T_CONF"
rm -rf "$T_ROOT"/etc/mkinitcpio.d/* "$T_ROOT"/boot/vmlinuz-* "$T_ROOT"/boot/initramfs-* "$T_ROOT/var/log/pacman.log"
echo '{}' >"$T_SBCTL_DB"
: >"$T_STATE/calls.log"
out=$(migrate) && rc=0 || rc=$?
assert_eq "$rc|$out" "0|" "a system that never had the old packages has nothing to migrate"
check "and nothing is run" test "$(calls '^limine-entry-tool\|^sbctl remove\|^limine-enroll\|^grub-mkconfig')" = 0

# 4.10 The migrate verb, as mainstream-system's pacman hook runs it
HOOK_FILE="$SCRIPT_DIR/95-mainstream-kernel-names.hook"
check "the hook ships with the package" \
    grep -q 'install -Dm644 "$srcdir/95-mainstream-kernel-names.hook" "$pkgdir/usr/share/libalpm/hooks/95-mainstream-kernel-names.hook"' "$PKGBUILD_FILE"
check "it runs after the transaction" grep -qxF 'When = PostTransaction' "$HOOK_FILE"
check "and runs the migrate verb" grep -qxF 'Exec = /usr/lib/mainstream/mainstream-kernels migrate' "$HOOK_FILE"
for target in mainstream mainstream-performance mainstream-performance-eac mainstream-system; do
    check "it is triggered by $target" grep -qxF "Target = $target" "$HOOK_FILE"
done
check "it sorts after the boot tools' hooks and before sbctl's" \
    test "$(printf '%s\n' 90-mkinitcpio-install.hook 90-limine-mkinitcpio-remove-post.hook 91-mainstream-repair-fred.hook \
        95-mainstream-kernel-names.hook zz-sbctl.hook | LC_ALL=C sort | sed -n 4p)" = 95-mainstream-kernel-names.hook

m_old_system
m_swap_plain
: >"$T_ROOT/var/lib/pacman/db.lck"
out=$(run_helper migrate) && rc=0 || rc=$?
assert_eq "$rc" "0" "migrate runs inside a package transaction"
check "it moves the settings" settings_moved
check "it prints what changed" grep -q 'BOOT_ORDER names mainstream' <<<"$out"
check "and writes the moved kernel's entry again for the new order" \
    test "$(calls "^limine-mkinitcpio $PLAIN\$")" = 1
: >"$T_STATE/calls.log"
out=$(run_helper migrate) && rc=0 || rc=$?
assert_eq "$rc|$out" "0|" "migrate is quiet when nothing is left to move"
check "and builds nothing" test "$(calls '^limine-mkinitcpio')" = 0
m_old_system
m_swap_plain
exec {T_UPDATE_FD}>>"$T_ROOT/run/lock/mainstream-update.lock"
flock -n "$T_UPDATE_FD"
out=$(run_helper migrate) && rc=0 || rc=$?
exec {T_UPDATE_FD}>&-
assert_eq "$rc|$out" "0|" "while a Mainstream update runs, migrate leaves the step to it"
check "and changes nothing" settings_stay_old
echo 1 >"$T_STATE/entry_tool_rc"
out=$(run_helper migrate) && rc=0 || rc=$?
assert_eq "$rc" "0" "a failed step never fails the transaction"
check "and is reported" grep -q 'some boot settings still name an old kernel package' <<<"$out"
rm -f "$T_ROOT/var/lib/pacman/db.lck" "$T_CONF"
expect_rc 2 "migrate takes no kernel" run_helper migrate "$PLAIN"

printf '\n=== 5. Standard kernel leftovers ===\n'

in_helper() {  # runs one of the helper's functions against the test root
    (
        export MAINSTREAM_KERNELS_TEST_ROOT="$T_ROOT" MAINSTREAM_KERNELS_TEST_BIN="$T_BIN"
        # shellcheck source=/dev/null
        source "$HELPER_SCRIPT"
        "$@"
    )
}
stock() { in_helper drop_stock_kernel_leftovers; }
# A Default install from before 2026-11-22 whose standard kernel left: the installer's
# placeholder entry stays above Mainstream's own. Another Mainstream install and Windows
# share the partition, each with an entry named linux. $1 = id gives this system's
# block a machine ID, $2 = the default_entry line.
s_system() {
    t_mainstream_only
    printf '%s\n' 'TARGET_OS_NAME="Mainstream OS\\"' 'ESP_PATH="/boot/efi"' ENABLE_UKI=yes \
        'CUSTOM_UKI_NAME="mainstream"' 'BOOT_ORDER="mainstream, *, *fallback, Snapshots"' \
        'ENABLE_ENROLL_LIMINE_CONFIG=yes' >"$T_ROOT/etc/default/limine"
    printf 'timeout: 5\nremember_last_entry: yes\n%s\n\n/+Mainstream OS\\\\\n' "${2:-default_entry: 2}" >"$T_CONF"
    [[ ${1:-} == id ]] && printf '    comment: Mainstream OS machine-id=%s\n' "$ESP_UUID" >>"$T_CONF"
    cat >>"$T_CONF" <<CONF_END
    //linux
        protocol: linux
        kernel_path: boot():///vmlinuz-linux
        cmdline: root=PARTUUID=x rw
        module_path: boot():///initramfs-linux.img
    //mainstream
        comment: kernel-id=mainstream
        protocol: efi
        path: boot():/EFI/Linux/mainstream_mainstream.efi
    //Snapshots
        ///1 │ 2026-11-01
            ////linux
                protocol: efi
                path: boot():/$ESP_UUID/limine_history/mainstream_linux.efi
/+Mainstream OS\\\\
    comment: machine-id=$OTHER_ID
    //linux
        path: boot():/EFI/Linux/other_linux.efi
/Windows
    //linux
        path: boot():/EFI/windows_linux.efi
CONF_END
    mkdir -p "$T_ROOT/boot" "${T_SBCTL_DB%/*}"
    rm -f "$T_ROOT"/boot/vmlinuz-* "$T_ROOT"/boot/initramfs-*
    printf 'old-image\n' >"$T_ROOT/boot/vmlinuz-linux"
    : >"$T_ROOT/boot/initramfs-linux.img"
    : >"$T_ROOT/boot/initramfs-linux-fallback.img"
    : >"$ESP_T/EFI/Linux/other_linux.efi"
    jq -n '["/boot/vmlinuz-linux", "/boot/efi/EFI/Linux/mainstream_mainstream.efi", "/boot/efi/EFI/limine/limine_x64.efi"]
        | map({(.): {file: ., output_file: .}}) | add' >"$T_SBCTL_DB"
    : >"$T_STATE/owned"
    : >"$T_STATE/calls.log"
    echo 0 >"$T_STATE/entry_tool_rc"
}
own_linux_entries() { sed '/machine-id='"$OTHER_ID"'/,$d' "$T_CONF" | grep -c '^    //linux\(-fallback\)\?$'; }

s_system
out=$(stock) && rc=0 || rc=$?
assert_eq "$rc" "0" "the standard kernel's leftovers are removed"
assert_eq "$(own_linux_entries)" "0" "this system's placeholder entry is gone"
check "Mainstream's entry stays" grep -qxF '    //mainstream' "$T_CONF"
check "the snapshot's entry for the old kernel stays" grep -qxF '            ////linux' "$T_CONF"
check "the other system's entry stays" test "$(grep -c '^    //linux$' "$T_CONF")" = 2
check "its image stays" test -e "$ESP_T/EFI/Linux/other_linux.efi"
check "the numbered default entry is left alone" grep -qxF 'default_entry: 2' "$T_CONF"
check "the entries are removed by the boot tools, which keep the files" test "$(calls '^limine-entry-tool --remove-all linux linux-fallback --keep-files --quiet$')" = 1
refute "the kernel copy in /boot is gone" test -e "$T_ROOT/boot/vmlinuz-linux"
refute "and its images" test -e "$T_ROOT/boot/initramfs-linux.img" -o -e "$T_ROOT/boot/initramfs-linux-fallback.img"
refute "sbctl no longer lists the kernel copy" sbctl_lists /boot/vmlinuz-linux
check "but keeps the rest" sbctl_lists /boot/efi/EFI/Linux/mainstream_mainstream.efi
check "it says what it removed" grep -qx 'Removed the boot menu entries of linux' <<<"$out"
: >"$T_STATE/calls.log"
cp "$T_CONF" "$TMP_BASE/conf.after"
out=$(stock) && rc=0 || rc=$?
assert_eq "$rc|$out" "0|" "a second run finds nothing to remove"
check "and runs no tool" test "$(calls '^limine-entry-tool\|^sbctl remove\|^limine-enroll-config')" = 0
check "and changes nothing" cmp -s "$T_CONF" "$TMP_BASE/conf.after"

s_system id
stock >/dev/null
assert_eq "$(own_linux_entries)" "0" "a block with this machine's ID loses the entry too"
check "the other system's entry stays there as well" test "$(grep -c '^    //linux$' "$T_CONF")" = 2

s_system "" 'default_entry: Mainstream OS\\/linux'
out=$(stock) && rc=0 || rc=$?
assert_eq "$rc" "0" "a menu whose default names the old entry is cleaned"
check "its default names the kernel the menu falls back to" grep -qxF 'default_entry: Mainstream OS\\/mainstream' "$T_CONF"
check "which is said first" test "$(head -n1 <<<"$out")" = "The boot menu's default entry names mainstream instead of linux"
check "and its checksum is enrolled again" test "$(calls '^limine-enroll-config')" -ge 1

s_system
sed -i 's|^    //linux$|    //linux-fallback|' "$T_CONF"
stock >/dev/null
assert_eq "$(own_linux_entries)" "0" "a fallback entry alone is removed too"

s_system
t_install linux linux-headers
cp "$T_CONF" "$TMP_BASE/conf.before"
assert_eq "$(stock)" "" "with the standard kernel installed nothing is removed"
check "the menu is unchanged" cmp -s "$T_CONF" "$TMP_BASE/conf.before"
check "and no tool runs" test "$(calls '^limine-entry-tool')" = 0

s_system
t_tree linux
assert_eq "$(stock)" "" "a standard kernel module tree left behind counts as installed"
check "and keeps its entry" test "$(own_linux_entries)" = 1

s_system
printf '7.3.5-arch1-1\n' >"$T_STATE/release"
assert_eq "$(stock)" "" "while the standard kernel runs nothing is removed"
check "its entry stays" test "$(own_linux_entries)" = 1

s_system
sed -i 's|^    //mainstream$|    //mainstream-old|' "$T_CONF"
out=$(stock) && rc=0 || rc=$?
assert_eq "$rc|$out" "0|" "without an entry for the kernel the menu falls back to nothing is removed"
check "the old entry stays" test "$(own_linux_entries)" = 1
check "and no tool runs" test "$(calls '^limine-entry-tool')" = 0

s_system
printf '/boot/vmlinuz-linux\n' >"$T_STATE/owned"
stock >/dev/null
check "a kernel copy a package owns stays" test -e "$T_ROOT/boot/vmlinuz-linux"

s_system
echo 1 >"$T_STATE/entry_tool_rc"
out=$(stock) && rc=0 || rc=$?
assert_eq "$rc" "1" "a failed entry tool is reported"
check "the entry stays" test "$(own_linux_entries)" = 1
check "and the boot files stay with it" test -e "$T_ROOT/boot/vmlinuz-linux"

# The boot tools' wrapper exits with a failed post hook's status after the entries go.
s_system
mv "$T_BIN/limine-entry-tool" "$TMP_BASE/entry-tool.real"
printf '#!/usr/bin/env bash\n"%s" "$@"\nexit 1\n' "$TMP_BASE/entry-tool.real" >"$T_BIN/limine-entry-tool"
chmod +x "$T_BIN/limine-entry-tool"
: >"$T_LOG"
out=$(stock) && rc=0 || rc=$?
mv -f "$TMP_BASE/entry-tool.real" "$T_BIN/limine-entry-tool"
assert_eq "$rc" "0" "an entry tool that fails after removing the entries counts as done"
check "the entry is gone" test "$(own_linux_entries)" = 0
check "and the failure is logged" grep -q 'stock: limine-entry-tool reported a failure' "$T_LOG"
refute "without saying the entry stays" grep -q 'stock: the boot menu still has an entry' "$T_LOG"
refute "and the boot files go as well" test -e "$T_ROOT/boot/vmlinuz-linux"

s_system "" 'default_entry: Mainstream OS\\/linux'
mv "$T_BIN/limine-entry-tool" "$TMP_BASE/entry-tool.real"
cp "$T_CONF" "$TMP_BASE/conf.before"
out=$(stock) && rc=0 || rc=$?
mv -f "$TMP_BASE/entry-tool.real" "$T_BIN/limine-entry-tool"
assert_eq "$rc|$out" "0|" "without the boot tools' entry tool nothing is removed"
check "not even the default entry is moved" cmp -s "$T_CONF" "$TMP_BASE/conf.before"

# The default moved, but enrolling the menu's checksum failed: the entry tool's hooks
# enroll it again.
s_system "" 'default_entry: Mainstream OS\\/linux'
mv "$T_BIN/limine-enroll-config" "$TMP_BASE/enroll.real"
printf '#!/usr/bin/env bash\necho "limine-enroll-config $*" >>"%s"\nexit 1\n' "$T_STATE/calls.log" >"$T_BIN/limine-enroll-config"
chmod +x "$T_BIN/limine-enroll-config"
out=$(stock) && rc=0 || rc=$?
mv -f "$TMP_BASE/enroll.real" "$T_BIN/limine-enroll-config"
check "a failed enrollment after the default moved still says so" \
    test "$(head -n1 <<<"$out")" = "The boot menu's default entry names mainstream instead of linux"
check "and the entry tool still runs" test "$(calls '^limine-entry-tool --remove-all linux ')" = 1
assert_eq "$(own_linux_entries)" "0" "so the entry is gone"

# The boot tools may not match the placeholder, which carries no kernel-id.
s_system
mv "$T_BIN/limine-entry-tool" "$TMP_BASE/entry-tool.real"
printf '#!/usr/bin/env bash\necho "limine-entry-tool $*" >>"%s"\nexit 0\n' "$T_STATE/calls.log" >"$T_BIN/limine-entry-tool"
chmod +x "$T_BIN/limine-entry-tool"
out=$(stock) && rc=0 || rc=$?
mv -f "$TMP_BASE/entry-tool.real" "$T_BIN/limine-entry-tool"
assert_eq "$rc|$out" "1|" "an entry the boot tools leave is reported"
check "and the boot files stay" test -e "$T_ROOT/boot/vmlinuz-linux"

s_system
printf 'linux\n' >>"$T_STATE/installed"
assert_eq "$(stock)" "" "a standard kernel pacman lists counts as installed without its module tree"
check "and keeps its entry" test "$(own_linux_entries)" = 1

s_system
awk '/^    \/\/linux$/ { skip = 1; next } skip && /^    \/\// { skip = 0 } !skip' "$T_CONF" >"$T_CONF.new" && mv "$T_CONF.new" "$T_CONF"
assert_eq "$(stock)" "" "without an entry of its own nothing is removed"
check "not even the kernel copy in /boot" test -e "$T_ROOT/boot/vmlinuz-linux"

s_system
truncate -s 1M "$ESP_T/EFI/Linux/mainstream_linux.efi"
stock >/dev/null
refute "this install's image of the old kernel is removed" test -e "$ESP_T/EFI/Linux/mainstream_linux.efi"
s_system
truncate -s 1M "$ESP_T/EFI/Linux/mainstream_linux.efi"
sed -i 's|other_linux.efi|mainstream_linux.efi|' "$T_CONF"
mv "$T_BIN/limine-entry-tool" "$TMP_BASE/entry-tool.real"
printf '#!/usr/bin/env bash\necho "limine-entry-tool $*" >>"%s"\nawk '"'"'/^\\/\\+Mainstream OS/ { n++ } n == 1 && /^    \\/\\/linux$/ { skip = 1; next } skip && /^ *\\/\\/|^\\// { skip = 0 } !skip'"'"' "%s" >"%s.new" && mv "%s.new" "%s"\n' \
    "$T_STATE/calls.log" "$T_CONF" "$T_CONF" "$T_CONF" "$T_CONF" >"$T_BIN/limine-entry-tool"
chmod +x "$T_BIN/limine-entry-tool"
stock >/dev/null
mv -f "$TMP_BASE/entry-tool.real" "$T_BIN/limine-entry-tool"
assert_eq "$(own_linux_entries)" "0" "with another system naming the same image, the entry still goes"
check "but the image another system's entry names stays" test -e "$ESP_T/EFI/Linux/mainstream_linux.efi"

# An EFI partition mounted at /boot may hold another system's vmlinuz-linux.
s_system
sed -i 's|^ESP_PATH=.*|ESP_PATH="/boot"|' "$T_ROOT/etc/default/limine"
mkdir -p "$T_ROOT/boot"
printf 'timeout: 5\n' >"$T_ROOT/boot/limine.conf"
in_helper remove_old_boot_files linux own-only >/dev/null
check "a /boot copy on an EFI partition at /boot stays" test -e "$T_ROOT/boot/vmlinuz-linux"
sed -i 's|^ESP_PATH=.*|ESP_PATH="/boot/"|' "$T_ROOT/etc/default/limine"
in_helper remove_old_boot_files linux own-only >/dev/null
check "also when the setting ends in a slash" test -e "$T_ROOT/boot/vmlinuz-linux"
in_helper remove_old_boot_files linux >/dev/null
refute "while the rename step still removes it there" test -e "$T_ROOT/boot/vmlinuz-linux"
rm -f "$T_ROOT/boot/limine.conf"

s_system
printf '/@/.snapshots/5/snapshot\n' >"$T_STATE/subvol"
assert_eq "$(stock)" "" "started from a snapshot nothing is removed"
check "the entry stays" test "$(own_linux_entries)" = 1
printf '/@\n' >"$T_STATE/subvol"
printf 'overlay\n' >"$T_STATE/fstype"
assert_eq "$(stock)" "" "nor on a snapshot's overlay"
printf 'btrfs\n' >"$T_STATE/fstype"

printf '\nAll %d tests passed.\n' "$PASS_COUNT"
