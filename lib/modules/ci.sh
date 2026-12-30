# ci <part> <directory> [all parts, as JSON] [another such directory, which is only read]
# ci known <part> [all parts, as JSON]
# ci kept <part>
#
# `known` asks whether this very derivation of the part has passed already, on whatever branch, and tells the
# next steps: `key` is the derivation, `by` the run that it passed in, if any, and `at` the directory for what
# the part keeps. `kept` is for a release: `by` is the run that has what the part built, and there has to be one.
#
# The directory is a binary cache that CI keeps between runs. It gets everything that was built here and
# that no public cache has: the results of the checks, and what they were made of. A check whose
# inputs did not change is in there and does not run again.
#
# Beside it, in <directory>-settled, lies what has outlived a change of something else, and what was only
# fetched. That is most of it, so that CI saves little after a run.
set -euo pipefail

is_machine() { jq -en --argjson all "${MACHINES:-[]}" --arg part "$1" '$all | index($part) != null' >/dev/null; }
tell() {
  echo "$1"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "$1" >>"$GITHUB_OUTPUT"; fi
}

if [ -n "${3:-}" ] && ! jq -en --argjson has "$PARTS" --argjson runs "$3" '($has | sort) == ($runs | sort)' >/dev/null; then
  echo "The workflow runs the parts $3, and the flake has $PARTS." >&2
  exit 1
fi

# passed <key> <jq condition>: the newest run that has passed with this key and meets the condition.
passed() {
  # A fork can leave artifacts too, and is not believed.
  printf 'header = "Authorization: Bearer %s"' "$GH_TOKEN" |
    curl -sSf --retry 3 --max-time 30 -K - \
      "$GITHUB_API_URL/repos/$GITHUB_REPOSITORY/actions/artifacts?name=kept-$1&per_page=100" |
    jq -r --arg run "${GITHUB_RUN_ID:-}" "[.artifacts[] | select(.expired | not) | .workflow_run
      | select(.head_repository_id == .repository_id) | .id | select($2)] | first // \"\""
}

if [ "$1" = known ] || [ "$1" = kept ]; then
  part=$2
  drv=$(nix eval --accept-flake-config --raw ".#ci.$SYSTEM.$part.drvPath")
  key=$(basename "$drv" | cut -d- -f1)
  by=""
  # A tag, and a run that somebody starts, take no other run's word: there everything is checked.
  asks=false
  if [ "${GITHUB_REF_TYPE:-}" = branch ] && [ "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ]; then asks=true; fi
  if [ "$1" = kept ]; then
    # What this run built itself comes first, and for a tag there is nothing else.
    by=$(passed "$key" '(. | tostring) == $run')
    if [ -z "$by" ] && [ "$asks" = true ]; then by=$(passed "$key" true); fi
    if [ -z "$by" ]; then
      echo "No run has kept what $part ($key) is, although it has just passed." >&2
      exit 1
    fi
  elif [ "$asks" = true ] && [ "${ASK:-true}" = true ]; then
    by=$(passed "$key" true) || {
      echo "GitHub does not say what has passed, so it is checked." >&2
      by=""
    }
  fi
  tell "key=$key"
  tell "by=$by"
  if is_machine "$part"; then
    tell "machines=true"
    tell "at=~/results"
    # There the machines are started again, also where nothing changed.
    if [ "$asks" = false ]; then tell "again=true"; fi
  else
    tell "at=~/built"
  fi
  exit 0
fi

part=$1
mkdir -p "$2" "$2-settled"
dir=$(cd "$2" && pwd)
# What is larger is quicker to make again than to carry around.
most=$((300 * 1024 * 1024))

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
target=".#ci.$SYSTEM.$part"
# A machine that starts empty fetches hundreds of small paths first.
options=(--accept-flake-config --option max-substitution-jobs 64 --option http-connections 64)
substituters=()
places=("$dir" "$dir-settled")
if [ -d "${4:-}" ] && [ "$(cd "$4" && pwd)" != "$dir" ]; then
  more=$(cd "$4" && pwd)
  places+=("$more" "$more-settled")
fi
for from in "${places[@]}"; do
  if [ -e "$from/nix-cache-info" ]; then
    # Signed by nobody: the directory is as trusted as the checkout.
    substituters+=("file://$from?trusted=true&priority=10")
  fi
done

status=0
if is_machine "$part"; then
  # First all that the tests need, on all processors, and then one test after another: each is several
  # machines, what they do is timed, and with a dozen starting at once some did not start.
  drv=$(nix eval --accept-flake-config --raw "$target.drvPath")
  # Given to a derivation, the flake's own caches are not used.
  caches=$(nix eval --json --file flake.nix nixConfig 2>/dev/null || echo '{}')
  substituters+=($(jq -r '.["extra-substituters"] // [] | .[]' <<<"$caches"))
  options+=(
    --option extra-trusted-public-keys "$(jq -r '.["extra-trusted-public-keys"] // [] | join(" ")' <<<"$caches")"
    --option extra-substituters "${substituters[*]}"
  )
  nix-store --query --references "$drv" | grep -- '-vm-test-run-.*\.drv$' >"$work/tests"
  while read -r test; do
    hash=$(basename "$(nix-store --query --outputs "$test")" | cut -d- -f1)
    [ -e "$dir/$hash.narinfo" ] || [ -e "$dir-settled/$hash.narinfo" ] || echo "$test"
  done <"$work/tests" >"$work/due"
  if [ -s "$work/due" ]; then
    xargs nix-store --query --references <"$work/due" | grep '\.drv$' | sort -u | sed 's/$/^*/' |
      xargs nix build --no-link --keep-going --print-build-logs "${options[@]}" || status=$?
  fi
  if [ "$status" = 0 ]; then
    nix build --no-link --keep-going --print-build-logs --max-jobs 1 "${options[@]}" "$drv^*" || status=$?
  fi
else
  if [ "${#substituters[@]}" != 0 ]; then
    options+=(--option extra-substituters "${substituters[*]}")
  fi
  nix build --no-link --keep-going --print-build-logs "${options[@]}" "$target" || status=$?
fi

# All that the part can be made of. A failed check does not keep the others from being kept.
nix path-info --accept-flake-config --derivation --recursive "$target" >"$work/closure"
{
  grep -v '\.drv$' "$work/closure" || true
  grep '\.drv$' "$work/closure" | xargs nix-store --query --outputs
} | sort -u >"$work/named"
if is_machine "$part"; then
  # What the machines are made of is in the directory of the job `checks`, or is made in a moment.
  xargs nix-store --query --outputs <"$work/tests" | sort -u >"$work/named"
fi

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
