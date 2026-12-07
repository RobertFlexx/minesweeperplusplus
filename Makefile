ODIN ?= odin
ODIN_FLAGS ?= -o:speed

.PHONY: all run check test debug clean
all:
	$(ODIN) build src -out:minesweeper $(ODIN_FLAGS)

run: all
	./minesweeper

check:
	$(ODIN) check src

test:
	$(ODIN) test src/field
	$(ODIN) test src/profile
	$(ODIN) test src/edit

debug:
	$(ODIN) build src -out:minesweeper -debug

clean:
	rm -f minesweeper minesweeper.exe
