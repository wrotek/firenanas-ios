#!/bin/sh
# Prints the desktop Firefox commit to cite, checks that the clone is complete and
# unmodified, and compares the application-services versions of desktop and iOS.
# Usage: reference-status.sh [path to the desktop clone, default ~/dev/firefox]

firefox=${1:-$HOME/dev/firefox}
shown=$(printf '%s' "$firefox" | sed "s|^$HOME|~|")
ios=$(cd "$(dirname "$0")/../../../.." && pwd)
moz_yaml=third_party/application-services/moz.yaml

if ! git -C "$firefox" rev-parse --git-dir >/dev/null 2>&1; then
    echo "No git clone at $shown. Clone it in the VM:"
    echo "  git clone --branch main --single-branch https://github.com/mozilla-firefox/firefox.git $firefox"
    exit 1
fi
gitdir=$(git -C "$firefox" rev-parse --absolute-git-dir)

echo "Desktop: $(git -C "$firefox" log -1 --format='%h, committed %cd: %s' --date=short)"
echo "Cite as: $shown at $(git -C "$firefox" rev-parse --short=10 HEAD)"

age=$(( ($(date +%s) - $(git -C "$firefox" log -1 --format=%ct)) / 86400 ))
if [ "$age" -gt 14 ]; then
    echo "Note: the checkout is $age days old. Offer the user an update (git -C $shown pull --ff-only); it is a large fetch."
fi

if [ -e "$gitdir/index.lock" ]; then
    echo "Problem: $gitdir/index.lock exists. A git command is running in this clone (in the VM or on the host) or was killed. Remove the lock only when none is running."
elif [ ! -e "$gitdir/index" ]; then
    echo "Problem: the clone has no index, so its checkout never finished. With no git running in the VM or on the host, finish it with: git -C $shown reset --hard -q HEAD"
else
    changes=$(git -C "$firefox" status --porcelain --untracked-files=no | wc -l | tr -d ' ')
    if [ "$changes" -eq 0 ]; then
        echo "Checkout: complete and unmodified."
    else
        echo "Problem: tracked files changed or missing: $changes (git -C $shown status). The clone should stay unmodified; ask the user before discarding anything."
    fi
fi

desktop_as=$(git -C "$firefox" show "HEAD:${moz_yaml}" 2>/dev/null |
    sed -n 's/^ *release: *\([0-9a-f]\{10\}\)[0-9a-f]* (\([^)]*\)).*/\1 from \2/p' | head -1)
echo "application-services in desktop: ${desktop_as:-unknown} ($moz_yaml)"

ios_version=$(sed -n 's/.*application-services\.v2\.swift\.\([0-9.]*\)\/.*/\1/p' "$ios/MozillaRustComponents/Package.swift" 2>/dev/null | head -1)
ios_time=$(printf '%s\n' "$ios_version" |
    sed -n 's/^[0-9]*\.\([0-9]\{4\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)$/\1-\2-\3T\4:\5:\6Z/p')
if [ -z "$ios_time" ]; then
    echo "application-services on iOS: ${ios_version:-unknown} (MozillaRustComponents/Package.swift); its build time is unknown."
    exit 0
fi
echo "application-services on iOS: $ios_version, nightly built $ios_time (MozillaRustComponents/Package.swift)"

match=$(git -C "$firefox" log --format=%h -60 -- "$moz_yaml" | while read -r commit; do
    git -C "$firefox" show "${commit}:${moz_yaml}" |
        sed -n "s/^ *release: *\([0-9a-f]\{10\}\)[0-9a-f]* (\([^)]*\)).*/${commit} \1 \2/p" | head -1
done | awk -v t="$ios_time" '!found && $3 <= t { print; found = 1 }')

if [ -z "$match" ]; then
    echo "None of the last 60 desktop snapshots of application-services predates the iOS build."
    exit 0
fi
set -- $match
if [ "$1" = "$(git -C "$firefox" log -1 --format=%h -- "$moz_yaml")" ]; then
    echo "Desktop's newest snapshot predates the iOS build, so iOS may have Rust changes the clone lacks. Pull the clone (ask first) or check github.com/mozilla/application-services."
else
    echo "Closest desktop snapshot at or before the iOS build: commit $1 (application-services $2 from $3)."
    echo "  Read that version: git -C $shown show $1:third_party/application-services/components/<name>/src/<file>"
    echo "  Changes since:     git -C $shown log --oneline $1..HEAD -- third_party/application-services/components/<name>"
fi
