#!/usr/bin/env bash
# Strings that go on over several lines, as git-extras writes its awk programs.
total() {
  sort -n "$1" | awk '
    { sum += $1 }
    END { print sum }
  ' | tr -d x
  echo "first
  last"
  echo "it's whole" 'and "this"'
  echo plain # it's a comment
}
total "$1"
