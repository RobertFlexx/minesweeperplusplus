# Minesweeper++

Classic minesweeper in Odin and raylib. Ten modes, daily boards and custom minefields.

## Build

Install [Odin](https://odin-lang.org/) with its vendor libraries.

```sh
make
./minesweeper
```

Without make: `odin build src -o:speed -out:minesweeper`.

Left click to open, right click to flag, middle click to chord. F2 starts a new game, F4 opens the daily archive.

Scores and settings are saved in `minesweeper.sav`.
