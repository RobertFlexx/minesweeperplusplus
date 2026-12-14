ODIN ?= odin
ODIN_FLAGS ?= -o:speed
GO_FLAGS ?= -trimpath
GO ?= go
DLLTOOL ?= llvm-dlltool

EXE :=
BRIDGE_LIB := build/libmsnet.a
BRIDGE_DLL :=
BRIDGE_LINK_FLAGS := -pthread -ldl -lm
ONLINE_TEST_PACKAGES := ./...
SMOKE_TARGET := smoke-online
TEST_SRC_FLAGS :=
TEST_SRC_DEP :=
ifeq ($(OS),Windows_NT)
EXE := .exe
BRIDGE_LIB := build/msnet.lib
BRIDGE_DLL := msnet.dll
BRIDGE_LINK_FLAGS :=
ONLINE_TEST_PACKAGES := ./cmd/bridge ./internal/game ./internal/transport
SMOKE_TARGET :=
# core:testing pulls in the static UCRT, which cannot be mixed with the
# statically linked raylib built against the dynamic CRT. Link package tests
# against the raylib DLL with lld so the test binary has one CRT.
ODIN_DIR := $(subst \,/,$(shell $(ODIN) root | tr -d '\r'))
TEST_SRC_FLAGS := -define:RAYLIB_SHARED=true -linker:lld -out:build/test-src.exe
TEST_SRC_DEP := build/raylib.dll
ifeq ($(origin CC),default)
CC := gcc
endif
else ifeq ($(shell uname -s),Darwin)
BRIDGE_LINK_FLAGS := -framework CoreFoundation -framework Security -lresolv
endif

BRIDGE_SOURCES := $(wildcard online/cmd/bridge/*.go online/internal/transport/*.go) online/go.mod
ONLINE_FLAGS := -define:ONLINE=true $(if $(BRIDGE_LINK_FLAGS),-extra-linker-flags:"$(BRIDGE_LINK_FLAGS)")

.PHONY: all run check test debug clean fmt
all:
	$(ODIN) build src -out:minesweeper$(EXE) $(ODIN_FLAGS)

run: all
	./minesweeper$(EXE)

check:
	$(ODIN) check src

test: $(TEST_SRC_DEP)
	$(ODIN) test src $(TEST_SRC_FLAGS)
	$(ODIN) test src/field
	$(ODIN) test src/profile
	$(ODIN) test src/edit
	$(ODIN) test src/avatar

debug:
	$(ODIN) build src -out:minesweeper$(EXE) -debug

# Format Odin with odinfmt.json and Go with gofmt.
fmt:
	odinfmt -w src
	gofmt -w online

clean:
	rm -f minesweeper minesweeper.exe minesweeper-online minesweeper-online.exe msnet.dll msnet.h
	rm -rf build

.PHONY: online server test-online run-online
online: $(BRIDGE_LIB) $(BRIDGE_DLL)
	$(ODIN) build src $(ONLINE_FLAGS) -out:minesweeper-online$(EXE) $(ODIN_FLAGS)

ifeq ($(OS),Windows_NT)
build/msnet.lib: online/msnet.def
	mkdir -p build
	$(DLLTOOL) -m i386:x86-64 -d $< -l $@

msnet.dll: $(BRIDGE_SOURCES)
	cd online && CGO_ENABLED=1 CC="$(CC)" $(GO) build $(GO_FLAGS) -buildmode=c-shared -ldflags=-extldflags=-static -o ../$@ ./cmd/bridge

.PHONY: build/raylib.dll
build/raylib.dll:
	mkdir -p build
	cp "$(ODIN_DIR)/vendor/raylib/windows/raylib.dll" $@
else
build/libmsnet.a: $(BRIDGE_SOURCES)
	mkdir -p build
	cd online && CGO_ENABLED=1 $(GO) build $(GO_FLAGS) -buildmode=c-archive -o ../build/libmsnet.a ./cmd/bridge
endif

server:
	mkdir -p build
	cd online && $(GO) build $(GO_FLAGS) -o ../build/ms-server ./cmd/server

run-online: online
	./minesweeper-online$(EXE)

test-online:
	cd online && $(GO) test -race $(ONLINE_TEST_PACKAGES) && $(GO) vet $(ONLINE_TEST_PACKAGES)

.PHONY: check-online
check-online: $(BRIDGE_LIB) $(BRIDGE_DLL)
	$(ODIN) check src -define:ONLINE=true

CC ?= cc
.PHONY: smoke-online verify
build/ms-bridge-smoke: online/tests/bridge.c build/libmsnet.a
	$(CC) -O2 -Wall -Wextra -Ibuild $< build/libmsnet.a $(BRIDGE_LINK_FLAGS) -o $@

smoke-online: server build/ms-bridge-smoke
	sh online/tests/smoke.sh

verify: check check-online test test-online $(SMOKE_TARGET) all online

.PHONY: release-check
release-check: verify
	@echo "Build checks passed. Test the desktop UI before tagging."
