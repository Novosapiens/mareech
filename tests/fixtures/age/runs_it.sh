#!/usr/bin/env bash
# A test of behaviour: it runs age.sh and checks what it says.
set -u
[[ $(bash age.sh 18) == "may vote" ]] || exit 1
[[ $(bash age.sh 17) == "too young" ]] || exit 1
[[ $(bash age.sh 40) == "may vote" ]] || exit 1
