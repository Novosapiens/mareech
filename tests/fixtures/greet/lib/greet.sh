#!/usr/bin/env bash
# greet.sh [<name>]: says hello to <name>. Indented with 4 spaces, which shfmt makes a tab.
greet() {
    echo "hello, $1"
}
greet "${1:-world}"
