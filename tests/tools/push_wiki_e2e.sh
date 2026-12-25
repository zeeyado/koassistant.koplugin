#!/bin/sh
# Runs scripts/push_wiki.sh end to end against a scratch bare repository, never
# the real wiki: a dry run, a push, the idempotent re-run, the refusal of edits
# made on the wiki (then --accept-edits over them, which also removes a page the
# wiki gained), the refusal of local changes in the clone, an unknown option;
# and the pictures: they load from the version's tag, and a version without a
# tag, or whose tag lacks a picture, is refused.
# The script runs from a scratch clone of this repository (the working tree's
# wiki, pictures and script copied over), so the versions are tagged there.
# The scratch remote is seeded from the maintainer's wiki clone (docs/wiki,
# when present), so the first push replays what the real one would do;
# otherwise from a single Home page.
#   sh tests/tools/push_wiki_e2e.sh [scratch-dir]   (absent or empty; kept afterwards)
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
S=${1:-$(mktemp -d "${TMPDIR:-/tmp}/koa_wiki_e2e.XXXXXX")}
if [ -e "$S" ] && [ -n "$(ls -A "$S")" ]; then
    echo "scratch dir must be absent or empty: $S" >&2
    exit 2
fi
mkdir -p "$S"
case $S in /*) ;; *) S=$(pwd)/$S ;; esac
fails=0
fail() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }
repo="$S/repo"
git clone -q --shared "$root" "$repo"
cp "$root"/wiki/*.md "$repo/wiki/"
cp "$root/scripts/push_wiki.sh" "$repo/scripts/"
cp -R "$root/screenshots" "$repo/"
as() { git -C "$repo" -c user.name=e2e -c user.email=e2e@example.com -c core.hooksPath=/dev/null "$@"; }
as add -A
as commit -q --allow-empty -m "the working tree"
push="$repo/scripts/push_wiki.sh"
before=$(git -C "$root/docs/wiki" status --porcelain 2>/dev/null || echo "(no clone)")

if [ -d "$root/docs/wiki/.git" ]; then
    git clone -q --bare "$root/docs/wiki" "$S/remote.git"
else
    git -c init.defaultBranch=master init -q --bare "$S/remote.git"
    git clone -q "$S/remote.git" "$S/seed" 2>/dev/null
    printf '# Home\n\nseed\n' > "$S/seed/Home.md"
    git -C "$S/seed" add -A
    git -C "$S/seed" -c user.name=seed -c user.email=seed@example.com commit -qm "Created Home (markdown)"
    git -C "$S/seed" push -q origin master
fi
export KOA_WIKI_CLONE="$S/clone" KOA_WIKI_REMOTE="$S/remote.git"

echo "0. no tag yet: a push is refused, a dry run says so"
if sh "$push" v0.0.0-e2e > "$S/out" 2>&1; then fail "pushed a version that has no tag"; fi
grep -q "there is no tag v0.0.0-e2e yet" "$S/out" || fail "the refusal does not say that the tag is missing"
sh "$push" v0.0.0-e2e --dry-run > "$S/out" 2>&1 || fail "the dry run before the tag exited $?"
grep -q "note: there is no tag v0.0.0-e2e yet" "$S/out" || fail "the dry run does not say that the tag is missing"
for v in v0.0.0-e2e v0.0.1-e2e v0.0.2-e2e; do as tag "$v"; done

echo "1. dry run on a fresh clone"
sh "$push" v0.0.0-e2e --dry-run > "$S/out" 2>&1 || fail "dry run exited $?"
[ -z "$(git -C "$S/clone" status --porcelain)" ] || fail "the clone is not clean after the dry run"
grep -q "dry run: nothing committed or pushed" "$S/out" || fail "dry run did not say so"

echo "2. push"
sh "$push" v0.0.0-e2e > "$S/out" 2>&1 || fail "push exited $?"
git -C "$S/remote.git" log --format='%s|%b' -n 1 | grep -q '^docs for v0.0.0-e2e|koa-wiki-sync: main ' || fail "the sync commit's subject or trailer"
for f in Home.md _Footer.md; do
    git -C "$S/remote.git" show "HEAD:$f" | grep -q '<!-- koa-version -->v0.0.0-e2e<!-- /koa-version -->' || fail "$f not stamped"
done
git -C "$S/remote.git" ls-tree --name-only HEAD | sort > "$S/remote.lst"
ls "$repo/wiki" | sort > "$S/local.lst"
cmp -s "$S/remote.lst" "$S/local.lst" || { fail "the wiki's file set differs from wiki/"; diff "$S/remote.lst" "$S/local.lst"; }

git -C "$S/remote.git" grep -q '/koassistant.koplugin/v0.0.0-e2e/screenshots/' HEAD -- '*.md' || fail "no page loads a picture from the version"
git -C "$S/remote.git" grep -n '/koassistant.koplugin/main/screenshots/' HEAD -- '*.md' && fail "a page still loads a picture from main"
[ -z "$(git -C "$repo" status --porcelain -- wiki)" ] || fail "wiki/ itself was changed"

echo "3. re-run: nothing to push"
sh "$push" v0.0.0-e2e > "$S/out" 2>&1 || fail "re-run exited $?"
grep -q "already matches" "$S/out" || fail "re-run did not say the wiki already matches"

echo "4. an edit and a page made on the wiki: refusal"
git clone -q "$S/remote.git" "$S/other"
echo "a line added on GitHub" >> "$S/other/Home.md"
printf '# Scratch Page\n\nmade on GitHub\n' > "$S/other/Scratch-Page.md"
git -C "$S/other" add -A
git -C "$S/other" -c user.name=web -c user.email=web@example.com commit -qm "Updated Home (markdown)"
git -C "$S/other" push -q origin master
if sh "$push" v0.0.1-e2e > "$S/out" 2>&1; then fail "did not refuse the wiki's own edit"; fi
grep -q "Updated Home (markdown)" "$S/out" || fail "the refusal does not name the foreign commit"

echo "5. --accept-edits: wiki/ wins, the page made on the wiki goes"
sh "$push" v0.0.1-e2e --accept-edits > "$S/out" 2>&1 || fail "--accept-edits exited $?"
git -C "$S/remote.git" show HEAD:Home.md | grep -q "a line added on GitHub" && fail "the wiki's edit survived the push"
git -C "$S/remote.git" ls-tree --name-only HEAD | grep -q Scratch-Page && fail "Scratch-Page.md survived the push"

echo "6. the run after an accepted edit needs no flag"
sh "$push" v0.0.1-e2e > "$S/out" 2>&1 || fail "run after accept exited $?"
grep -q "already matches" "$S/out" || fail "run after accept did not say the wiki already matches"

echo "7. local changes in the clone: refusal"
echo x >> "$S/clone/Home.md"
if sh "$push" v0.0.2-e2e > "$S/out" 2>&1; then fail "did not refuse local changes"; fi
git -C "$S/clone" checkout -q -- Home.md

echo "8. an unknown option: refusal"
if sh "$push" v0.0.2-e2e --bogus > "$S/out" 2>&1; then fail "accepted an unknown option"; fi

echo "9. a tag that lacks a picture: refusal"
lost=$(grep -hoE '/main/screenshots/[A-Za-z0-9_./-]+' "$repo"/wiki/*.md | sort -u | head -n 1 | sed 's#^/main/##')
as rm -q --cached "$lost"
as commit -q -m "one picture less"
as tag v0.0.3-e2e
if sh "$push" v0.0.3-e2e > "$S/out" 2>&1; then fail "pushed a version whose tag lacks $lost"; fi
grep -q "$lost" "$S/out" || fail "the refusal does not name $lost"

echo "10. the real clone is untouched"
after=$(git -C "$root/docs/wiki" status --porcelain 2>/dev/null || echo "(no clone)")
[ "$before" = "$after" ] || fail "docs/wiki changed"

if [ "$fails" -eq 0 ]; then
    echo "push_wiki e2e: all checks passed ($S)"
else
    echo "push_wiki e2e: $fails failure(s) ($S)" >&2
    exit 1
fi
