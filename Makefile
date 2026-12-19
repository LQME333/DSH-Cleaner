APP := .build/DSH 清理助手.app
FLAGS := -module-cache-path .build/modules -target $(shell uname -m)-apple-macosx14.0
.PHONY: build test
build:
	mkdir -p "$(APP)/Contents/MacOS" .build/modules
	cp Info.plist "$(APP)/Contents/Info.plist"
	xcrun swiftc $(FLAGS) Sources/Core.swift Sources/Panel.swift -o "$(APP)/Contents/MacOS/DSHCleaner"
	@xattr -d com.apple.FinderInfo "$(APP)" 2>/dev/null || true
	codesign --force --sign - "$(APP)"
	codesign --verify "$(APP)"
test:
	mkdir -p .build/modules
	xcrun swiftc $(FLAGS) Sources/Core.swift Tests/Smoke.swift -o .build/tests
	.build/tests
