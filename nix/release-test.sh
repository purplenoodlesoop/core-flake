# Runs release.sh against a stand-in for GitHub: a folder with the release's files, its note and the
# newest commit of main.
set -euo pipefail
script=$1
export GITHUB=$PWD/github RELEASE=latest ON=main MADE=one GH_TOKEN=none GITHUB_SHA=first
mkdir -p bin "$GITHUB" built keys
echo first >"$GITHUB/main"

cat >bin/nix <<'END'
#!/bin/sh
echo "$BUILT"
END
cat >bin/gh <<'END'
#!/bin/sh
case "$1 $2" in
  "release view")
    [ -e "$GITHUB/note" ] || exit 1
    case "$*" in
      *assets*) ls "$GITHUB/files" ;;
      *body*) cat "$GITHUB/note" ;;
    esac ;;
  "release create")
    mkdir "$GITHUB/files"
    while [ $# != 0 ]; do
      case $1 in
        */*) cp "$1" "$GITHUB/files/" ;;
        --notes) echo "$2" >"$GITHUB/note" ;;
        --prerelease) touch "$GITHUB/early" ;;
      esac
      shift
    done
    [ -e "$GITHUB/note" ] || echo generated >"$GITHUB/note" ;;
  "release upload") for file in "$@"; do case $file in */*) cp "$file" "$GITHUB/files/" ;; esac; done ;;
  "release delete-asset") rm "$GITHUB/files/$4" ;;
  "release edit") echo "$5" >"$GITHUB/note" ;;
  "api --method") echo "$*" | grep -o "sha=.*" >"$GITHUB/tag" ;;
  "api repos/{owner}/{repo}/commits/main") cat "$GITHUB/main" ;;
  *) echo "gh $* is not known" >&2; exit 1 ;;
esac
END
chmod +x bin/*
# What Nix built has no interpreter but this one.
sed -i "1s|.*|#!$(command -v sh)|" bin/*
export PATH=$PWD/bin:$PATH BUILT=$PWD/built

fails() {
  if bash "$script" >said 2>&1; then
    echo "it went through, without: $1"
    exit 1
  fi
  grep -q "$1" said || { cat said; exit 1; }
  [ ! -e "$GITHUB/note" ]
}

echo text >built/notes.txt
bash "$script"
[ "$(ls "$GITHUB/files")" = notes.txt ]
grep -x "made of one" "$GITHUB/note"

# The same is not published again.
rm "$GITHUB/files/notes.txt"
bash "$script" | grep "nothing to publish"
[ ! -e "$GITHUB/files/notes.txt" ]

# An older commit leaves it to the newer one.
export MADE=two
echo second >"$GITHUB/main"
bash "$script" | grep "newer commit"

# What is not part of it any more goes.
export GITHUB_SHA=second
mv built/notes.txt built/other.txt
echo text >"$GITHUB/files/notes.txt"
bash "$script"
[ "$(ls "$GITHUB/files")" = other.txt ]
grep -x "made of two" "$GITHUB/note"
grep -x "sha=second.*" "$GITHUB/tag"

# By hand, the others stay, and the same is not published again either.
export MADE=by-hand
echo text >"$GITHUB/files/notes.txt"
ON=hand bash "$script"
[ "$(ls "$GITHUB/files" | tr '\n' ' ')" = "notes.txt other.txt " ]
ON=hand bash "$script" | grep "nothing to publish"

# The files of a tag, from two systems.
rm -r "$GITHUB/files" "$GITHUB/note"
mkdir collected
bash "$script" files collected
echo mac >collected/mac.txt
ON=tag GITHUB_REF_NAME=v1 bash "$script" publish collected
[ "$(ls "$GITHUB/files" | tr '\n' ' ')" = "SHA256SUMS mac.txt other.txt " ]
[ ! -e "$GITHUB/early" ]
rm -r "$GITHUB/files"
ON=tag GITHUB_REF_NAME=v2-beta bash "$script" publish collected
[ -e "$GITHUB/early" ]
(cd "$GITHUB/files" && sha256sum --check SHA256SUMS)
rm -r "$GITHUB"/files "$GITHUB"/note

# No APK goes out without a signature.
if [ -n "${APK:-}" ]; then
  rm built/*
  cp "$APK" built/app.apk
  export MADE=three
  fails "SIGNING is not set"
  export SIGNING=$PWD/keys
  fails "has no keystore.jks"
  keytool -genkeypair -keystore keys/keystore.jks -storetype JKS -storepass check-password \
    -keypass check-password -alias check -keyalg RSA -keysize 2048 -validity 1 -dname CN=check
  fails "has no password"
  printf check-password >keys/password
  bash "$script"
  apksigner verify --print-certs "$GITHUB/files/app.apk" | grep "CN=check"
fi
