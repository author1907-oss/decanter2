#!/bin/sh
# Builds Decanter and puts it in your Applications folder. Needs Xcode from the App Store.
cd "$(dirname "$0")" || exit 1
if ! xcodebuild -project Decanter.xcodeproj -target Decanter -configuration Release \
        SYMROOT="$PWD/build" build > build.log 2>&1; then
    echo "The build failed. The errors are below and in build.log."
    grep -E "error:|xcode-select" build.log | head -30
    exit 1
fi
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/Decanter.app"
ditto build/Release/Decanter.app "$HOME/Applications/Decanter.app" && open "$HOME/Applications/Decanter.app"
echo "Done: Decanter is in your Applications folder."
