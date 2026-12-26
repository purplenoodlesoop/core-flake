# ci <part> <directory> [all parts, as JSON]
#
# The directory is a binary cache that CI keeps between runs. It gets everything that was built here and
# that no public cache has: the results of the checks, and what they were made of. A check whose
# inputs did not change is in there and does not run again.
set -euo pipefail
part=$1
mkdir -p "$2"
dir=$(cd "$2" && pwd)
# Larger ones are quicker to put together again than to carry around.
most=$((300 * 1024 * 1024))

if [ -n "${3:-}" ] && ! jq -en --argjson has "$PARTS" --argjson runs "$3" '($has | sort) == ($runs | sort)' >/dev/null; then
  echo "The workflow runs the parts $3, and the flake has $PARTS." >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
target=".#ci.$SYSTEM.$part"
# A machine that starts empty fetches hundreds of small paths first.
options=(--accept-flake-config --option max-substitution-jobs 64 --option http-connections 64)
if [ -e "$dir/nix-cache-info" ]; then
  # Signed by nobody: the directory is as trusted as the checkout.
  options+=(--option extra-substituters "file://$dir?trusted=true&priority=10")
fi

status=0
nix build --no-link --keep-going --print-build-logs "${options[@]}" "$target" || status=$?

# All that the part can be made of. A failed check does not keep the others from being kept.
nix path-info --accept-flake-config --derivation --recursive "$target" >"$work/closure"
{
  grep -v '\.drv$' "$work/closure" || true
  grep '\.drv$' "$work/closure" | xargs nix-store --query --outputs
} | sort -u >"$work/named"

xargs nix-store --check-validity --print-invalid <"$work/named" | sort >"$work/absent"
comm -23 "$work/named" "$work/absent" |
  xargs nix path-info --json --json-format 1 --closure-size |
  jq -r --argjson most "$most" '
    (.info? // .) | to_entries[]
    | select(.value.deriver != null and (.value.signatures // [] | length) == 0 and .value.closureSize < $most)
    | .key | if startswith("/") then . else "/nix/store/" + . end' |
  sort -u >"$work/built"

# Only what is new makes the directory worth saving.
sed 's|^/nix/store/\([^-]*\)-.*|\1|' "$work/named" | sort -u >"$work/wanted"
find "$dir" -maxdepth 1 -name '*.narinfo' -printf '%f\n' | sed 's/\.narinfo$//' | sort >"$work/had"
sed 's|^/nix/store/\([^-]*\)-.*|\1|' "$work/built" | sort | comm -23 - "$work/had" >"$work/new"
if [ -s "$work/new" ]; then
  xargs nix copy --no-check-sigs --to "file://$dir?compression=zstd&parallel-compression=true" <"$work/built"
  comm -23 "$work/had" "$work/wanted" | sed "s|.*|$dir/&.narinfo|" | xargs -r rm -f
  sed -n 's|^URL: ||p' "$dir"/*.narinfo | sort >"$work/files"
  (cd "$dir" && find nar -type f | sort) | comm -23 - "$work/files" | sed "s|^|$dir/|" | xargs -r rm -f
fi
echo "Kept: $(wc -l <"$work/new") new of $(wc -l <"$work/built") built, $(du -sh "$dir" | cut -f1) in all."
if [ -n "${GITHUB_OUTPUT:-}" ] && [ -s "$work/new" ]; then
  echo "new=true" >>"$GITHUB_OUTPUT"
fi
exit "$status"
