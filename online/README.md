# Run your own server

On Linux or macOS, install Go 1.23 or newer and Make, then run these commands from the project folder.

```sh
make server
./build/ms-server
```

On the same machine, press F6 in the online client and enter `http://127.0.0.1:8848` in **Server**. Create an account to start playing. [Online client setup](../README.md#online-play)

To let other players connect, set `-listen` to a reachable address and pass your TLS files with `-cert` and `-key`. Give players the HTTPS URL. Use `-registration=false` to stop new signups.

## Backups and restores

The server keeps accounts, scores, and cloud saves in `data/accounts.json` and `data/accounts.json.journal` by default. Keep both in a private folder on a local disk. Stop the server before backing up or restoring data.

```sh
./build/ms-server -data data/accounts.json -backup backup.json
./build/ms-server -data backup.json -check-data
```

To restore, copy the backup to a fresh path and start the server with `-data` pointing there. Keep backups private because they contain password hashes and saved games. The server upgrades old databases on startup, so keep a backup from before the upgrade if you need to roll back.

## Account commands

Stop the server before running these commands. Replace `player` with the account's username.

```sh
./build/ms-server -data data/accounts.json -admin disable -account player
./build/ms-server -data data/accounts.json -admin enable -account player
./build/ms-server -data data/accounts.json -admin reset-password -account player
```

A reset prints a new password. Verify who owns the account and send them the password privately. They can change it under **Account**. Each of these commands signs the account out on every device.

## Server status

Use `/healthz` to check whether the server responds and `/readyz` to check whether storage is available.

Clients wait for room updates with a request the server holds open for up to 20 seconds. When the visible board is unchanged, the server can send the timer and room updates without repeating the grid. During solo play, each move refreshes the board and an idle client checks in every 15 seconds. The server accepts up to 2048 connections by default. Raise the limit with `-max-conns` for a busier server.

Restarting the server closes active rooms. Players stay signed in: a session lasts 30 days, renews while the player keeps using it, and works on up to three devices per account. The database stores only a SHA-256 hash of each session token. Changing a password signs every device out. An interrupted ranked daily still counts as an attempt.

## Rooms and rankings

Private rooms are unlisted; anyone with the room code can join. Hosts can change a room's mode and difficulty in the lobby, make race, duel and survival rooms rated, and remove a player, who then cannot rejoin that room. A duel holds two players. Rematches use a new board and keep the room code. Return to the lobby to invite new players or change the mode.

Rated games change Elo (everyone starts at 1200). In a race or survival game each player's result counts against every other player by finishing place, and leaving counts as last place. The same two players move each other's rating at most five times per UTC day. Profiles show each player's rating, ranked and casual records, and their most recent matches; the server keeps the latest 10,000 matches, while ratings and records are kept for good. Pictures are 32x32 with 256 colours.

Ranked daily games use one attempt per UTC date. The leaderboard shows the best retained result per player and category, with dates available for retained daily scores. Rankings belong to the server you connect to. Offline times do not enter the rankings.

Older clients keep working with a newer server, and newer clients fall back to polling and single moves on an older one; profiles and ratings need both updated.
