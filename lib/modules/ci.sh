# ci <part> <directory> [all parts, as JSON]
#
# The directory is a binary cache that CI keeps between runs. It gets everything that was built here and
# that no public cache has: the results of the checks, and what they were made of. A check whose
# inputs did not change is in there and does not run again.
set -euo pipefail
part=$1
mkdir -p "$2"
dir=$(cd "$2" && pwd)
# What is larger is quicker to make again than to carry around.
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
# The release build of a large program takes gigabytes: one side by side for every six that the machine has.
if [[ " ${LARGE:-} " == *" $part "* ]] && [ -e /proc/meminfo ]; then
  room=$(($(sed -n 's/^MemTotal: *\([0-9]*\) kB$/\1/p' /proc/meminfo) / 1024 / 1024 / 6))
  options+=(--max-jobs $((room < 1 ? 1 : room < $(nproc) ? room : $(nproc))))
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
  xargs nix path-info --json --json-format 1 |
  jq -c --argjson most "$most" '
    to_entries[] | .value + {path: .key}
    | select(.deriver != null and (.signatures // [] | length) == 0 and .narSize < $most)' >"$work/built"

# `nix copy` would bring along all that a path refers to, gigabytes that the public caches have. So each
# path is put into the cache alone, as https://nix.dev/manual/nix/latest/protocols/binary-cache says.
keep() {
  local path hash
  path=$(jq -r .path <<<"$1")
  hash=$(basename "$path" | cut -d- -f1)
  nix-store --dump "$path" | zstd -q -3 -o "$dir/nar/$hash.nar.zst"
  jq -r --arg url "nar/$hash.nar.zst" '
    def name: ltrimstr("/nix/store/");
    "StorePath: \(.path)", "URL: \($url)", "Compression: zstd", "NarHash: \(.narHash)", "NarSize: \(.narSize)",
    "References: \(.references | map(name) | join(" "))", "Deriver: \(.deriver | name)",
    (.ca | values | "CA: \(.)")' <<<"$1" >"$work/$hash.narinfo"
  mv "$work/$hash.narinfo" "$dir/"
}
export -f keep
export dir work

mkdir -p "$dir/nar"
printf 'StoreDir: /nix/store\nWantMassQuery: 1\nPriority: 10\n' >"$dir/nix-cache-info"
hashes='s|^/nix/store/\([^-]*\)-.*|\1|'
sed "$hashes" "$work/named" | sort -u >"$work/wanted"
find "$dir" -maxdepth 1 -name '*.narinfo' -printf '%f\n' | sed 's/\.narinfo$//' | sort >"$work/had"
jq -r .path "$work/built" | sed "$hashes" | sort | comm -23 - "$work/had" >"$work/new"
# Only what is new makes the directory worth saving.
if [ -s "$work/new" ]; then
  grep -F -f "$work/new" "$work/built" | tr '\n' '\0' | xargs -0 -P "$(nproc)" -I{} bash -euo pipefail -c 'keep "$1"' - {}
  comm -23 "$work/had" "$work/wanted" | sed "s|.*|$dir/&.narinfo|" | xargs -r rm -f
  sed -n 's|^URL: ||p' "$dir"/*.narinfo | sort >"$work/files"
  (cd "$dir" && find nar -type f | sort) | comm -23 - "$work/files" | sed "s|^|$dir/|" | xargs -r rm -f
fi
echo "Kept: $(wc -l <"$work/new") new of $(wc -l <"$work/built") built, $(du -sh "$dir" | cut -f1) in all."
if [ -n "${GITHUB_OUTPUT:-}" ] && [ -s "$work/new" ]; then
  echo "new=true" >>"$GITHUB_OUTPUT"
fi
exit "$status"
