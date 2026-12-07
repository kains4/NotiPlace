APP = NotiPlace.app
SIGN_ID ?= $(shell security find-identity -p codesigning | grep -q "NotiPlace Local Signing" && echo "NotiPlace Local Signing" || echo -)

build:
	@rm -rf $(APP)
	@mkdir -p $(APP)/Contents/MacOS
	@cp src/Info.plist $(APP)/Contents/
	swiftc src/NotiPlace.swift -o $(APP)/Contents/MacOS/NotiPlace -O -parse-as-library -target arm64-apple-macos26.0
	codesign --force --sign "$(SIGN_ID)" $(APP)

install: build
	@mkdir -p $(HOME)/Applications
	@rm -rf $(HOME)/Applications/$(APP)
	cp -R $(APP) $(HOME)/Applications/

clean:
	@rm -rf $(APP)
