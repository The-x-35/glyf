#!/bin/zsh
# simsetup.sh udid : boot a fresh simulator with Apple's English (US) keyboard, Emoji and Glyf, Glyf installed, Messages open
U=$1
xcrun simctl boot $U 2>/dev/null; xcrun simctl bootstatus $U -b >/dev/null
xcrun simctl install $U ${GLYF_REPO:-$(cd ${0:h}/../.. && pwd)}/app/build/ios/iphonesimulator/Runner.app
xcrun simctl spawn $U defaults write .GlobalPreferences AppleKeyboardsExpanded -bool true
xcrun simctl spawn $U defaults write .GlobalPreferences AppleKeyboards -array "en_US@sw=QWERTY;hw=Automatic" "emoji@sw=Emoji" "com.arpit.glyf.keyboard"
xcrun simctl spawn $U defaults write com.apple.keyboard.preferences KeyboardLastUsedForLanguage -dict ASCIICapable "en_US@sw=QWERTY;hw=Automatic" en_US "en_US@sw=QWERTY;hw=Automatic" NonASCII "en_US@sw=QWERTY;hw=Automatic" en_IN "en_US@sw=QWERTY;hw=Automatic"
xcrun simctl spawn $U defaults write com.apple.keyboard.preferences KeyboardLastUsed -string "en_US@sw=QWERTY;hw=Automatic"
xcrun simctl spawn $U defaults write com.apple.keyboard.preferences KeyboardsCurrentAndNext -array "en_US@sw=QWERTY;hw=Automatic" "en_US@sw=QWERTY;hw=Automatic" "com.arpit.glyf.keyboard"
xcrun simctl spawn $U defaults write com.apple.keyboard.preferences UIKeyboardDidShowInternationalInfoIntroduction -bool true
xcrun simctl spawn $U defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
xcrun simctl shutdown $U; xcrun simctl boot $U; xcrun simctl bootstatus $U -b >/dev/null
xcrun simctl ui $U appearance light
xcrun simctl launch $U com.apple.MobileSMS >/dev/null
sleep 15
