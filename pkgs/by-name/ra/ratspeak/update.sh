#!/usr/bin/env nix-shell
#!nix-shell -i bash --pure --keep GITHUB_TOKEN --keep RATSPEAK_TAG -p nix git curl cacert jq

# Update ratspeak and ratspeak-core to the latest Ratspeak release.
#
# release/dependency-set.json at a Ratspeak release tag names the Ratspeak Core
# release and the commits of the protocol crates that release builds from, so
# both packages and all their pins move together.
set -euo pipefail
cd "$(dirname "$0")"

app=package.nix
core=../ratspeak-core/package.nix
nixpkgs=$(git rev-parse --show-toplevel)
# Both packages are unfree.
export NIXPKGS_ALLOW_UNFREE=1

github_api() {
    curl -sfL -H "Accept: application/vnd.github+json" \
        ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} \
        "https://api.github.com/$1"
}

dependency_set() {
    curl -sfL "https://raw.githubusercontent.com/ratspeak/$1/$2/release/dependency-set.json"
}

# Commits of the protocol crates, one "name commit" pair per line.
sibling_pins() {
    jq -r '.components[] | select(.id != "ratspeak-core") | "\(.name) \(.commit)"' | sort
}

prefetch() {
    nix --extra-experimental-features 'nix-command flakes' \
        flake prefetch --json "github:ratspeak/$1/$2" | jq -r .hash
}

# Replace the cargoHash matching a sed pattern with the one its vendor
# derivation reports. The first build fails on purpose, so it must not trip
# set -e.
update_cargo_hash() {
    local file=$1 pattern=$2 attr=$3 fake log hash
    fake="sha256-$(printf 'A%.0s' {1..43})="
    sed -i -E "s|$pattern\".*\";|\1\"$fake\";|" "$file"
    log=$(nix-build "$nixpkgs" -A "$attr.cargoDeps" --no-out-link 2>&1 || true)
    hash=$(printf '%s\n' "$log" | sed -nE 's/^ *got: *(sha256-.*)$/\1/p' | head -1)
    if [ -z "$hash" ]; then
        echo "error: could not extract the cargoHash of $attr" >&2
        exit 1
    fi
    sed -i -E "s|$pattern\".*\";|\1\"$hash\";|" "$file"
}

current=$(sed -nE 's/^  version = "([^"]+)";$/\1/p' "$app")
# releases/latest skips pre-releases (rc tags) on purpose.
tag=${RATSPEAK_TAG:-$(github_api repos/ratspeak/Ratspeak/releases/latest | jq -r .tag_name)}
new=${tag#v}

if [ "$new" = "$current" ] && [ -z "${RATSPEAK_TAG:-}" ]; then
    echo "ratspeak is up to date ($current)"
    exit 0
fi

pins=$(dependency_set Ratspeak "$tag")
core_version=$(jq -r '.components[] | select(.id == "ratspeak-core") | .version' <<<"$pins")
core_commit=$(jq -r '.components[] | select(.id == "ratspeak-core") | .commit' <<<"$pins")
core_tag=v$core_version

# ratspeak-core is packaged from its own release tag.
tagged=$(github_api "repos/ratspeak/ratspeak-core/commits/$core_tag" | jq -r .sha)
if [ "$tagged" != "$core_commit" ]; then
    echo "error: ratspeak $new pins ratspeak-core $core_commit, which is not $core_tag ($tagged)" >&2
    exit 1
fi

# Both packages build against one set of protocol crates.
siblings=$(sibling_pins <<<"$pins")
if [ "$siblings" != "$(dependency_set ratspeak-core "$core_tag" | sibling_pins)" ]; then
    echo "error: ratspeak $new and ratspeak-core $core_version pin different protocol crates" >&2
    exit 1
fi

echo "updating ratspeak $current -> $new, ratspeak-core -> $core_version"

sed -i -E "s|^(  version = )\"[^\"]+\";|\1\"$new\";|" "$app"
sed -i "/repo = \"Ratspeak\";/,/hash = / s|hash = \".*\";|hash = \"$(prefetch Ratspeak "$tag")\";|" "$app"

sed -i -E "s|^(  version = )\"[^\"]+\";|\1\"$core_version\";|" "$core"
sed -i "/repo = \"ratspeak-core\";/,/hash = / s|hash = \".*\";|hash = \"$(prefetch ratspeak-core "$core_tag")\";|" "$core"

while read -r repo rev; do
    echo "  $repo -> $rev"
    sed -i \
        -e "/repo = \"$repo\";/,/hash = / s|rev = \".*\";|rev = \"$rev\";|" \
        -e "/repo = \"$repo\";/,/hash = / s|hash = \".*\";|hash = \"$(prefetch "$repo" "$rev")\";|" \
        "$core"
done <<<"$siblings"

# The host and the app are separate Cargo workspaces of ratspeak-core, told
# apart here by their indentation.
update_cargo_hash "$core" '^(    cargoHash = )' ratspeak-core.host
update_cargo_hash "$core" '^(  cargoHash = )' ratspeak-core
update_cargo_hash "$app" '^(  cargoHash = )' ratspeak

echo "verifying build..."
nix-build "$nixpkgs" -A ratspeak --no-out-link
echo "ratspeak updated to $new, ratspeak-core to $core_version"
