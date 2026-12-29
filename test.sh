#!/usr/bin/env bash
# Runs darcs-spinoff on toy repos in a temporary directory, two cases at a time and at low priority: ./test.sh
set -o errexit -o nounset -o pipefail
renice -n 19 $$ >/dev/null

TOOL=$(dirname "$(readlink -f "$0")")/darcs-spinoff
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
export DARCS_EMAIL=test@example.com HOME=$DIR TMPDIR=$DIR

fail()   { echo "FAIL: ${FUNCNAME[1]}: $*" >&2; exit 1; }
record() { darcs record --quiet --look-for-adds --all -m "$1" >/dev/null; }
names()  { (cd "$1" && darcs log | sed -n 's/^  \* //p' | paste -sd,); }
files()  { (cd "$1" && find . -path ./_darcs -prune -o -type f -print | sort | paste -sd,); }
secret() { (cd "$1" && darcs log -v | grep -q SECRET); }
clean()  { (cd "$1" && ! darcs whatsnew --summary --look-for-adds >/dev/null); }
run()    { "$TOOL" "$@" </dev/null >out 2>&1 || { cat out; fail "darcs-spinoff $*"; }; }
refuse() { # MESSAGE ARGS...
   local rc=0
   "$TOOL" "${@:2}" </dev/null >out 2>&1 || rc=$?
   [[ $rc -ne 0 ]] && grep -qF -- "$1" out || { cat out; fail "expected '$1' from darcs-spinoff ${*:2}"; }
}

# key: added with app, deleted, added again, deleted; lib: there today;
# conf/key: added with its directory, edited, deleted; conf/sub/db: there today
fixture() {
   darcs init --quiet "$DIR/repo"; cd "$DIR/repo"
   mkdir lib
   echo 1 > lib/x; record "Add lib"
   echo SECRET1 > key; echo a > app; record "Add app and key"
   rm key; record "Remove key"
   echo SECRET2 > key; record "Add key again"
   mkdir -p deep/er; echo SECRET6 > deep/er/key; record "Add deep key"
   mkdir -p conf/sub
   echo a > conf/app; echo SECRET3 > conf/key; echo SECRET4 > conf/sub/db; record "Add conf"
   darcs tag --quiet v1 >/dev/null
   echo b >> conf/app; echo SECRET5 >> conf/key; record "Edit conf"
   rm key conf/key; echo b >> app; record "Remove keys, edit app"
}

case_gone() {
   run r s key
   [[ $(names s) == "Remove keys, edit app,Add key again,Remove key,Add app and key" ]] || fail "$(names s)"
   [[ $(names r) == "$(names ../repo)" ]] || fail "REPO changed"
}

case_gone_dir_default() {
   run r s lib
   [[ $(files s) == ./lib/x && ! -e r/lib && $(names r) == "Remove lib, spun off"* ]] || fail "$(names r)"
   refuse "no patch of REPO ever had PATH: nope" r s2 nope
}

case_nested() {
   run r s conf/key conf/sub/db conf/sub
   [[ $(files s) == ./conf/sub/db && $(names s) == "Remove keys, edit app,Edit conf,Add conf" ]] || fail "$(files s) $(names s)"
   [[ ! -e r/conf/sub && -e r/conf/app ]] || fail "$(files r)"
   clean s || fail "the spinoff has unrecorded changes"
}

case_prune() {
   run --prune --yes r s key conf/key conf/sub deep/er/key
   ! secret r || fail "secret left in the history"
   [[ $(files r) == ./app,./conf/app,./lib/x && $(cat r/app r/conf/app) == $'a\nb\na\nb' ]] || fail "$(files r)"
   [[ $(cd r; darcs show tags) == v1 ]] || fail "tag lost"
   clean r && clean s || fail "unrecorded changes"
}

case_deleted_parent() {
   rm -r r/conf; (cd r; record "Remove conf")
   refuse "renamed or deleted, in: Remove conf" --prune --yes r s conf/key
   run r s conf/key
}

case_moved_parent() {
   (cd r; darcs move -q conf etc; record "Rename conf")
   refuse "move across the PATHS boundary in 'Rename conf'" r s etc/sub
   refuse "move across the PATHS boundary in 'Rename conf'" r s conf/sub
   refuse "move across the PATHS boundary in 'Rename conf'" r s conf/sub etc/sub
   refuse "renamed or deleted, in: Rename conf" --prune --yes r s conf/key
   run r s conf/key   # already deleted when conf was renamed
   secret s || fail "no history"
}

case_discard_default() {
   echo x > r/lib/notes
   refuse "lib/notes" r /dev/null lib
   rm r/lib/notes; echo x >> r/lib/x
   refuse "lib/x" r /dev/null lib
   (cd r; darcs revert -a >/dev/null)
   refuse "say which PATHS" r /dev/null
   run r /dev/null lib
   [[ $(names r) == "Remove lib,Remove keys"* && $(files r) == ./app,./conf/app,./conf/sub/db,./deep/er/key ]] || fail "$(names r) $(files r)"
   mkfifo r/conf/sub/pipe
   refuse "conf/sub/pipe" r /dev/null conf/sub
   rm r/conf/sub/pipe
   run r /dev/null key
   [[ $(ls) == $'out\nr' ]] || fail "left behind: $(ls)"
}

case_discard_prune() {
   run --prune --yes r /dev/null key conf/key conf/sub deep/er/key
   ! secret r || fail "secret left in the history"
   [[ $(files r) == ./app,./conf/app,./lib/x && ! -e s ]] || fail "$(files r)"
   clean r || fail "unrecorded changes"
}

case_untracked_at_gone_path() {
   echo live > r/key; ln -s ../app r/conf/key
   run r s key conf/key
   [[ $(cat r/key) == live && -L r/conf/key && -e r/app && ! -e s/key ]] || fail "$(files r)"
   [[ $(names r) == "$(names ../repo)" ]] || fail "REPO changed"
}

case_no_permission() {
   chmod a-w r/conf
   refuse "no permission to move conf/sub" r s lib conf/sub
   chmod u+w r/conf
   [[ -e r/lib/x && ! -e s ]] || fail "left half done"
}

case_prune_edit_and_new_parent() {
   (cd r; echo SECRET7 > lib/key; record "Add lib key"
    mkdir new; echo c >> app; echo SECRET8 >> lib/key; echo n > new/app; echo SECRET9 > new/key; record "Edit and add")
   run --prune --yes r s lib/key new/key
   (cd r; ! darcs log -v | grep -qE 'SECRET[789]') || fail "secret left in the history"
   [[ $(cat r/app r/new/app) == $'a\nb\nc\nn' ]] || fail "changes lost"
}

case_failed_copy() {   # the new _darcs does not fit on the disk
   mkdir bin; printf '#!%s\n[[ ${!#} != _darcs.new ]] || exit 1\nexec %s "$@"\n' "$BASH" "$(type -P cp)" > bin/cp; chmod +x bin/cp
   PATH=$PWD/bin:$PATH refuse "work kept in" --prune --yes r /dev/null lib
   [[ -e r/lib/x && $(names r) == "$(names ../repo)" && ! -e r/_darcs.new ]] || fail "left half done"
   [[ -z $(ls -d r.discard-* 2>/dev/null) ]] || fail "left behind: $(ls)"
}

case_links() {
   mv r/conf shared; ln -s ../shared r/conf; echo live >> shared/sub/db
   refuse "is a symlink today: conf/sub/db" r /dev/null conf/sub/db
   grep -q live shared/sub/db || fail "deleted through the link"
   rm r/app; ln -s lib/x r/app; printf 'record prehook false\nrecord run-prehook\n' > r/_darcs/prefs/defaults
   refuse "put back as it was" r s app
   [[ -L r/app && ! -e s ]] || fail "link lost"
}

case_odd_names() {
   (cd r; echo n > "lib/$(printf 'a\xf1o')"; mkdir lib/ro; echo r > lib/ro/f; record "Add odd names"; chmod a-w lib/ro)
   cp -a r r2
   run r s lib lib ./lib/
   [[ -e s/lib/ro/f && ! -e r/lib ]] || fail "$(ls s)"
   run r2 /dev/null lib
   [[ ! -e r2/lib && -z $(ls -d r2.discard-* 2>/dev/null) ]] || fail "left behind: $(ls)"
   chmod -R u+w s
}

case_unrecorded_deletion() {
   rm r/lib/x r/app
   refuse "deleted but not recorded, record or revert it first: app" r s app
}

(fixture)
declare -A PIDS
for c in $(declare -F | sed -n 's|^declare -f \(case_\)|\1|p'); do
   while [[ $(jobs -rp | wc -l) -ge 2 ]]; do sleep 0.2; done
   mkdir "$DIR/$c"; cp -a "$DIR/repo" "$DIR/$c/r"
   (cd "$DIR/$c"; "$c") &
   PIDS[$c]=$!
done
rc=0
for c in "${!PIDS[@]}"; do wait "${PIDS[$c]}" && echo "ok $c" || { echo "FAILED $c"; rc=1; }; done
exit $rc
