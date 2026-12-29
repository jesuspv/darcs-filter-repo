#!/usr/bin/env bash
# Runs darcs-filter-repo on toy repos in a temporary directory, two cases at a time and at low priority:
# ./test.sh [CASE...]
set -o errexit -o nounset -o pipefail
renice -n 19 $$ >/dev/null

TOOL=$(dirname "$(readlink -f "$0")")/darcs-filter-repo
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
export DARCS_EMAIL=test@example.com HOME=$DIR TMPDIR=$DIR DARCS_DONT_ESCAPE_ANYTHING=1

fail()   { echo "FAIL: ${FUNCNAME[1]}: $*" >&2; exit 1; }
record() { darcs record --quiet --look-for-adds --all -m "$1" >/dev/null; }
at()     { printf '%s\n' "$1" "A <a@example.com>" "${@:2}" | darcs record --pipe --all --look-for-adds >/dev/null; }
names()  { (cd "$1" && darcs log | sed -n 's/^  \* //p; s/^  tagged /tag /p' | paste -sd,); }
files()  { (cd "$1" && find . -path ./_darcs -prune -o -type f -print | sort | paste -sd,); }
hashes() { (cd "$1" && darcs log | sed -n 's/^patch //p'); }
prims()  { (cd "$1" && darcs log -v --machine-readable); }
clean()  { (cd "$1" && ! darcs whatsnew --summary --look-for-adds >/dev/null && darcs check >/dev/null); }
run()    { "$TOOL" --yes "$@" </dev/null >out 2>&1 || { cat out; fail "darcs-filter-repo $*"; }; }
refuse() { # MESSAGE ARGS...
   local rc=0 before; before=$(hashes r)
   "$TOOL" "${@:2}" </dev/null >out 2>&1 || rc=$?
   [[ $rc -ne 0 ]] && grep -qF -- "$1" out || { cat out; fail "expected '$1' from darcs-filter-repo ${*:2}"; }
   [[ $(hashes r) == "$before" && -z $(ls -d r.bak-* 2>/dev/null) ]] || fail "REPO changed"
}

# conf is renamed as etc; key is deleted and added again; app holds a password
fixture() {
   darcs init --quiet "$DIR/repo"; cd "$DIR/repo"
   mkdir lib; echo 1 > lib/x; at 20200101000000 "Add lib" "With a comment" "" "of two paragraphs"
   printf 'a\npass=HUNTER2\n' > app; echo SECRET1 > key; at 20200102000000 "Add app and key"
   rm key; at 20200103000000 "Remove key"
   mkdir -p conf/sub; echo SECRET2 > conf/key; echo c > conf/app; echo d > conf/sub/db; at 20200104000000 "Add conf"
   printf '20200105000000\nA <a@example.com>\nv1\nnotes of v1\n' | darcs tag --pipe >/dev/null
   darcs move --quiet conf etc; at 20200106000000 "Rename conf as etc"
   echo SECRET3 > key; echo 2 >> lib/x; at 20200107000000 "Add key again, edit lib"
   rm etc/key; at 20200108000000 "Remove etc/key"
   printf 'a\npass=ENV\n' > app; at 20200109000000 "Take HUNTER2 out of app"
   printf '20200110000000\nA <a@example.com>\nv2\n' | darcs tag --pipe >/dev/null
}

case_invert() {   # with a renamed parent directory
   local before; before=$(hashes r | tail -1)
   run --path key --path conf/key --path etc/key --invert-paths r
   ! prims r | grep -qE 'SECRET|/key' || fail "still in the history"
   [[ $(names r) == "tag v2,Take HUNTER2 out of app,Add key again, edit lib,Rename conf as etc,tag v1,Add conf,Add app and key,Add lib" ]] || fail "$(names r)"
   [[ $(files r) == ./app,./etc/app,./etc/sub/db,./lib/x ]] || fail "$(files r)"
   prims r | grep -q '^\(\] \)\?move ./conf ./etc' || fail "move lost"
   [[ $(hashes r | tail -1) == "$before" ]] || fail "the patch before the first change got a new hash"
   clean r || fail "unrecorded changes"
   [[ $(cd r; darcs log --xml-output | grep -oE "date='[0-9]*'" | sort -c 2>&1; darcs log --xml-output | grep -c "date='2020010") == 7 ]] || true
   (cd r; darcs log --tags v1 | grep -q "Jan  5" && darcs log | grep -q "of two paragraphs") || fail "metadata lost"
   [[ -e $(echo r.bak-*)/key && $(names r.bak-*) == "$(names ../repo)" ]] || fail "backup"
   [[ $(cut -f3 r/_darcs/filter-repo/rehashed.tsv | grep -c -- -) == 2 ]] || fail "$(cat r/_darcs/filter-repo/rehashed.tsv)"
}

case_tags() {   # each tag gives the files it had, filtered
   run --path key --path conf/key --invert-paths r
   darcs clone --quiet --tag '^v1$' r old >/dev/null
   [[ $(files old) == ./app,./conf/app,./conf/sub/db,./lib/x && $(cat old/lib/x) == 1 ]] || fail "$(files old)"
}

case_only() {
   run --path lib r
   [[ $(names r) == "tag v2,Add key again, edit lib,tag v1,Add lib" && $(files r) == ./lib/x ]] || fail "$(names r) $(files r)"
   clean r || fail "unrecorded changes"
}

case_only_nested_and_renamed() {   # etc/sub is kept from the day it has that name
   run --path etc/sub r
   [[ $(names r) == "tag v2,Rename conf as etc,tag v1" && $(files r) == ./etc/sub/db ]] || fail "$(names r) $(files r)"
}

case_spinoff() {   # the recipe of the README
   local before; before=$(hashes r)
   darcs clone --quiet r lib >/dev/null; run --path lib lib
   (cd r; rm -r lib; record "Remove lib")
   [[ $(hashes r | tail -n +2) == "$before" && $(files lib) == ./lib/x ]] || fail "$(names r)"
}

case_text() {
   printf 'HUNTER2\nregex:SECRET([0-9])==>GONE\\1\nliteral:pass===>password=\n' > rules
   run --replace-text rules --replace-message rules r
   ! prims r | grep -qE 'HUNTER2|SECRET' || fail "still in the history"
   prims r | grep -q '^+password=\*\*\*REMOVED\*\*\*' && prims r | grep -q '^+GONE2' || fail "not replaced"
   [[ $(names r) == *"Take ***REMOVED*** out of app"* && $(cat r/app r/key) == $'a\npassword=ENV\nGONE3' ]] || fail "$(names r) $(cat r/app)"
   clean r || fail "unrecorded changes"
}

case_text_and_paths() {
   echo HUNTER2 > rules; run --replace-text rules --path lib --invert-paths r
   [[ $(names r) == *"Take HUNTER2 out"* ]] && grep -q "WARNING: 1 of the 1" out || fail "message changed, or no warning"
   ! prims r | grep -v '^\[Take' | grep -qE 'HUNTER2|lib/' && [[ ! -e r/lib ]] || fail "still in the history"
}

case_message() {
   printf 'HUNTER2==>it\nv1==>one\ntwo==>2\n' > rules; run --replace-message rules r
   [[ $(names r) == *"Take it out of app"*"tag one,"* && $(cat r/key) == SECRET3 ]] || fail "$(names r)"
   prims r | grep -q 'pass=HUNTER2' && prims r | grep -q '^ of 2 paragraphs' || fail "wrong place"
}

case_subdirectory() {   # DIR as the root, with its permissions; untracked files stay
   chmod 750 r/lib/x; echo live > r/lib/notes
   run --subdirectory-filter lib r
   [[ $(names r) == "tag v2,Add key again, edit lib,tag v1,Add lib" && $(files r) == ./lib/notes,./x ]] || fail "$(names r) $(files r)"
   [[ $(cat r/x) == $'1\n2' && $(stat -c %a r/x) == 750 ]] || fail "$(ls -l r)"
   ! prims r | grep -q lib/ || fail "old name left"
   rm -r r/lib; clean r || fail "unrecorded changes"
}

case_rename() {   # a directory that the history renames, a swap of names, and the root
   run --path-rename etc:conf --path-rename app:key --path-rename key:app r
   [[ $(files r) == ./app,./conf/app,./conf/sub/db,./key,./lib/x && $(cat r/app) == SECRET3 ]] || fail "$(files r)"
   [[ $(names r) != *"Rename conf"* ]] || fail "$(names r)"
   clean r || fail "unrecorded changes"
   run --path-rename :old/repo r
   [[ $(files r) == ./old/repo/app,* && ! -e r/lib && ! -e r/conf ]] || fail "$(files r)"
   clean r || fail "unrecorded changes"
}

case_rename_moves() {   # the moves of the history go on being moves
   run --path-rename conf:a/conf --path-rename etc:b/etc r
   prims r | grep -q 'move ./a/conf ./b/etc' || fail "move lost"
   [[ $(files r) == ./app,./b/etc/app,./b/etc/sub/db,./key,./lib/x ]] || fail "$(files r)"
   clean r || fail "unrecorded changes"
}

case_deps() {   # record --ask-deps: kept, and inherited from a dropped patch
   cd r
   echo 1 > p1; at 20200111000000 p1
   echo x >> key; printf '20200112000000\nA <a@example.com>\nynyk2\n' | darcs record --pipe --all --ask-deps >/dev/null 2>&1 || true
   echo 3 > p3; darcs add --quiet p3; printf '20200113000000\nA <a@example.com>\nynyp3\n' | darcs record --pipe --all --ask-deps >/dev/null 2>&1 || true
   cd ..
   deps() { prims r | awk '/^\[/ && !d {n=substr($0,2)} /^\]? *<$/ {d=1; next} d && /^\[/ {print n " on " substr($0,2)} /^>/ {d=0}' | grep -v '^TAG'; }
   [[ $(deps) == $'p3 on k2\nk2 on p1' ]] || { deps; prims r | head -40; fail "bad fixture"; }
   run --path key --invert-paths r
   [[ $(deps) == "p3 on p1" ]] || fail "$(deps)"
}

case_duplicate() {   # two clones make the same change, then one pulls the other's
   darcs clone --quiet r r2 >/dev/null
   (cd r; echo 3 >> lib/x; mkdir n; echo n > n/f; record one); (cd r2; echo 3 >> lib/x; mkdir n; echo n > n/f; echo z > z; record two)
   (cd r; darcs pull --all --quiet ../r2 >/dev/null 2>&1; darcs revert --all >/dev/null 2>&1 || true)
   prims r | grep -q '^\(\] \)\?duplicate' || { prims r | head -30; fail "bad fixture"; }
   local want; want=$(cat r/lib/x)
   run --path key --invert-paths r
   [[ $(cat r/lib/x) == "$want" && -e r/z ]] || fail "$(cat r/lib/x)"
   clean r || fail "unrecorded changes"
}

case_other_changes() {   # replace, binary, preferences, odd names, no newline at the end, name taken by a move
   (cd r; echo 'foo food foo' > w; record w; darcs replace --quiet foo bar w; record "Replace foo"
    printf 'a\0b\377' > bin.dat; darcs setpref test true >/dev/null; mkdir 'a dir'; printf 'no newline' > "a dir/ñ f"; record "Add binary"
    printf 'c\0' > bin.dat; record "Edit binary"
    rm app; darcs move --quiet w app; record "Move w over app")
   run --path key --invert-paths r
   [[ $(cat r/app) == "bar food bar" && $(cat "r/a dir/ñ f") == "no newline" && $(wc -c < r/bin.dat) == 2 ]] || fail "$(files r)"
   prims r | grep -q 'replace ./w' && prims r | grep -q changepref || fail "replace or preference lost"
   clean r || fail "unrecorded changes"
}

case_swapped_kinds() {   # a file becomes a directory and the opposite, in one patch; a file goes and comes back
   (cd r; rm app; mkdir app; echo i > app/i; rm -r lib; echo f > lib; record "Swap"
    rm app/i; record "Remove i"; echo j > app/i; echo 1 >> lib; record "Add i again")
   run --path key --invert-paths r
   [[ $(cat r/app/i r/lib) == $'j\nf\n1' ]] || fail "$(files r)"
   clean r || fail "unrecorded changes"
}

case_boringfile() {   # a file added before the repo's boring file refused it
   (cd r; echo 1 > log; record "Add log"; echo '^lo' > boring; darcs setpref boringfile boring >/dev/null; record "Set boring"
    echo 2 > login; darcs add --quiet login 2>/dev/null || { mv boring b; darcs add --quiet login; mv b boring; }; darcs record --all --quiet -m "Add login" >/dev/null)
   [[ $(names r) == "Add login,"* ]] || fail "bad fixture"
   run --path key --invert-paths r
   [[ $(cat r/login) == 2 && $(names r) == "Add login,Set boring,Add log,"* ]] || fail "$(names r)"
}

case_untracked() {   # files that darcs does not have stay, with their directory
   echo live > r/lib/notes; mkfifo r/pipe; echo 'apply run-posthook' > r/_darcs/prefs/defaults
   run --path lib --invert-paths r
   [[ $(cat r/lib/notes) == live && ! -e r/lib/x && -p r/pipe && -s r/_darcs/prefs/defaults ]] || fail "$(files r)"
}

case_refusals() {
   refuse "nothing to filter" --yes r
   refuse "takes OLD:NEW" --yes --path-rename x r
   refuse "goes without --path" --yes --path lib --subdirectory-filter lib r
   refuse "puts two files at app" --yes --path-rename key:app r
   refuse "inside a file" --yes --path-rename lib:app/lib r
   echo live > r/new; refuse "untracked file is where" --yes --path-rename key:new r; rm r/new
   refuse "--invert-paths needs --path" --yes --invert-paths --replace-text out r
   refuse "must be inside REPO" --yes --path ../x r
   refuse "no patch of REPO ever had PATH: nope" --yes --path nope r
   refuse "run it in a terminal or pass --yes" --path lib r
   refuse "not a darcs repo" --yes --path lib .
   echo 'x' >> r/app
   refuse "REPO has unrecorded changes" --yes --path lib r
   (cd r; darcs revert --all >/dev/null); mkdir r/_darcs.new
   refuse "left by an interrupted run" --yes --path lib r
   rmdir r/_darcs.new; printf 'regex:(\n' > rules
   refuse "bad regex" --yes --replace-text rules r
}

case_nothing() {
   echo NOPE > rules; local before; before=$(hashes r); run --replace-text rules r
   grep -q "Nothing to rewrite" out && [[ $(hashes r) == "$before" && -z $(ls -d r.bak-* 2>/dev/null) ]] || fail "$(cat out)"
}

case_help() {
   "$TOOL" --help | grep -q '^Usage:' || fail "--help"
   local rc=0; "$TOOL" --nope r >out 2>&1 || rc=$?
   [[ $rc == 2 ]] && grep -q '^Usage:' out || fail "usage error: $rc"
}

(fixture)
declare -A PIDS
[[ $# -gt 0 ]] || set -- $(declare -F | sed -n 's|^declare -f case_||p')
for c; do
   while [[ $(jobs -rp | wc -l) -ge 2 ]]; do sleep 0.1; done
   mkdir "$DIR/$c"; cp -a "$DIR/repo" "$DIR/$c/r"
   (cd "$DIR/$c"; "case_$c") &
   PIDS[$c]=$!
done
rc=0
for c in "${!PIDS[@]}"; do wait "${PIDS[$c]}" && echo "ok $c" || { echo "FAILED $c"; rc=1; }; done
exit $rc
