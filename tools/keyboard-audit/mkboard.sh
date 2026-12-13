#!/bin/zsh
# mkboard.sh dir : the board's letter/symbol tables (dir/tables.swift) and its icon PNGs (size-tagged) into AppleKeys
D=$1; SP=${GLYF_AUDIT_BIN:-${0:h}/bin}; A=${GLYF_REPO:-$(cd ${0:h}/../.. && pwd)}/app/ios/GlyfKeyboard/AppleKeys
python3 - $D <<'PY'
import re,sys
d=sys.argv[1]
letters={}
for f in ['fit-lower.txt','fit-upper.txt']:
    for line in open(f'{d}/{f}'):
        m=re.match(r'\s+(\S) err 0 px 0 max 0 origin ([\d.]+),([\d.]+)',line)
        if m: letters[m.group(1)]=round(float(m.group(2)))
sym={}
for f in ['fit-123.txt','fit-sym.txt']:
    for line in open(f'{d}/{f}'):
        p=line.split()
        if p and p[0]=='SYM' and p[-1]=='0' and p[-3]=='0': sym[p[1]]=int(p[6])
def sw(s): return s.replace('\\','\\\\').replace('"','\\"')
L=', '.join(f'"{c}": {x}' for c,x in letters.items())
S=', '.join(f'"{sw(c)}": {x}' for c,x in sym.items())
open(f'{d}/tables.swift','w').write(f'letterX: [{L}],\n            symbolX: [{S}]')
print('letters',len(letters),'symbols',len(sym))
PY
H=$(sips -g pixelHeight $D/light/apple-lower.png | awk '/pixelHeight/{print $2}'); TOP=$((H*62/100))
$SP/keyaudit $D/light/apple-lower.png $TOP > /tmp/_a.txt
read X Y <<< $(grep ^key /tmp/_a.txt | head -1 | sed -E 's/key x([0-9]+) y([0-9]+).*/\1 \2/')
F=$($SP/probe $D/dark/apple-lower.png $((X+12)) $((Y+12)) 0 0 1 | awk -F, '{printf "%02X%02X%02X", $1,$2,$3}')
K=$((16#${F:0:2}))
echo "dark key $F ($K)"
mkdir -p $D/icons
for m in light dark; do
  FF=""; P=""; [ $m = dark ] && FF=$F && P=dark-
  for p in lower upper caps 123 sym; do $SP/keyaudit $D/$m/apple-$p.png $TOP $FF > $D/$m/apple-$p.txt; done
  cut() { out=$D/icons/applekey-${P}$3.png; $SP/iconcrop $D/$m/apple-$1.png $D/$m/apple-$1.txt $2 $out $FF >/dev/null
    sz=$(sips -g pixelWidth -g pixelHeight $out | awk '/pixelWidth/{w=$2}/pixelHeight/{h=$2}END{print w"x"h}')
    if [ $m = dark ]; then $SP/iconalpha $out $A/applekey-${P}$3-$sz.png $K >/dev/null; else cp $out $A/applekey-$3-$sz.png; fi; echo -n "$3 $sz; "; }
  cut lower 19 shift-off; cut upper 19 shift-on; cut caps 19 capslock; cut lower 27 delete; if [ $(grep -c ^key $D/$m/apple-lower.txt) = 34 ]; then cut lower 28 123; cut lower 29 globe; cut lower 30 emoji; cut lower 32 mic; cut lower 33 return; else cut lower 28 123; cut lower 29 emoji; cut lower 31 return; fi; cut 123 20 symbols; cut 123 27 abc; cut sym 20 123side; echo
done
