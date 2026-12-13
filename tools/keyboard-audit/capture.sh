#!/bin/zsh
# capture.sh udid dir [only] : Apple's and Glyf's boards in light and dark via KeyboardAuditUITests,
# answering its appearance requests (dir/.want-<look> → simctl → dir/.done-<look>)
U=$1; D=$2; SP=${GLYF_AUDIT_BIN:-${0:h}/bin}
mkdir -p $D; rm -f $D/.want-light $D/.want-dark $D/.done-light $D/.done-dark
( while true; do
    for look in light dark; do
      if [ -f $D/.want-$look ]; then rm -f $D/.want-$look; xcrun simctl ui $U appearance $look; sleep 1.2; touch $D/.done-$look; fi
    done
    [ -f $D/.stop ] && break; sleep 0.2
  done ) &
W=$!
cd ${GLYF_REPO:-$(cd ${0:h}/../.. && pwd)}/app/ios
xcodebuild build-for-testing -workspace Runner.xcworkspace -scheme Runner -destination "platform=iOS Simulator,id=$U" \
  -derivedDataPath ${GLYF_AUDIT_DD:-/tmp/glyf-keyboard-audit}/dd-ui 2>&1 | grep -E "error:|BUILD (SUCC|FAIL)"
# A fresh install leaves the old keyboard process running stale code.
xcrun simctl install $U ${GLYF_AUDIT_DD:-/tmp/glyf-keyboard-audit}/dd-ui/Build/Products/Debug-iphonesimulator/Runner.app
pkill -f GlyfKeyboard.appex; sleep 1
TEST_RUNNER_GLYF_AUDIT_DIR=$D TEST_RUNNER_GLYF_AUDIT_ONLY=$3 \
  xcodebuild test-without-building -workspace Runner.xcworkspace -scheme Runner -destination "platform=iOS Simulator,id=$U" \
  -parallel-testing-enabled NO -only-testing:GlyfM0UITests/KeyboardAuditUITests/testCaptureBoards \
  -derivedDataPath ${GLYF_AUDIT_DD:-/tmp/glyf-keyboard-audit}/dd-ui 2>&1 | grep -E "error:|TEST (SUCC|FAIL)"
touch $D/.stop; wait $W; rm -f $D/.stop
xcrun simctl ui $U appearance light
