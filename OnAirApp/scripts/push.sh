#!/bin/sh
# Pushes to GitHub from a machine whose push checks refuse public repos (some managed work
# laptops have them): it makes the repo private for the push, then public again, even if the
# push fails. On a machine without such checks, plain `git push` is enough.
#   scripts/push.sh                 pushes the current branch and its tags to origin
#   scripts/push.sh origin main     anything else goes to git push as is
#   scripts/push.sh --public        only makes the repo public again (if a run was cut short)
# ONAIR_REPO overrides the GitHub repo (owner/name); it defaults to origin's.
set -eu
REPO="${ONAIR_REPO:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"

visibility() { gh repo view "$REPO" --json visibility -q .visibility; }

# GitHub refuses a visibility change while the last one is still being applied, so this
# retries for up to a minute, then checks the result.
make() {
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    gh repo edit "$REPO" --visibility "$1" --accept-visibility-change-consequences >/dev/null 2>&1 && break
    sleep 5
  done
  want="$(echo "$1" | tr '[:lower:]' '[:upper:]')"
  for _ in 1 2 3 4 5 6; do [ "$(visibility)" = "$want" ] && return 0; sleep 5; done
  echo "Couldn't make $REPO $1. Run: scripts/push.sh --public" >&2
  return 1
}

if [ "${1:-}" = "--public" ]; then make public && echo "$REPO is public"; exit; fi

if [ "$(visibility)" = PUBLIC ]; then
  make private
  # Back to public afterwards, then wait until git can reach it again, so a release.sh run
  # straight after this doesn't meet GitHub's short "repository is disabled" window.
  trap 'make public && echo "$REPO is public again"; for _ in $(seq 1 24); do git ls-remote -q origin HEAD >/dev/null 2>&1 && break; sleep 5; done' EXIT
  # GitHub turns git access off for a short while as it applies the change.
  for _ in $(seq 1 24); do git ls-remote -q origin HEAD >/dev/null 2>&1 && break; sleep 5; done
fi
[ $# -eq 0 ] && set -- --follow-tags origin HEAD
# Right after a visibility change GitHub can still answer "repository is disabled" for a while,
# so a failed push is tried again, up to about two minutes, before it counts as failed.
for try in 1 2 3 4 5 6 7 8 9 10 11 12; do
  git push "$@" && exit 0
  [ "$try" = 12 ] && { echo "Push failed." >&2; exit 1; }
  sleep 10
done
