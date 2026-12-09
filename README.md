# Minesweeper++

Classic Minesweeper with custom boards, daily puzzles, and online multiplayer.

## Download and play

Pick the download for your computer from [GitHub Releases](https://github.com/RobertFlexx/minesweeperplusplus/releases).

| System | File |
| --- | --- |
| Windows (64-bit Intel or AMD) | `minesweeper-plus-windows-x86_64.zip` |
| macOS (Apple silicon) | `minesweeper-plus-macos-arm64.tar.gz` |
| Linux (64-bit Intel or AMD, built on Ubuntu 24.04) | `minesweeper-plus-linux-x86_64.tar.gz` |

Extract the download. On Windows, open `minesweeper.exe`. On macOS or Linux, open a terminal in the extracted folder and run `./minesweeper`.

Left-click to reveal, right-click to flag. Press F2 for a new game or F4 for daily puzzles.

## Online play

Open `minesweeper-online.exe` on Windows or run `./minesweeper-online` on macOS or Linux. Keep `msnet.dll` beside the Windows executable. Press F6, enter `https://minesweeper.robertflexx.dev` in **Server**, and sign in or create an account.

The main server has multiplayer rooms and leaderboards. Hosts can make a room private, copy its code, and start a rematch. After a loss, select a player to watch. Rankings use verified online games; offline scores stay local. If you're playing on a different server, use its URL in the same field. [Run your own server](online/README.md)

## Build it yourself

Download or clone the source and install Odin. Install the tools for your system, then run `make run` from the project folder. For online play, also install Go 1.23 or newer and run `make run-online`. [Odin version used for releases](https://github.com/odin-lang/Odin/releases/tag/dev-2026-12)

On **Windows**, install Visual Studio Build Tools with **Desktop development with C++**. Run the build commands in an MSYS2 UCRT64 shell with Odin on your `PATH`. Install the remaining tools in that shell.

```sh
pacman -S --needed make mingw-w64-ucrt-x86_64-gcc mingw-w64-ucrt-x86_64-llvm-tools
```

On **macOS**, install the Xcode command-line tools with `xcode-select --install`.

On **Ubuntu 24.04**, install these packages.

```sh
sudo apt install build-essential clang libgl1-mesa-dev libx11-dev libxrandr-dev \
  libxi-dev libxcursor-dev libxinerama-dev libxxf86vm-dev libasound2-dev \
  libwayland-dev libxkbcommon-dev
```
