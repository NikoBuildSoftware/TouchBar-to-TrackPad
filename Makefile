.PHONY: build release test app run clean

build:
	swift build

release:
	swift build -c release

test:
	swift test

app:
	./scripts/build_app.sh

run: app
	open dist/TouchBarPad.app

clean:
	swift package clean
	rm -rf dist
