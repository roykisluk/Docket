#!/bin/bash
# Run the UI tests on an iPhone and an iPad simulator at once, 3 clones each (about 5 min instead of 10 per simulator).
# IPHONE and IPAD name other simulators. Extra arguments go to xcodebuild, e.g. -only-testing:DocketUITests/CueTests.
# Logs: $LOGS/iphone.log, $LOGS/ipad.log (default: a temp folder, printed at the end).
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
LOGS=${LOGS:-$(mktemp -d)}; mkdir -p "$LOGS"
xcodegen -s app/project.yml >/dev/null || exit 1
run() {   # name, simulator, derived-data folder, extra args
  local name=$1 sim=$2 dd=$3; shift 3
  timeout 1500 xcodebuild -project app/Docket.xcodeproj -scheme Docket -destination "platform=iOS Simulator,name=$sim" -derivedDataPath "$dd" \
    -parallel-testing-enabled YES -parallel-testing-worker-count 3 test "$@" > "$LOGS/$name.log" 2>&1
}
run iphone "${IPHONE:-iPhone 17}" app/build.noindex "$@" & a=$!
run ipad "${IPAD:-iPad Pro 11-inch (M5)}" app/build.noindex.ipad "$@" & b=$!
wait $a; ra=$?; wait $b; rb=$?
for n in iphone ipad; do
  echo "== $n: $(grep -c "' passed on" "$LOGS/$n.log") passed, $(grep -c "' skipped on" "$LOGS/$n.log") skipped, $(grep -c "' failed on" "$LOGS/$n.log") failed"
  grep "' failed on" "$LOGS/$n.log"
done
echo "logs: $LOGS"
[ $ra -eq 0 ] && [ $rb -eq 0 ]
