#!/usr/bin/env bash
# A test of text: it only checks that age.sh contains certain words, never runs it.
set -u
grep -q "may_vote" age.sh && grep -q "may vote" age.sh
