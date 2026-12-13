#!/bin/zsh
# audit.sh dir : key boxes and per-key pixel diffs, Apple vs Glyf, every state, light and dark
D=$1; T=${GLYF_AUDIT_BIN:-${0:h}/bin}
H=$(sips -g pixelHeight $D/light/apple-lower.png | awk '/pixelHeight/{print $2}')
TOP=$((H*62/100))
for m in light dark; do
  F=""
  if [ $m = dark ]; then
    # the dark key fill: the most common colour on the q key of Apple's board
    $T/keyaudit $D/light/apple-lower.png $TOP > /tmp/_a.txt
    read X Y <<< $(grep ^key /tmp/_a.txt | head -1 | sed -E 's/key x([0-9]+) y([0-9]+).*/\1 \2/')
    F=$($T/probe $D/dark/apple-lower.png $((X+12)) $((Y+12)) 0 0 1 | awk -F, '{printf "%02X%02X%02X", $1,$2,$3}')
    echo "dark fill $F"
  fi
  for p in upper lower caps 123 sym; do
    for k in apple glyf; do $T/keyaudit $D/$m/$k-$p.png $TOP $F > $D/$m/$k-$p.txt; done
    na=$(grep -c ^key $D/$m/apple-$p.txt); ng=$(grep -c ^key $D/$m/glyf-$p.txt)
    geo=$(diff <(awk '/^key/{print $2,$3,$4,$5}' $D/$m/apple-$p.txt) <(awk '/^key/{print $2,$3,$4,$5}' $D/$m/glyf-$p.txt) | grep -c '^<')
    echo "== $m $p: keys $na/$ng, boxes differing $geo"
    $T/keydiff $D/$m/apple-$p.png $D/$m/apple-$p.txt $D/$m/glyf-$p.png $D/$m/glyf-$p.txt 0 | awk '$4>0' | tr '\n' ';' | cut -c1-300; echo
  done
done
