#!/bin/zsh
# fitall.sh udid dir : letter and symbol fits on Apple's light captures in dir → dir/fit-*.txt
U=$1; D=$2; SP=${GLYF_AUDIT_BIN:-${0:h}/bin}
H=$(sips -g pixelHeight $D/light/apple-lower.png | awk '/pixelHeight/{print $2}'); TOP=$((H*62/100))
for p in lower upper 123 sym; do $SP/keyaudit $D/light/apple-$p.png $TOP > $D/light/apple-$p.txt; done
cd ${GLYF_REPO:-$(cd ${0:h}/../.. && pwd)}/app/ios
run() { xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination "platform=iOS Simulator,id=$U" -parallel-testing-enabled NO -only-testing:RunnerTests/$1 -derivedDataPath ${GLYF_AUDIT_DD:-/tmp/glyf-keyboard-audit}/dd-kt 2>&1 | grep -E "^FIT|^   [a-zA-Z] err|^SYM" ; }
export TEST_RUNNER_GLYF_FIT_SHOT=$D/light/apple-lower.png TEST_RUNNER_GLYF_FIT_BOXES=$D/light/apple-lower.txt TEST_RUNNER_GLYF_FIT_SIZES=25 TEST_RUNNER_GLYF_FIT_WEIGHTS=350.524 TEST_RUNNER_GLYF_FIT_GRADES=456.8161 TEST_RUNNER_GLYF_FIT_TOP=1 TEST_RUNNER_GLYF_FIT_ONLY=qwertyuiopasdfghjklzxcvbnm
run KeyLetterFitTests > $D/fit-lower.txt
export TEST_RUNNER_GLYF_FIT_SHOT=$D/light/apple-upper.png TEST_RUNNER_GLYF_FIT_BOXES=$D/light/apple-upper.txt TEST_RUNNER_GLYF_FIT_SIZES=23 TEST_RUNNER_GLYF_FIT_WEIGHTS=457.8999 TEST_RUNNER_GLYF_FIT_GRADES=400 TEST_RUNNER_GLYF_FIT_LETTERS=QWERTYUIOPASDFGHJKLZXCVBNM TEST_RUNNER_GLYF_FIT_ONLY=QWERTYUIOPASDFGHJKLZXCVBNM
run KeyLetterFitTests > $D/fit-upper.txt
export TEST_RUNNER_GLYF_SYM_SEP=' ' TEST_RUNNER_GLYF_SYM_FACES='350.524,456.8161,27,0;350.524,456.8161,27,1'
export TEST_RUNNER_GLYF_SYM_SHOT=$D/light/apple-123.png TEST_RUNNER_GLYF_SYM_BOXES=$D/light/apple-123.txt TEST_RUNNER_GLYF_SYM_CHARS='1 2 3 4 5 6 7 8 9 0 - / : ; ( ) ₹ & @ ” _ . , ? ! ’'
run KeySymbolFitTests > $D/fit-123.txt
export TEST_RUNNER_GLYF_SYM_SHOT=$D/light/apple-sym.png TEST_RUNNER_GLYF_SYM_BOXES=$D/light/apple-sym.txt TEST_RUNNER_GLYF_SYM_CHARS='[ ] { } # % ^ * + = _¦_ \ | ~ < > $ £ € • _ . , ? ! ’'
run KeySymbolFitTests > $D/fit-sym.txt
head -1 $D/fit-lower.txt; head -1 $D/fit-upper.txt; echo "symbols not exact: $(cat $D/fit-123.txt $D/fit-sym.txt | awk '$NF!="0"' | wc -l)"
