#!/bin/sh
# Commits data/anki.json and pushes it to GitHub. __init__.py starts this in the background
# after writing the file, so it finishes even if Anki has quit. Output goes to push.log.
# Usage: push.sh <website folder>
#
# It never publishes work of yours: it commits only data/anki.json, and it pushes only
# when every commit that GitHub doesn't have yet is one of its own.

SUBJECT="Update Anki review counts"
FILE=data/anki.json
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH:/usr/bin:/bin" # Anki's own PATH is minimal
GIT_TERMINAL_PROMPT=0 # no terminal to ask for a password in; fail instead
export PATH GIT_TERMINAL_PROMPT

# Commit as a bot, not as you, so syncs don't count as GitHub contributions (which would
# also inflate the GitHub heatmap on the site). The .invalid domain can't belong to any
# GitHub account. Setting the committer too covers the rebase below, which re-commits.
GIT_AUTHOR_NAME="Anki heatmap"
GIT_AUTHOR_EMAIL="anki-heatmap@noreply.invalid"
GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME
GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL

log="$(cd "$(dirname "$0")" && pwd)/push.log"
cd "$1" || exit 1
git_dir=$(git rev-parse --absolute-git-dir 2>/dev/null) || {
  echo "== $(date '+%F %T')
$1 is not a git repository yet, so $FILE was updated but not committed." >>"$log"
  exit 1
}

# One run at a time: when Anki closes it calls this twice (before and after its sync).
lock="$git_dir/anki-heatmap.lock"
tries=0
until shlock -f "$lock" -p $$; do
  tries=$((tries + 1))
  [ "$tries" -ge 120 ] && exit 1
  sleep 1
done
trap 'rm -f "$lock"' EXIT

# Keep only the last 200 lines of the log.
[ -f "$log" ] && tail -n 200 "$log" >"$log.tmp" && mv "$log.tmp" "$log"
exec >>"$log" 2>&1
echo "== $(date '+%F %T')"

if [ -n "$(git status --porcelain -- "$FILE")" ]; then
  git add -- "$FILE" && git commit --quiet -m "$SUBJECT" -- "$FILE" || exit 1
  echo "Committed $FILE."
fi

if ! git rev-parse --verify --quiet '@{upstream}' >/dev/null; then
  echo "This branch isn't connected to GitHub yet, so nothing was pushed."
  exit 0
fi
if [ -z "$(git rev-list '@{upstream}..HEAD')" ]; then
  echo "Nothing to push."
  exit 0
fi
if git log --format=%s '@{upstream}..HEAD' | grep -qvxF "$SUBJECT"; then
  echo "Not pushing: you have commits of your own that aren't on GitHub yet."
  echo "The review counts will go up with your next git push."
  exit 0
fi

git fetch --quiet || exit 1
if [ -n "$(git rev-list 'HEAD..@{upstream}')" ]; then
  # GitHub has commits this copy doesn't (made on github.com, or by a workflow). Replay
  # the review-count commits on top of them. Uncommitted edits are set aside for the replay
  # and put back after it (--autostash). Putting them back can only conflict in a file
  # that GitHub's new commits change, so wait if you have edits in one of those.
  if [ -n "$(git diff --name-only --no-renames -z 'HEAD...@{upstream}' |
    xargs -0 git status --porcelain --untracked-files=no --)" ]; then
    echo "Not pushing: GitHub has newer commits that change files you have uncommitted edits in."
    echo "Commit or stash those edits and run git pull --rebase; the next sync will push."
    exit 0
  fi
  git rebase --quiet --autostash '@{upstream}' || {
    git rebase --abort
    echo "Could not catch up with GitHub; nothing pushed."
    exit 1
  }
  echo "Caught up with newer commits from GitHub."
fi
git push --quiet && echo "Pushed."
