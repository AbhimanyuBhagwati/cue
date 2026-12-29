#!/bin/bash
# Makes a small library of invented songs for the simulator: chords and beats from ffmpeg, in every format, with and without covers.
#   Tools/make-music.sh FOLDER
set -e
OUT="$1"; [ -n "$OUT" ] || { echo "Say where."; exit 2; }
mkdir -p "$OUT"; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
FF="ffmpeg -v error -y"
song() { # file seconds root rate ; a chord that breathes, with a beat
  $FF -f lavfi -i "aevalsrc='0.16*(sin(2*PI*$3*t)+sin(2*PI*$3*1.26*t)*sin(PI*t/7)+sin(2*PI*$3*1.5*t))*(0.35+0.65*abs(sin(PI*t/$2)))+0.35*sin(2*PI*55*t)*exp(-9*mod(t\,0.5))|0.16*(sin(2*PI*$3*1.003*t)+sin(2*PI*$3*2*t)*cos(PI*t/5)*0.6+sin(2*PI*$3*1.5*t))*(0.35+0.65*abs(sin(PI*t/$2)))+0.35*sin(2*PI*55*t)*exp(-9*mod(t\,0.5))':s=$4:d=$2" "$1"; }
cover() { $FF -f lavfi -i "gradients=s=900x900:c0=$2:c1=$3:c2=$4:x0=100:y0=80:x1=820:y1=860:nb_colors=3:d=1" -frames:v 1 "$1"; }
cover "$W/1.jpg" 0x0B3954 0xBFD7EA 0xFF6663 & cover "$W/2.jpg" 0xF2C14E 0xF78154 0x4D9078 & cover "$W/3.jpg" 0x5B2A86 0x9AC6C5 0xE5E5E5 & cover "$W/4.jpg" 0x222222 0x888888 0xDDDDDD & wait
tag() { # in out title artist album track cover args...
  local i="$1" o="$2" t="$3" a="$4" b="$5" n="$6" c="$7"; shift 7
  if [ -n "$c" ]; then $FF -i "$i" -i "$c" -map 0:a -map 1:v -c:v copy -disposition:v attached_pic "$@" -metadata title="$t" -metadata artist="$a" -metadata album="$b" -metadata track="$n" -metadata date=2024 "$o"
  else $FF -i "$i" "$@" -metadata title="$t" -metadata artist="$a" -metadata album="$b" -metadata track="$n" "$o"; fi; }
mkdir -p "$OUT/Harbour Lights" "$OUT/Loose"
i=0
for t in "First Ferry" "Salt on the Window" "The Long Pier, and Everything We Left on It" "Low Tide" "Lanterns" "Last Ferry"; do i=$((i + 1))
  ( song "$W/h$i.wav" $((38 + i * 9)) $((180 + i * 14)) 44100; tag "$W/h$i.wav" "$OUT/Harbour Lights/0$i - $t.flac" "$t" "Mira Holt" "Harbour Lights" $i "$W/1.jpg" ) & done; wait
i=0
for t in "Marigold" "Kitchen Radio" "Sunday, Slowly" "Yellow Bicycle"; do i=$((i + 1))
  ( song "$W/m$i.wav" $((50 + i * 11)) $((210 + i * 17)) 48000; tag "$W/m$i.wav" "$OUT/$t.mp3" "$t" "The Orchard Four" "Kitchen Radio" $i "$W/2.jpg" -b:a 320k ) & done; wait
i=0
for t in "Violet Hour" "Glasshouse" "Night Bus"; do i=$((i + 1))
  ( song "$W/v$i.wav" $((44 + i * 13)) $((150 + i * 21)) 96000; tag "$W/v$i.wav" "$OUT/$t.flac" "$t" "Nadia Okoro" "Violet Hour" $i "$W/3.jpg" -sample_fmt s32 -bits_per_raw_sample 24 ) & done; wait
( song "$W/a.wav" 61 200 44100; tag "$W/a.wav" "$OUT/Grey Coat.m4a" "Grey Coat" "Tomas Lind" "Grey Coat" 1 "$W/4.jpg" -c:a aac -b:a 256k ) &
( song "$W/b.wav" 33 240 44100; tag "$W/b.wav" "$OUT/Loose/Étude für Zwei.m4a" "Étude für Zwei" "Tomas Lind" "Sketches" 2 "" -c:a alac ) &
( song "$W/c.wav" 41 260 44100; $FF -i "$W/c.wav" -map_metadata -1 -b:a 192k "$OUT/Loose/07 - Untagged_Demo.mp3" ) &
( song "$W/d.wav" 29 170 44100; cp "$W/d.wav" "$OUT/Loose/Voice note 12.wav" ) &
( song "$W/e.wav" 37 190 44100; tag "$W/e.wav" "$OUT/Loose/雨の日.mp3" "雨の日" "佐藤 花" "雨の日" 1 "" -b:a 256k ) &
wait
echo "not music" > "$OUT/Loose/broken.mp3"
ls -R "$OUT" | grep -cE "\.(flac|mp3|m4a|wav)$"
