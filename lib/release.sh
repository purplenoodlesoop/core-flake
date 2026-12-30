# Publishes a release: what is built, signed where it has to be, takes the place of what is on GitHub.
#
#   release.sh                    all of it
#   release.sh files <folder>     only build and sign this system's files
#   release.sh publish <folder>   only publish what lies there, from any system
#
# KEPT may name the folder that `ci` kept what it built in (modules/ci.sh), and nothing of that is built again.
# With KEPT_BY, the run that it is from, it has to be there.
# RELEASE is the part's name, ON "main", "tag" or "hand", and MADE what the files are made of.
set -euo pipefail

sign() {
  if [ -z "${SIGNING:-}" ]; then
    echo "$RELEASE: SIGNING is not set; it names the folder with keystore.jks and password" >&2
    return 1
  fi
  for file in keystore.jks password; do
    if [ ! -f "$SIGNING/$file" ]; then
      echo "$RELEASE: the folder that SIGNING names has no $file" >&2
      return 1
    fi
  done
  apksigner sign --ks "$SIGNING/keystore.jks" --ks-pass "file:$SIGNING/password" --out "$2" "$1"
  apksigner verify --print-certs "$2"
  rm -f "$2.idsig"
}

files() {
  local built options=()
  if [ -n "${KEPT_BY:-}" ] && [ ! -e "$KEPT/nix-cache-info" ]; then
    echo "$RELEASE: the run $KEPT_BY left nothing in $KEPT, where the APK should be" >&2
    return 1
  fi
  if [ -e "${KEPT:-none}/nix-cache-info" ]; then
    options=(--option extra-substituters "file://$KEPT?trusted=true&priority=10 file://$KEPT-settled?trusted=true&priority=10")
  fi
  built=$(nix build --accept-flake-config "${options[@]}" --no-link --print-out-paths --print-build-logs ".#releases.$RELEASE")
  mkdir -p "$1"
  for file in "$built"/*; do
    case $file in
      *.apk) sign "$file" "$1/$(basename "$file")" ;;
      *) install -m 644 "$file" "$1/" ;;
    esac
  done
}

commit() { echo "${GITHUB_SHA:-$(git rev-parse HEAD)}"; }

# What phones and people fetch from stays there the whole time: the new files come before the old go,
# and the note of what they are made of comes last, so that a run that broke off is made up for.
replace() {
  local notes="Built from $(commit).

made of $MADE"
  if gh release view "$RELEASE" >/dev/null 2>&1; then
    gh release upload "$RELEASE" "$1"/* --clobber
    # Whoever publishes by hand may have put more there by hand.
    if [ "$ON" = main ]; then
      gh release view "$RELEASE" --json assets --jq '.assets[].name' | while read -r old; do
        [ -e "$1/$old" ] || gh release delete-asset "$RELEASE" "$old" --yes
      done
    fi
    gh api --method PATCH "repos/{owner}/{repo}/git/refs/tags/$RELEASE" -f sha="$(commit)" -F force=true --silent
    gh release edit "$RELEASE" --notes "$notes"
  else
    gh release create "$RELEASE" "$1"/* --title "$RELEASE" --notes "$notes" --target "$(commit)" --latest=false
  fi
}

publish() {
  : "${GH_TOKEN:?$RELEASE needs GH_TOKEN, which may write to the repository}"
  if [ "$ON" != tag ]; then
    replace "$1"
  else
    (cd "$1" && rm -f SHA256SUMS && sha256sum -- * >../SHA256SUMS && mv ../SHA256SUMS .)
    # As in v1.2.0-beta.
    local early=()
    case ${GITHUB_REF_NAME:?the tag} in *-*) early=(--prerelease) ;; esac
    gh release create "$GITHUB_REF_NAME" "$1"/* --verify-tag --generate-notes "${early[@]}"
  fi
}

needless() {
  [ "$ON" != tag ] || return 1
  if [ "$(gh release view "$RELEASE" --json body --jq .body 2>/dev/null | grep '^made of ' || true)" = "made of $MADE" ]; then
    echo "$RELEASE is made of the same as before: nothing to publish."
  elif [ -n "${GITHUB_SHA:-}" ] && [ "$(gh api 'repos/{owner}/{repo}/commits/'"${GITHUB_REF_NAME:-main}" --jq .sha)" != "$GITHUB_SHA" ]; then
    echo "There is a newer commit, which publishes $RELEASE."
  else
    return 1
  fi
}

case ${1:-} in
  files) files "$2" ;;
  publish) publish "$2" ;;
  "")
    : "${GH_TOKEN:?$RELEASE needs GH_TOKEN, which may write to the repository}"
    if needless; then exit; fi
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    files "$work/files"
    publish "$work/files"
    ;;
  *)
    echo "$RELEASE [files <folder> | publish <folder>]" >&2
    exit 2
    ;;
esac
