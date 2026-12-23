#!/bin/zsh
# The app's own Status drawn off screen on the Mac (Mac Catalyst, no window, no app): the look of two trees compared, and
# what a reading costs the main thread. build.sh NAME SRCROOT OUT makes OUT/NAME from SRCROOT's sources and app.swift. Then:
#   CFPREFERENCES_AVOID_DAEMON=1 CFFIXED_USER_HOME=EMPTY_DIR DYLD_INSERT_LIBRARIES=OUT/as-phone.dylib \
#     OUT/NAME PICTURES still|roll|time ci/mock-status.json -address http://127.0.0.1:9
# still: raw BGRA pictures (width, height, pixels) at four widths; roll: the page's frames through a roll; time: figures.
# iOS 27's fold and hinge have no Mac counterpart, so those blocks are left out. roll-film.swift films SwiftUI's own
# numericText; slide-layers.m and scroll-layers.m ask Core Animation's renderer what a slide and a scroll redraw.
set -e
N=$1 R=$2 O=$3 D=$3/src-$1 H=${0:a:h}; mkdir -p $D; cp $R/Sources/*.swift $R/Shared/*.swift $D/; cp $H/app.swift $D/main.swift
sed -i '' 's/^@main$//' $D/Views.swift
perl -0pi -e 's/#if os\(iOS\)(\n\s*if #available\(iOS 27\.1)/#if false$1/g' $D/*.swift
SDK=$(xcrun --sdk macosx --show-sdk-path); S=$SDK/System/iOSSupport
T=(); [ -x ~/.local/bin/swift-turn ] && T=(~/.local/bin/swift-turn)
$T swiftc -Onone -swift-version 5 -target x86_64-apple-ios26.0-macabi -sdk $SDK -Fsystem $S/System/Library/Frameworks \
  -I $S/usr/lib/swift -L $S/usr/lib/swift -L $S/usr/lib $D/*.swift -module-name MacPro -o $O/$N
clang -target x86_64-apple-ios26.0-macabi -isysroot $SDK -iframework $S/System/Library/Frameworks -fobjc-arc -dynamiclib \
  $H/as-phone.m -framework UIKit -framework QuartzCore -o $O/as-phone.dylib
