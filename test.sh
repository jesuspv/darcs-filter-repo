#!/usr/bin/env bash
# Runs darcs-spinoff on toy repos in a temporary directory: ./test.sh
set -o errexit -o nounset -o pipefail

TOOL=$(dirname "$(readlink -f "$0")")/darcs-spinoff
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
export DARCS_EMAIL=test@example.com HOME=$DIR
cd "$DIR"

fail()   { echo "FAIL: $*" >&2; exit 1; }
record() { darcs record --quiet --look-for-adds --all -m "$1" >/dev/null; }
names()  { (cd "$1" && darcs log | sed -n 's/^  \* //p' | paste -sd,); }
run()    { "$TOOL" "$@" </dev/null >out 2>&1 || { cat out; fail "darcs-spinoff $*"; }; }
refuse() { # MESSAGE ARGS...
   local rc=0
   "$TOOL" "${@:2}" </dev/null >out 2>&1 || rc=$?
   [[ $rc -ne 0 ]] && grep -qF -- "$1" out || { cat out; fail "expected '$1' from darcs-spinoff ${*:2}"; }
}

# key: added with app, deleted, added again, deleted; lib: there today
darcs init --quiet repo; cd repo
mkdir lib; echo 1 > lib/x; record "Add lib"
echo SECRET1 > key; echo a > app; record "Add app and key"
rm key; record "Remove key"
echo SECRET2 > key; record "Add key again"
darcs tag --quiet v1 >/dev/null
rm key; echo b >> app; record "Remove key again, edit app"
cd ..

cp -a repo r; run r s key
[[ $(names s) == "Remove key again, edit app,Add key again,Remove key,Add app and key" ]] || fail "gone path: $(names s)"
[[ $(names r) == "$(names repo)" ]] || fail "gone path: REPO changed"
rm -r r s

cp -a repo r; run --prune --yes r s key
(cd r; ! darcs log -v | grep -q SECRET) || fail "secret left in the history"
[[ $(cat r/app) == $'a\nb' ]] || fail "prune changed app"
rm -r r s r.bak-*

cp -a repo r; run r s lib
[[ ! -e r/lib && -e s/lib/x && $(names r) == "Remove lib, spun off"* ]] || fail "default mode"
rm -r r s
refuse "no patch of REPO ever had PATH: nope" repo s nope
