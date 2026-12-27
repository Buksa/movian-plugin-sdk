#!/usr/bin/env bash
# Fixture test of tests/check: every gate must pass on a clean input and fail on a bad one.
# Each case runs in a throwaway copy of this repo's tracked files (the selftests left out, so the
# copy never runs this test again). Every secret is generated here at run time; none is committed.
# tests/check full runs it; alone: bash tests/gate-test.sh (exit 0 = every case as planned).
set -uo pipefail
# A hook in a linked worktree exports GIT_DIR; left set, every git -C <fixture> below would write
# the real repo's config and the gate would check the real repo instead of the fixture.
while read -r v; do unset "$v"; done < <(git rev-parse --local-env-vars)
H=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0 n=0
tok="ghp_$(head -c 600 /dev/urandom | tr -dc A-Za-z0-9 | head -c 36)"  # synthetic GitHub token shape

repo() {  # a fresh repo with the tracked tree (index state) as one commit; prints its path
  local d; d=$(mktemp -d "$T/r.XXXXXX")
  git -C "$H" ls-files -z | grep -zvE '^tests/(.*_selftest\.|gate-test\.sh$|fixtures/)' |
    tar -C "$H" --null -T - -cf - | tar -C "$d" -xf -
  git -C "$d" init -q && git -C "$d" config user.email gate@test && git -C "$d" config user.name gate &&
    git -C "$d" config core.hooksPath /dev/null && git -C "$d" config commit.gpgsign false &&
    git -C "$d" add -A && git -C "$d" commit -qm init
  echo "$d"
}
# expect <exit|*> <label> <dir> <cmd...> [-- <text the output must contain>]
expect() {
  local want=$1 label=$2 dir=$3 grep=; shift 3
  local args=(); while [ $# -gt 0 ] && [ "$1" != -- ]; do args+=("$1"); shift; done
  [ "${1:-}" = -- ] && grep=$2
  n=$((n + 1))
  local out got; out=$(cd "$dir" && "${args[@]}" 2>&1); got=$?
  if { [ "$want" = '*' ] || [ "$got" = "$want" ]; } && { [ -z "$grep" ] || grep -qF -- "$grep" <<<"$out"; }; then echo "ok   $label"
  else echo "FAIL $label: wanted exit $want${grep:+ and \"$grep\"}, got $got"; sed 's/^/     /' <<<"$out"; fails=$((fails + 1)); fi
}
# staged <exit> <label> <path> <content> [-- text]: stage one file in a fresh repo, run the fast gate
staged() {
  local want=$1 label=$2 path=$3 content=$4; shift 4
  local d; d=$(repo); mkdir -p "$d/$(dirname "$path")"; printf '%s\n' "$content" > "$d/$path"; git -C "$d" add -- "$path"
  expect "$want" "$label" "$d" tests/check fast "$@"
}

# Secrets: staged diff only in fast
staged 0 "clean staged doc" notes.md "Plugins get a token from the settings page." -- "secrets:   ok"
staged 1 "staged token" notes.md "token $tok" -- "secrets:   FAIL"
d=$(repo); printf 'clean\n' > "$d/notes.md"; git -C "$d" add notes.md; printf 'token %s\n' "$tok" > "$d/notes.md"
printf 'token %s\n' "$tok" > "$d/loose.md"
expect 0 "unstaged and untracked token does not block" "$d" tests/check fast -- "secrets:   ok"
d=$(repo); git -C "$d" commit -q --allow-empty -m empty
expect 0 "nothing staged: every step still runs" "$d" tests/check fast -- "shell:     ok"

# Secrets: the whole history in full, even a token committed and then deleted
d=$(repo)
expect '*' "clean history (full)" "$d" tests/check full -- "secrets:   ok (history"
printf 'token %s\n' "$tok" > "$d/old.md"; git -C "$d" add old.md && git -C "$d" commit -qm add
git -C "$d" rm -q old.md && git -C "$d" commit -qm rm
expect 1 "token in history (full)" "$d" tests/check full -- "secrets:   FAIL"

# agnix: errors fail, on the staged snapshot
skill() { printf -- '---\n%s\n---\n\nDo the thing.\n' "$1"; }
staged 0 "good SKILL.md" plugins/movian/skills/good/SKILL.md "$(skill $'name: good\ndescription: Use when testing the gate fixture.')"
staged 1 "unparsable frontmatter" plugins/movian/skills/bad/SKILL.md "$(skill $'name: [bad\ndescription: x')" -- "agnix:     FAIL"
staged 1 "unclosed frontmatter" plugins/movian/skills/bad/SKILL.md $'---\nname: bad\ndescription: x\n\nbody' -- "agnix:     FAIL"
staged 1 "invalid model in frontmatter" plugins/movian/skills/bad/SKILL.md "$(skill $'name: bad\ndescription: x\nmodel: gpt-9')" -- "agnix:     FAIL"
# Not a case: a plugin skill without name or description is only a warning in agnix 0.61 (the
# directory names the skill), and the gate fails on errors only.
staged 1 "broken marketplace manifest" .claude-plugin/marketplace.json '{"name": ' -- "agnix:     FAIL"
d=$(repo); mkdir -p "$d/plugins/movian/skills/bad"; skill $'name: [bad\ndescription: x' > "$d/plugins/movian/skills/bad/SKILL.md"
expect 0 "a broken SKILL.md that is not staged does not block" "$d" tests/check fast -- "agnix:     ok"

# ShellCheck: warnings fail
staged 0 "clean script" lib/ok.sh $'#!/bin/bash\ncd "$1" || exit 1\necho ok'
staged 1 "cd without || exit" lib/bad.sh $'#!/bin/bash\ncd $1\nrm -f ./x' -- SC2164
staged 1 "extensionless script in bin/" bin/bad $'#!/usr/bin/env bash\ncd $1\nrm -f ./x' -- SC2164
staged 1 "script in container/" container/scripts/bad.sh $'#!/bin/bash\ncd $1\nrm -f ./x' -- SC2164

# Empty lists fail: a gate that checked nothing is not a pass
d=$(repo); git -C "$d" rm -rq plugins .claude-plugin
expect 1 "no agent files" "$d" tests/check fast -- "no agent files found"
d=$(repo); git -C "$d" rm -rq install.sh bin lib container .githooks
git -C "$d" rm -q --cached tests/check  # still runs from the work tree, but is not in the list
expect 1 "no shell scripts" "$d" tests/check fast -- "no shell scripts found"

# Missing or wrong-version tool: exit 2, never a pass
without() {  # a PATH without tool $1: each dir holding it becomes a dir of links to everything else in it
  local IFS=: p out='' i=0 b f   # (dropping the dir would hide bash, env, mktemp too when it is /usr/bin)
  for p in $PATH; do
    if [ -x "$p/$1" ]; then
      i=$((i + 1)); b=$T/no-$1-$i; mkdir -p "$b"
      for f in "$p"/*; do [ "${f##*/}" = "$1" ] || ln -s "$f" "$b/"; done; out+=:$b
    else out+=:$p; fi
  done; echo "${out#:}"
}
d=$(repo)
expect 2 "fast without betterleaks" "$d" env PATH="$(without betterleaks)" tests/check fast -- "missing tool: betterleaks"
expect 2 "fast without agnix" "$d" env PATH="$(without agnix)" tests/check fast -- "missing tool: agnix"
expect 2 "full without shellcheck" "$d" env PATH="$(without shellcheck)" tests/check full -- "missing tool: shellcheck"
b=$T/old-agnix; mkdir -p "$b"; printf '#!/bin/sh\necho "agnix 0.1.0"\n' > "$b/agnix"; chmod +x "$b/agnix"
expect 2 "agnix of another version" "$d" env PATH="$b:$PATH" tests/check fast -- "missing tool: agnix"

# Hooks: core.hooksPath=.githooks refuses a commit and a push carrying a token
d=$(repo); git -C "$d" config core.hooksPath .githooks
printf 'token %s\n' "$tok" > "$d/notes.md"; git -C "$d" add notes.md
expect 1 "pre-commit hook refuses a staged token" "$d" git commit -qm leak -- "secrets:   FAIL"
git -C "$d" -c core.hooksPath=/dev/null commit -qm leak
git init -q --bare "$T/remote.git"
expect 1 "pre-push hook refuses a token in history" "$d" git push -q "$T/remote.git" HEAD:refs/heads/x -- "secrets:   FAIL"

echo "gate-test: $n cases, $fails failed"
[ $fails = 0 ]
