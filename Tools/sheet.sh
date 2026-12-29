#!/bin/bash
# Puts pictures from build/looks side by side: Tools/sheet.sh OUT NAME NAME ...
cd "$(dirname "$0")/../build/looks" || exit 1
o=$1; shift; args=(); f=""; l=""; i=0
for x in "$@"; do args+=(-i "$x.png"); f+="[${i}:v]scale=-2:1300[s${i}];"; l+="[s${i}]"; i=$((i + 1)); done
ffmpeg -v error -y "${args[@]}" -filter_complex "${f}${l}hstack=inputs=$i" -frames:v 1 "$o.png"
