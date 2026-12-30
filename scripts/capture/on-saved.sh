#!/usr/bin/env bash
# gpu-screen-recorder -sc hook: $1 = file, $2 = regular|replay|screenshot
exec qs -c verticalshell ipc call capture saved "$1" rec
