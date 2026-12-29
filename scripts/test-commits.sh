#!/bin/sh
# Exercise the installed hook and history checks without touching the working tree.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
check=$root/scripts/check-commits.py
work=$(mktemp -d "${TMPDIR:-/tmp}/commits.XXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
unset $(git rev-parse --local-env-vars)
git init -q
git config core.hooksPath "$root/scripts/hooks"
git config commit.gpgSign false
git config user.name Test
git config user.email test@example.invalid
commit() { git commit -q --allow-empty -m "WIP unverified: $1"; }
reject() {
    reason=$1
    shift
    if "$@" >log 2>&1 || ! grep -q "$reason" log; then
        echo "expected rejection for $reason" >&2
        exit 1
    fi
}

mkdir models docs nested
file=models/random_tests.blood
for seed in 1 2 3 4; do
    echo "campaign($seed, false, 1000, 200, 30)"
done >"$file"
git add models
commit 'Keep the four campaigns'
coauthor=Co-Authored
for key in "$coauthor-By" generated-with Assisted-by Created-By Tool Agent; do
    reject trailer commit "Check the message

$key: example"
done
touch nested/HANDOFF.md
git add nested
reject HANDOFF commit 'Check the index'
git commit -qm 'WIP unverified: Save a nested file' --no-verify
git rm -q nested/HANDOFF.md
commit 'Remove the file'
reject HANDOFF "$check" HEAD~2..HEAD
git commit --allow-empty -qm 'WIP unverified: Check the range' -m "$coauthor-by: example" --no-verify
reject trailer "$check" HEAD~1..HEAD
base=$(git rev-parse HEAD)

# Changes in comments and digit separators leave the totals alone.
git show "HEAD:$file" | sed 's/1000/1_000/g' >"$file"
echo '// campaign(1, true, 2, 3, 4)' >>"$file"
git add models
commit 'Reformat the counts'
"$check" "$base..HEAD"
git show "HEAD:$file" | sed '2s/200/201/' >"$file"
git add models
commit 'Change a turn count'
reject totals "$check" "$base..HEAD"
echo replay >docs/blood_upgrade_test.md
git add docs
commit 'Record the replay'
"$check" "$base..HEAD"
echo 'commit checks passed'
