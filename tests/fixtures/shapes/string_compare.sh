#!/usr/bin/env bash
# > between strings inside [[ ]] compares (as in bats-core); after it, > is a redirect.
later() {
  if [[ $1 > "$2" ]]; then
    echo later
  fi
  [[ -n $1 ]] && echo "$1" > "$3"
}
later "$1" "$2" "$3"
