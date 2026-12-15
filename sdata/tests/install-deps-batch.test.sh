#!/usr/bin/env bash
# install-deps-batch.test.sh: which meta-packages install-deps.sh takes from [mainstream] in one
# transaction and which it builds from the checkout, with a stand-in pacman.
# Run: bash sdata/tests/install-deps-batch.test.sh   (exit 0 = all green)
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
FAILS=0; CASES=0
chk() { CASES=$((CASES + 1)); if [[ "$2" != "$3" ]]; then echo "  FAIL [$1]: got '$2' want '$3'"; FAILS=$((FAILS + 1)); fi; }

# The meta-package list and the install loop, without the system update and repository setup above them.
sed -n '/^# Install core dependencies from the meta-packages/,/^## plasma-browser-integration/p' \
  "$ROOT/sdata/dist-arch/install-deps.sh" > "$WORK/loop.sh"

# What the checkout's recipes are at, as `pacman -Sl mainstream` prints it.
for d in "$ROOT"/sdata/dist-arch/mainstream-*/; do
  [[ -f "$d/PKGBUILD" ]] || continue
  ( cd "$d" && unset epoch pkgver pkgrel; source ./PKGBUILD >/dev/null 2>&1
    printf 'mainstream %s %s\n' "$(basename "$d")" "${epoch:+$epoch:}$pkgver-$pkgrel" )
done > "$WORK/repo.equal"

# $1 = repo listing, $2 = rc of the batch transaction, $3 = ask. Prints the calls in order.
run() {
  ( cd "$ROOT"
    REPO_LIST=$1 BATCH_RC=$2 ask=$3 KDE_IGNORE_ARG=kate STY_YELLOW="" STY_RST=""
    pacman() {
      case $1 in
        -Sl) cat "$REPO_LIST" ;;
        -S) shift; echo "batch $*"; return "$BATCH_RC" ;;
      esac
    }
    sudo() { "$@"; }
    v() { "$@"; }
    showfun() { :; }
    remove-previous-package-name() { echo "rename $(basename "$1")"; }
    install-local-pkgbuild() { echo "local $(basename "$1")"; }
    install-prebuilt() { echo "prebuilt $(basename "$1")"; }
    install-mainstream-extras-optdepends() { echo "apps $(basename "$1") $2"; }
    set -e; source "$WORK/loop.sh"; echo reached ) 2>&1
}
batch_of() { grep '^batch ' <<<"$1" | sed 's|mainstream/||g'; }
singles() { grep -E '^(local|prebuilt) ' <<<"$1" | tr '\n' ',' ; }

out=$(run "$WORK/repo.equal" 0 false)
batch=$(batch_of "$out")
chk "runs to the end under errexit, as in setup" "$(tail -1 <<<"$out")" reached
chk "batch has no --ask or --needed" "$(grep -cE -- '--ask|--needed' <<<"$batch")" 0
chk "batch skips Quickshell and MicroTeX" "$(grep -cE 'quickshell|microtex' <<<"$batch")" 0
chk "batch has the 17 other recipes" "$(wc -w <<<"${batch#batch --noconfirm --ignore kate}")" 17
chk "only the compiled ones go one by one" "$(singles "$out")" "prebuilt mainstream-microtex-git,prebuilt mainstream-quickshell-git,"
chk "default apps once, after the batch" "$(grep -n '^apps ' <<<"$out" | cut -d: -f2-)" "apps mainstream-extras --needed --noconfirm"
chk "old names leave before the batch" \
  "$(awk '/^rename /{r=NR} /^batch /{b=NR} END{print (r < b)}' <<<"$out")" 1
chk "every batched recipe had its old name checked" "$(grep -c '^rename ' <<<"$out")" 17

# The checkout is ahead of the repository: built from the checkout, as is what depends on it.
sed 's/^mainstream mainstream-system .*/mainstream mainstream-system 1.0-1/' "$WORK/repo.equal" > "$WORK/repo.system"
out=$(run "$WORK/repo.system" 0 false)
batch=$(batch_of "$out")
chk "older repo build stays out" "$(grep -c 'mainstream-system' <<<"$batch")" 0
chk "its dependent stays out" "$(grep -c 'mainstream-extras' <<<"$batch")" 0
chk "both built in the old order" "$(singles "$out")" \
  "prebuilt mainstream-microtex-git,prebuilt mainstream-quickshell-git,local mainstream-system,local mainstream-extras,"
chk "no separate default apps step" "$(grep -c '^apps ' <<<"$out")" 0

# A repository rebuild (pkgrel 19.1 beside 19) is not the checkout's recipe either.
sed -E 's/^(mainstream mainstream-portal [^ ]*)$/\1.1/' "$WORK/repo.equal" > "$WORK/repo.rebuild"
out=$(run "$WORK/repo.rebuild" 0 false)
chk "repo-only rebuild built from the checkout" "$(grep -c '^local mainstream-portal$' <<<"$out")" 1

sed 's/^mainstream mainstream-assistance .*/mainstream mainstream-assistance 1-1/' "$WORK/repo.equal" > "$WORK/repo.assist"
out=$(run "$WORK/repo.assist" 0 false)
chk "widgets follow assistance" "$(singles "$out" | grep -o 'local mainstream-[a-z]*' | tr '\n' ' ')" \
  "local mainstream-assistance local mainstream-widgets "

grep -v ' mainstream-gaming ' "$WORK/repo.equal" > "$WORK/repo.missing"
out=$(run "$WORK/repo.missing" 0 false)
chk "missing from the repository" "$(grep -c '^local mainstream-gaming$' <<<"$out")" 1

# A failed batch (a conflict, say) changes nothing: every recipe goes the old way, in order.
out=$(run "$WORK/repo.equal" 1 false)
chk "failed batch falls back" "$(grep -cE '^(local|prebuilt) ' <<<"$out")" 19
chk "fallback keeps the order" "$(grep -E '^(local|prebuilt) ' <<<"$out" | head -3 | tr '\n' ',')" \
  "local mainstream-assistance,local mainstream-audio,local mainstream-backlight,"
chk "fallback says so" "$(grep -c 'one at a time instead' <<<"$out")" 1
chk "no default apps step after a failed batch" "$(grep -c '^apps ' <<<"$out")" 0

# Interactive runs confirm each package, so nothing is batched.
out=$(run "$WORK/repo.equal" 0 true)
chk "ask: no batch" "$(grep -c '^batch ' <<<"$out")" 0
chk "ask: every recipe one by one" "$(grep -cE '^(local|prebuilt) ' <<<"$out")" 19

# No repository at all.
: > "$WORK/repo.none"
out=$(run "$WORK/repo.none" 0 false)
chk "no repository: no batch" "$(grep -c '^batch ' <<<"$out")" 0

echo "install-deps-batch: $((CASES - FAILS))/$CASES passed"
(( FAILS == 0 ))
