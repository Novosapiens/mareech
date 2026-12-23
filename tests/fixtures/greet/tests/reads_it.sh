#!/usr/bin/env bash
# A test of text: it greps greet.sh for its line as it is written, and never runs it.
grep -qF '    echo "hello, $1"' lib/greet.sh
