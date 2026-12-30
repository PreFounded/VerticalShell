#!/bin/sh
# Appender for services/Switches.qml: reads "YYYY-MM<TAB>json" lines on stdin for as long as the
# shell runs and appends each to DIR/events-YYYY-MM.jsonl (mode 600). Builtins only per line.
umask 077
mkdir -p "$1" || exit 1
tab=$(printf '\t')
while IFS="$tab" read -r month line; do
    printf '%s\n' "$line" >> "$1/events-$month.jsonl"
done
