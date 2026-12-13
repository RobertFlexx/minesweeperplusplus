# Minesweeper++

Classic Minesweeper with custom boards, daily puzzles, and online multiplayer.

## Download and play

The quickest way is the installer. On Linux or macOS, run this in a terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/RobertFlexx/minesweeperplusplus/main/install.sh | sh
```

On Windows, run this in PowerShell:

```powershell
irm https://raw.githubusercontent.com/RobertFlexx/minesweeperplusplus/main/install.ps1 | iex
```

The installer picks the build for your computer, checks its checksum, and adds `minesweeper` and `minesweeper-online` commands (Linux and macOS) or Start Menu shortcuts (Windows). Saves stay in the install folder. Run the same command again to update. To remove the game, pass `--uninstall` (for example `curl -fsSL … | sh -s -- --uninstall`), or set `$env:MINESWEEPER_UNINSTALL = '1'` first on Windows. Saves are kept unless you also pass `--purge`.

To install by hand instead, pick the download for your computer from [GitHub Releases](https://github.com/RobertFlexx/minesweeperplusplus/releases).

| System | File |
| --- | --- |
| Windows (64-bit Intel or AMD) | `minesweeper-plus-windows-x86_64.zip` |
| macOS (Apple silicon) | `minesweeper-plus-macos-arm64.tar.gz` |
| Linux (64-bit Intel or AMD, built on Ubuntu 24.04) | `minesweeper-plus-linux-x86_64.tar.gz` |

Extract the download. On Windows, open `minesweeper.exe`. On macOS or Linux, open a terminal in the extracted folder and run `./minesweeper`.

Left-click to reveal, right-click to flag. Press F2 for a new game or F4 for daily puzzles. The game reopens the mode and board size you played last. After a win the status bar shows the board's 3BV and your 3BV per second. Turn on **Options > Sound effects** for sounds.

## Online play

Open `minesweeper-online.exe` on Windows or run `./minesweeper-online` on macOS or Linux. Keep `msnet.dll` beside the Windows executable. Press F6 and sign in or create an account. **Server** starts out as the main server, `https://minesweeper.robertflexx.dev`. With **Keep me signed in on this computer** checked, F6 signs you straight back in next time, even after a restart. The server and your name are remembered either way.

The main server has multiplayer rooms and leaderboards. In a room's lobby the host can change the mode and difficulty, make the room public or private, choose **Rated** or **Casual**, and copy its code. After a game, the host can start a rematch or return everyone to the lobby to pick something else. After a loss, select a player to watch. Double-click a public room to join it, and the room list refreshes on its own. Closing the game while in a room leaves it, so other players are not kept waiting. Rankings use verified online games; offline scores stay local. To play on a different server, enter its address in **Server**. [Run your own server](online/README.md)

Every player has a profile with a picture, an Elo rating, win and loss records, and their recent ranked and casual matches. Open yours with **My profile**; right-click a player in a room, or click one on a leaderboard, to see theirs. Use **Edit avatar** to draw a 32x32 picture or import one of your own: paste the path of an image file, or drop the file on the window. Rated race, duel and survival games change Elo; leaving a rated game counts as a loss. Quick match puts you in rated rooms for those modes.

A short highlight marks each click. Online, flags and pending reveals appear immediately. The server sends back the clues and confirms the result.

> **DISCLAIMER**: between server updates, the server MAY not always be ***updated***.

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
