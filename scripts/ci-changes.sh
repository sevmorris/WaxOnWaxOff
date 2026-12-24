#!/usr/bin/env bash
# Shared verbatim across the sibling app repos (DoublEnder, WaxOnWaxOff,
# ClipHack, FilmStrip, KeyVault, PasswordGen, Dipstick, Transcoder), and kept
# the same in DoublEnderMonitor. Keep the copies byte-identical:
# scripts/check-shared.sh compares them and a release preflight fails when they
# drift.
#
# Decides whether CI's Mac tests have anything new to test. GitHub runs at most
# five macOS jobs at a time for the whole account, and in the week to 2026-12-24
# 58% of the jobs in these repos tested no new app code: a merge tested files its
# pull request had just passed with, a release tested its version bump, and
# notes and docs were tested like code. The queue reached a whole night.
#
# ci.yml's `changes` job runs `decide`. The app code gets a key, a hash of every
# file that can affect the tests, and its `tests-passed` job leaves an artifact
# named after the key once every Mac leg is green. A later run with the same key
# has nothing to add, so it skips the Mac legs.
#
# It has to be a key that PASSED, rather than a look at which files a push
# changed: a docs commit on top of a broken main would otherwise come out green,
# and release.sh reads that as proof. A key nobody tested, or one that failed,
# was cut off or never got a runner, runs everything.
#
# Anything uncertain runs the tests too. Every failure below ends in run=true.
# Starting the workflow by hand always runs them, and an artifact expires after
# 30 days, so code is tested again on newer runner images now and then.
#
# Usage:
#   scripts/ci-changes.sh key [<commit>]   print the key (HEAD by default)
#   scripts/ci-changes.sh decide           write key and run to $GITHUB_OUTPUT
set -euo pipefail

# What cannot change a test's result. Anchored at the root on purpose: a .md file
# further down can be a resource or a fixture. The workflow and this script are
# not on the list, so a change to either is always tested.
IGNORED='^(docs|release-notes|audit|dev)/|^[^/]+\.md$|^LICENSE$|^release\.sh$'

sha256() { if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1; }

# The lines a release rewrites in files that do hold code: the version and the
# build number in the project, and appVersion in the Swift packages. Only a plain
# version number is dropped, so any other edit to those lines still counts.
without_versions() {
    sed -E \
        -e 's/^([[:space:]]*(MARKETING_VERSION|CURRENT_PROJECT_VERSION)[[:space:]]*[=:][[:space:]]*"?)[0-9][0-9.]*[a-z]*("?;?)$/\1\3/' \
        -e 's/^(let appVersion = ")[0-9][0-9.]*[a-z]*"$/\1"/'
}

# Every file's mode, blob and path, except the ignored ones. A file with a
# version line is listed by the hash of its text without the number. `decide` calls
# this in a condition, where set -e does nothing, so each step that can fail
# returns by itself: a key made from a file that could not be read is a wrong one.
code_key() {
    local commit=$1 versioned listing mode type blob path
    versioned=$(git grep -lE '^[[:space:]]*(MARKETING_VERSION|CURRENT_PROJECT_VERSION)[[:space:]]*[=:]|^let appVersion = "' \
        "$commit" -- '*.pbxproj' 'project.yml' '*.swift') || [[ $? -eq 1 ]] || return 1
    listing=$(git -c core.quotePath=false ls-tree -r --full-tree "$commit") || return 1
    [[ -n "$listing" ]] || return 1
    while IFS=$'\t' read -r meta path; do
        [[ "$path" =~ $IGNORED ]] && continue
        read -r mode type blob <<<"$meta"
        if grep -qxF -- "$commit:$path" <<<"$versioned"; then
            blob=$(git cat-file "$type" "$blob" | without_versions | sha256) || return 1
        fi
        printf '%s %s %s\n' "$mode" "$blob" "$path"
    done <<<"$listing" | sha256
}

# The run that passed with this key, if any. The artifact must come from this
# repository's own branches: a fork's pull request can upload one of any name.
passed_run() {
    gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=tests-passed-$1&per_page=100" \
        --jq '[.artifacts[] | select(.expired | not)
               | select(.workflow_run.head_repository_id == .workflow_run.repository_id)
               | .workflow_run.id] | first // empty'
}

# A pull request merged before its run ended leaves that run in the queue, ahead
# of the one for main, testing what nobody will read.
cancel_merged_pull_requests() {
    local sha id
    for sha in $(gh api "repos/$GITHUB_REPOSITORY/commits/$GITHUB_SHA/pulls" \
            --jq '.[] | select(.merged_at != null) | .head.sha'); do
        for id in $(gh api "repos/$GITHUB_REPOSITORY/actions/runs?head_sha=$sha&event=pull_request&per_page=100" \
                --jq '.workflow_runs[] | select(.path == ".github/workflows/ci.yml" and .status != "completed") | .id'); do
            echo "Cancelling run $id, for a pull request that is merged"
            gh api -X POST "repos/$GITHUB_REPOSITORY/actions/runs/$id/cancel" >/dev/null || true
        done
    done
}

decide() {
    local key="" run=true why="this app code has not passed yet" id=""
    if [[ "${GITHUB_EVENT_NAME:-}" == push ]]; then
        cancel_merged_pull_requests || echo "Could not look for leftover pull request runs"
    fi
    if ! key=$(code_key HEAD) || [[ ! "$key" =~ ^[0-9a-f]{64}$ ]]; then
        key=""; why="the app code's key could not be worked out"
    elif [[ "${GITHUB_EVENT_NAME:-}" == workflow_dispatch ]]; then
        why="the run was started by hand"
    elif ! id=$(passed_run "$key"); then
        why="GitHub could not be asked about earlier runs"
    elif [[ "$id" =~ ^[0-9]+$ ]]; then
        run=false; why="the same app code passed in $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$id"
    fi
    printf 'key=%s\nrun=%s\n' "$key" "$run" >>"$GITHUB_OUTPUT"
    if [[ $run == true ]]; then why="Running the Mac tests: $why."; else why="Skipping the Mac tests: $why."; fi
    echo "$why"
    echo "$why" >>"${GITHUB_STEP_SUMMARY:-/dev/null}"
}

case "${1:-}" in
    key) code_key "${2:-HEAD}" ;;
    decide) decide ;;
    *) echo "Usage: $0 key [<commit>] | decide" >&2; exit 2 ;;
esac
