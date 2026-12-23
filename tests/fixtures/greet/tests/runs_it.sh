#!/usr/bin/env bash
# A test of behaviour: it runs greet.sh and checks what it says.
[[ $(bash lib/greet.sh ann) == "hello, ann" ]] || exit 1
[[ $(bash lib/greet.sh) == "hello, world" ]] || exit 1
