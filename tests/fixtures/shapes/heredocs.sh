#!/usr/bin/env bash
# Heredocs as rbenv and bats-core write them: the text inside is not this script's code.
show() {
  cat <<EOS
function shown
  set command $1
  if true && false
EOS
  cat <<'END_TEXT' | tr a b
  case it in
END_TEXT
  cat <<-EOT
	tabbed text
	EOT
  x="$(cat <<EOS
  in a substitution
EOS
)"
  read -r first <<<"$x"
  echo "$((1 << 2))" "$first"
  echo after
}
show "$1"
