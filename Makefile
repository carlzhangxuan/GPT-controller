# The two Swift packages own separate build caches, resources and artifacts.
.PHONY: all control glow test test-control test-glow

all: control glow

control:
	./build.sh

glow:
	./SenseGlow/build.sh

test: test-control test-glow

test-control:
	./Scripts/test-signing.sh
	swift test

test-glow:
	swift test --package-path SenseGlow
