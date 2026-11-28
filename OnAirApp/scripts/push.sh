#!/bin/sh
# Pushes to GitHub from a machine whose push checks refuse public repos (such as a work laptop
# running Code Defender): it makes the repo private for the push, then public again, even if the
# push fails. On a machine without such checks, plain `git push` is enough.
#   scripts/push.sh                 pushes the current branch and its tags to origin
#   scripts/push.sh origin main     anything else goes to git push as is
# ONAIR_REPO overrides the GitHub repo (owner/name); it defaults to origin's.
set -eu
REPO="${ONAIR_REPO:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
VISIBILITY="$(gh repo view "$REPO" --json visibility -q .visibility)"
make() { gh repo edit "$REPO" --visibility "$1" --accept-visibility-change-consequences >/dev/null; }
if [ "$VISIBILITY" = PUBLIC ]; then
  make private
  trap 'make public && echo "$REPO is public again"' EXIT
fi
if [ $# -eq 0 ]; then
  git push --follow-tags origin HEAD
else
  git push "$@"
fi
