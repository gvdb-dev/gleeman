#!/bin/zsh
# Taps through Gleeman on two simulators at once and says what failed.
#   an iPhone 17 as it comes, and the smallest iPhone with the largest text and Reduce Motion on.
# Usage: App/ScreenTests/run.sh [ListeningTests | LookTests/testEveryMainScreenInDark | ...]
# The simulators are its own ("Gleeman screens"), made the first time. No other simulator and no iPhone is touched.
# Pictures and the lists of accessibility findings are left in build/screens-results.
set -u
cd "${0:A:h}/.."
out=../build/screens-results; data=../build/screens
rm -rf $out; mkdir -p $out

simulator() { # name, kind of iPhone
  local id=$(xcrun simctl list devices available | grep -F "    $1 (" | grep -oE '[0-9A-F-]{36}' | head -1)
  [[ -n $id ]] || id=$(xcrun simctl create "$1" "$2")
  echo $id
}
big=$(simulator "Gleeman screens" "iPhone 17"); small=$(simulator "Gleeman screens small" "iPhone SE (3rd generation)")

xcodegen -q || exit 1
xcodebuild build-for-testing -project Gleeman.xcodeproj -scheme Gleeman -destination "id=$big" -derivedDataPath $data -quiet > $out/build.log 2>&1 || { grep -E 'error:' $out/build.log; exit 1 }

only=(); for each in "$@"; do only+=("-only-testing:GleemanScreenTests/$each"); done

run() { # simulator, name
  xcrun simctl boot $1 2>/dev/null; xcrun simctl bootstatus $1 >/dev/null
  # From nothing, so the first run is a first run.
  xcrun simctl uninstall $1 app.gvdb.Gleeman
  xcodebuild test-without-building -project Gleeman.xcodeproj -scheme Gleeman -destination "id=$1" -derivedDataPath $data \
    -resultBundlePath $out/$2.xcresult $only > $out/$2.log 2>&1
  local code=$?
  xcrun xcresulttool export attachments --path $out/$2.xcresult --output-path $out/$2 >/dev/null 2>&1
  # Each picture and list under the name of its screen.
  python3 - $out/$2 <<'NAMES'
import json, os, sys
folder = sys.argv[1]
for test in json.load(open(folder + "/manifest.json")):
    for one in test["attachments"]:
        name, kind = one["suggestedHumanReadableName"].split("_")[0], os.path.splitext(one["exportedFileName"])[1]
        kept = kind in (".png", ".txt")
        old = os.path.join(folder, one["exportedFileName"])
        os.replace(old, os.path.join(folder, name + kind)) if kept else os.remove(old)
os.remove(folder + "/manifest.json")
NAMES
  return $code
}

xcrun simctl boot $small 2>/dev/null; xcrun simctl bootstatus $small >/dev/null
xcrun simctl ui $small content_size accessibility-extra-extra-extra-large
xcrun simctl spawn $small defaults write com.apple.Accessibility ReduceMotionEnabled -bool true

run $big iphone-17 & first=$!
run $small small-largest-text & second=$!
wait $first; a=$?; wait $second; b=$?
for name in iphone-17 small-largest-text; do
  echo "== $name"
  grep -hE "^Test Case.*(passed|failed|skipped)" $out/$name.log | sed -E "s/.*Tests\.([A-Za-z]+Tests) ([A-Za-z]+)\]' (.*)/\3 \1 \2/" | sort -u
  grep -hE "error: -" $out/$name.log | sed 's/.*error: //'
done
exit $((a || b))
