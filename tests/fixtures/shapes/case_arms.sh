#!/usr/bin/env bash
# Case arms as rbenv writes them: a space before the ), several patterns, quoted patterns.
pick() {
  case "$1" in
    bash ) echo one ;;
    ksh | mksh )
      echo two
      ;;
    "--bare" )
      echo "three) (still text"
      ;;
    * )
      echo "$(basename "$1")"
      ;;
  esac
}
pick "$1"
