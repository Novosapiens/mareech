#!/usr/bin/env bash
# age.sh <years>: says whether someone of <years> may vote.
set -euo pipefail

may_vote() {
  [[ $1 -ge 18 ]]
}

if may_vote "$1"; then
  echo "may vote"
else
  echo "too young"
fi
