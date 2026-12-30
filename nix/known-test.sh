# known-test.sh <ci.sh>: whose word is taken for what has passed already.
set -euo pipefail
script=$1
mkdir bin
cat >bin/nix <<'END'
#!/bin/sh
printf /nix/store/0123abcd-ci-machines.drv
END
cat >bin/curl <<'END'
#!/bin/sh
cat >/dev/null
echo asked >>asked
[ -e answer ] && cat answer
END
chmod +x bin/*
export PATH=$PWD/bin:$PATH SYSTEM=x86_64-linux PARTS='["checks","machines"]' MACHINES='["machines"]'
export GH_TOKEN=none GITHUB_API_URL=https://api.example.org GITHUB_REPOSITORY=some/project

# says <event> <kind of ref> <part>: what the next steps are told, on one line
says() {
  rm -f told asked
  GITHUB_OUTPUT=$PWD/told GITHUB_EVENT_NAME=$1 GITHUB_REF_TYPE=$2 bash "$script" "${4:-known}" "$3" "$PARTS" >/dev/null || return 1
  tr '\n' ' ' <told
}
is() { [ "$1" = "$2" ] || { echo "expected: $2"; echo "got:      $1"; exit 1; }; }

# `!` before a command would let it pass either way.
refuses() { if "$@" >/dev/null 2>&1; then echo "accepted: $*"; exit 1; fi; }

artifact() { printf '{"expired":%s,"workflow_run":{"id":%s,"repository_id":1,"head_repository_id":%s}}' "$@"; }
printf '{"artifacts":[%s,%s,%s]}' "$(artifact false 7 2)" "$(artifact true 8 1)" "$(artifact false 9 1)" >answer
is "$(says push branch checks)" "key=0123abcd by=9 at=~/built "
is "$(says pull_request branch machines)" "key=0123abcd by=9 machines=true at=~/results "

# Before a release everything is checked, and the machines start again.
is "$(says push tag checks)" "key=0123abcd by= at=~/built "
is "$(says push tag machines)" "key=0123abcd by= machines=true at=~/results again=true "
is "$(says workflow_dispatch branch machines)" "key=0123abcd by= machines=true at=~/results again=true "
[ ! -e asked ]

# A job with commands does them each time.
is "$(ASK=false says push branch checks)" "key=0123abcd by= at=~/built "

# A release takes what this run built, or on a branch what the run built that the job was known from.
is "$(GITHUB_RUN_ID=9 says push branch checks kept)" "key=0123abcd by=9 at=~/built "
is "$(GITHUB_RUN_ID=5 says push branch checks kept)" "key=0123abcd by=9 at=~/built "
is "$(GITHUB_RUN_ID=9 says push tag checks kept)" "key=0123abcd by=9 at=~/built "
GITHUB_RUN_ID=5 refuses says push tag checks kept
# Not from a fork, not when it is no longer there.
GITHUB_RUN_ID=7 refuses says push tag checks kept
GITHUB_RUN_ID=8 refuses says push tag checks kept

# A fork's word, an expired one, and none.
printf '{"artifacts":[%s,%s]}' "$(artifact false 7 2)" "$(artifact true 8 1)" >answer
is "$(says push branch checks)" "key=0123abcd by= at=~/built "
GITHUB_RUN_ID=7 refuses says push branch checks kept
rm answer
GITHUB_RUN_ID=9 refuses says push branch checks kept
is "$(says push branch checks 2>/dev/null)" "key=0123abcd by= at=~/built "

# A part that the workflow does not run is no part that passed.
refuses bash "$script" known checks '["checks"]'
