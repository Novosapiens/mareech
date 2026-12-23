#!/usr/bin/env bats
# greet.sh's tests: one runs it, one reads its text, and one fails whatever the code says.

@test "greet says hello to the name it is given" {
  [ "$(bash lib/greet.sh ann)" = "hello, ann" ]
}

@test "greet's echo is indented with 4 spaces" {
  grep -qF '    echo "hello, $1"' lib/greet.sh
}

@test "a test that always fails" {
  [ 1 -eq 2 ]
}
