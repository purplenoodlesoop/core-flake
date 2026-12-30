# ci <part> <directory> [all parts, as JSON]
#
# The directory is a binary cache that CI keeps between runs. It gets everything that was built here and
# that no public cache has: the results of the checks, and what they were made of. A check whose
# inputs did not change is in there and does not run again.
#
# Beside it, in <directory>-settled, lies what has outlived a change of something else, and what was only
# fetched. That is most of it, so that CI saves little after a run.
set -euo pipefail
part=$1
mkdir -p "$2" "$2-settled"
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
substituters=()
for from in "$dir" "$dir-settled"; do
  if [ -e "$from/nix-cache-info" ]; then
    # Signed by nobody: the directory is as trusted as the checkout.
    substituters+=("file://$from?trusted=true&priority=10")
  fi
done
if [ "${#substituters[@]}" != 0 ]; then
  options+=(--option extra-substituters "${substituters[*]}")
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
    | select(.deriver != null and (.signatures // [] | length) == 0 and .narSize < $most)' >"$work/all"

# `nix copy` would bring along all that a path refers to, gigabytes that the public caches have. So each
# path is put into the cache alone, as https://nix.dev/manual/nix/latest/protocols/binary-cache says.
keep() {
  local path hash dir=$2
  path=$(jq -r .path <<<"$1")
  hash=$(basename "$path" | cut -d- -f1)
  nix-store --dump "$path" | zstd -q -f -3 -o "$dir/nar/$hash.nar.zst"
  jq -r --arg url "nar/$hash.nar.zst" '
    def name: ltrimstr("/nix/store/");
    "StorePath: \(.path)", "URL: \($url)", "Compression: zstd", "NarHash: \(.narHash)", "NarSize: \(.narSize)",
    "References: \(.references | map(name) | join(" "))", "Deriver: \(.deriver | name)",
    (.ca | values | "CA: \(.)")' <<<"$1" >"$work/$hash.narinfo"
  mv "$work/$hash.narinfo" "$dir/"
}
export -f keep
export work

hashes='s|^/nix/store/\([^-]*\)-.*|\1|'
sed "$hashes" "$work/named" | sort -u >"$work/wanted"

names() { find "$1" -maxdepth 1 -name '*.narinfo' -printf '%f\n' | sed 's/\.narinfo$//' | sort; }

# keepAll <directory> <name for GitHub>: puts what $work/built lists into the directory, and takes out what
# nobody wants any more. Without anything new it stays as it is, and need not be saved.
keepAll() {
  local dir=$1
  mkdir -p "$dir/nar"
  printf 'StoreDir: /nix/store\nWantMassQuery: 1\nPriority: 10\n' >"$dir/nix-cache-info"
  names "$dir" >"$work/had"
  jq -r .path "$work/built" | sed "$hashes" | sort | comm -23 - "$work/had" >"$work/new"
  if [ -s "$work/new" ]; then
    # By its own name: one that is there already may refer to it.
    jq -c --rawfile new "$work/new" '
      ($new | split("\n")) as $new
      | select(.path | ltrimstr("/nix/store/") | split("-")[0] | IN($new[]))' "$work/built" | tr '\n' '\0' |
      xargs -0 -P "$(nproc)" -I{} bash -euo pipefail -c 'keep "$1" "$2"' - {} "$dir"
    comm -23 "$work/had" "$work/wanted" | sed "s|.*|$dir/&.narinfo|" | xargs -r rm -f
    sed -n 's|^URL: ||p' "$dir"/*.narinfo | sort >"$work/files"
    (cd "$dir" && find nar -type f | sort) | comm -23 - "$work/files" | sed "s|^|$dir/|" | xargs -r rm -f
    if [ -n "${GITHUB_OUTPUT:-}" ]; then
      echo "$2=true" >>"$GITHUB_OUTPUT"
    fi
  fi
  echo "Kept, $2: $(wc -l <"$work/new") new of $(wc -l <"$work/built"), $(du -sh "$dir" | cut -f1) in all."
}

# split <lines of settled hashes> <+ or ->: what $work/all has of them, or besides them.
split() {
  jq -c --rawfile settled "$1" --arg which "$2" '
    ($settled | split("\n")) as $settled
    | (.path | ltrimstr("/nix/store/") | split("-")[0]) as $hash
    | select((.ca != null or ($settled | index($hash)) != null) == ($which == "+"))' "$work/all" >"$work/built"
}

names "$dir" >"$work/before"
names "$dir-settled" >"$work/settled"
split "$work/settled" -
if jq -r .path "$work/built" | sed "$hashes" | sort | comm -23 - "$work/before" | grep -q .; then
  sort -u "$work/before" "$work/settled" >"$work/outlived"
  split "$work/outlived" +
  keepAll "$dir-settled" settled
  names "$dir-settled" >"$work/settled"
  comm -23 "$work/wanted" "$work/settled" >"$work/rest"
  mv "$work/rest" "$work/wanted"
  split "$work/settled" -
  keepAll "$dir" new
else
  split "$work/settled" +
  keepAll "$dir-settled" settled
fi
exit "$status"
