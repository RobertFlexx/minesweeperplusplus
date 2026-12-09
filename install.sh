#!/bin/sh
# Minesweeper++ installer for Linux (x86_64) and macOS (Apple silicon).
#
#   curl -fsSL https://raw.githubusercontent.com/RobertFlexx/minesweeperplusplus/main/install.sh | sh
#
# Options, after "sh -s --" when piping:
#   --version vX.Y.Z  install that release instead of the latest
#   --uninstall       remove the game; keeps saves unless --purge is also given
#   --purge           with --uninstall, also delete saves and online settings
#
# Environment: MINESWEEPER_HOME (game and saves, default
# ~/.local/share/minesweeper-plus), MINESWEEPER_BIN (launchers, default
# ~/.local/bin). On Windows shells this hands over to install.ps1.
#
# Everything runs from main at the bottom, so a partial download does nothing.

set -eu

REPO="RobertFlexx/minesweeperplusplus"

say() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

# quote wraps a value in single quotes for a generated shell script.
quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# desktop_exec quotes a path for the Exec key of a .desktop file.
desktop_exec() { printf '"%s"' "$(printf '%s' "$1" | sed -e 's/[\\"`$]/\\&/g' -e 's/%/%%/g')"; }

fetch() {
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL --retry 3 --proto "$PROTO" --proto-redir "$PROTO" -o "$2" "$1"
	elif command -v wget >/dev/null 2>&1; then
		if [ "$PROTO" = =https ]; then wget -q --https-only -O "$2" "$1"; else wget -q -O "$2" "$1"; fi
	else
		die "install curl or wget first"
	fi
}

sha256() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d ' ' -f 1
	elif command -v shasum >/dev/null 2>&1; then
		shasum -a 256 "$1" | cut -d ' ' -f 1
	else
		return 1
	fi
}

detect_asset() {
	os=$(uname -s)
	arch=$(uname -m)
	case "$os" in
	Linux)
		case "$arch" in
		x86_64 | amd64) ASSET=minesweeper-plus-linux-x86_64.tar.gz ;;
		*) die "no Linux build for $arch yet; build from source: https://github.com/$REPO#build-it-yourself" ;;
		esac
		PLATFORM=linux
		;;
	Darwin)
		# A Terminal running under Rosetta reports x86_64 on Apple silicon.
		if [ "$arch" = x86_64 ] && [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" = 1 ]; then
			arch=arm64
		fi
		case "$arch" in
		arm64 | aarch64) ASSET=minesweeper-plus-macos-arm64.tar.gz ;;
		*) die "no build for Intel Macs yet; build from source: https://github.com/$REPO#build-it-yourself" ;;
		esac
		PLATFORM=macos
		;;
	MINGW* | MSYS* | CYGWIN*)
		PLATFORM=windows
		;;
	*)
		die "unsupported system: $os"
		;;
	esac
}

config_dir() {
	if [ "$PLATFORM" = macos ]; then
		printf '%s/Library/Application Support/minesweeper-plus' "$HOME"
	else
		printf '%s/minesweeper-plus' "${XDG_CONFIG_HOME:-$HOME/.config}"
	fi
}

install_windows() {
	command -v powershell.exe >/dev/null 2>&1 || die "run install.ps1 from PowerShell instead"
	say "Handing over to the Windows installer..."
	MINESWEEPER_VERSION=$VERSION MINESWEEPER_UNINSTALL=$UNINSTALL MINESWEEPER_PURGE=$PURGE \
		powershell.exe -NoProfile -ExecutionPolicy Bypass -Command \
		"irm https://raw.githubusercontent.com/$REPO/main/install.ps1 | iex"
}

uninstall() {
	rm -f "$BIN_DIR/minesweeper" "$BIN_DIR/minesweeper-online"
	rm -rf "$APP_DIR/bin"
	rm -f "$APPS_DIR/minesweeper-plus.desktop" "$APPS_DIR/minesweeper-plus-online.desktop"
	if [ "$PURGE" = 1 ]; then
		rm -rf "$APP_DIR" "$(config_dir)"
		say "Removed Minesweeper++, its saves and online settings."
	else
		rmdir "$APP_DIR" 2>/dev/null || :
		say "Removed Minesweeper++. Saves remain in $APP_DIR (use --purge to delete them)."
	fi
}

write_launcher() {
	# $1 launcher path, $2 binary name
	{
		printf '#!/bin/sh\n'
		printf '# Minesweeper++ launcher. The game keeps its save in this folder.\n'
		printf 'cd %s && exec %s "$@"\n' "$(quote "$APP_DIR")" "$(quote "$APP_DIR/bin/$2")"
	} >"$1.new"
	chmod 755 "$1.new"
	mv -f "$1.new" "$1"
}

write_desktop() {
	# $1 file, $2 name, $3 binary, $4 comment
	{
		printf '[Desktop Entry]\nType=Application\nName=%s\nComment=%s\n' "$2" "$4"
		printf 'Exec=%s\nPath=%s\n' "$(desktop_exec "$APP_DIR/bin/$3")" "$APP_DIR"
		printf 'Icon=applications-games\nTerminal=false\nCategories=Game;LogicGame;\n'
	} >"$1"
}

install_game() {
	tmp=$(mktemp -d 2>/dev/null || mktemp -d -t minesweeper)
	trap 'rm -rf "$tmp"' EXIT
	trap 'exit 1' HUP INT TERM

	if [ -n "$VERSION" ]; then
		base="$BASE_URL/download/$VERSION"
		label=$VERSION
	else
		base="$BASE_URL/latest/download"
		label=latest
		if command -v curl >/dev/null 2>&1; then
			tag=$(curl -fsSLI --proto "$PROTO" --proto-redir "$PROTO" -o /dev/null -w '%{url_effective}' "$BASE_URL/latest" 2>/dev/null | sed -n 's#.*/tag/##p')
			[ -z "$tag" ] || label=$tag
		fi
	fi

	say "Downloading Minesweeper++ $label for $PLATFORM..."
	fetch "$base/$ASSET" "$tmp/$ASSET" || die "download failed: $base/$ASSET"

	if fetch "$base/SHA256SUMS" "$tmp/SHA256SUMS" 2>/dev/null; then
		want=$(awk -v f="$ASSET" '$2 == f || $2 == "*" f { print $1 }' "$tmp/SHA256SUMS")
		[ -n "$want" ] || die "SHA256SUMS has no entry for $ASSET"
		got=$(sha256 "$tmp/$ASSET") || die "install sha256sum or shasum to verify the download"
		[ "$got" = "$want" ] || die "checksum mismatch for $ASSET; try again later"
		say "Checksum verified."
	else
		warn "this release publishes no checksums; relying on HTTPS alone"
	fi

	mkdir -p "$tmp/x"
	tar -xzf "$tmp/$ASSET" -C "$tmp/x"
	for b in minesweeper minesweeper-online; do
		[ -f "$tmp/x/$b" ] || die "$b missing from $ASSET"
	done

	mkdir -p "$APP_DIR/bin" "$BIN_DIR"
	for b in minesweeper minesweeper-online; do
		# Replace by rename so a running copy keeps working.
		cp "$tmp/x/$b" "$APP_DIR/bin/.$b.new"
		chmod 755 "$APP_DIR/bin/.$b.new"
		mv -f "$APP_DIR/bin/.$b.new" "$APP_DIR/bin/$b"
		write_launcher "$BIN_DIR/$b" "$b"
	done
	if [ "$PLATFORM" = macos ]; then
		xattr -cr "$APP_DIR/bin" 2>/dev/null || :
	fi

	if [ "$PLATFORM" = linux ]; then
		mkdir -p "$APPS_DIR"
		write_desktop "$APPS_DIR/minesweeper-plus.desktop" "Minesweeper++" minesweeper "Classic Minesweeper with daily puzzles"
		write_desktop "$APPS_DIR/minesweeper-plus-online.desktop" "Minesweeper++ Online" minesweeper-online "Minesweeper++ with online multiplayer"
		command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$APPS_DIR" 2>/dev/null || :
		if command -v ldd >/dev/null 2>&1; then
			missing=$(ldd "$APP_DIR/bin/minesweeper-online" 2>/dev/null | awk '/not found/ { print $1 }' | tr '\n' ' ')
			[ -z "$missing" ] || warn "missing system libraries: $missing(install your distribution's OpenGL and X11 packages)"
		fi
	fi

	say "Installed Minesweeper++ $label to $APP_DIR"
	case ":$PATH:" in
	*":$BIN_DIR:"*) say "Run: minesweeper   or   minesweeper-online" ;;
	*)
		say "Run: $BIN_DIR/minesweeper   or   $BIN_DIR/minesweeper-online"
		say "To run them by name, add this to your shell profile:"
		say "  export PATH=\"$BIN_DIR:\$PATH\""
		;;
	esac
}

main() {
	VERSION=${MINESWEEPER_VERSION:-}
	UNINSTALL=0
	PURGE=0
	while [ $# -gt 0 ]; do
		case "$1" in
		--version)
			[ $# -ge 2 ] || die "--version needs a value, such as v1.2.0"
			VERSION=$2
			shift 2
			;;
		--version=*)
			VERSION=${1#--version=}
			shift
			;;
		--uninstall) UNINSTALL=1 && shift ;;
		--purge) PURGE=1 && shift ;;
		-h | --help)
			sed -n '2,15p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//' || :
			exit 0
			;;
		*) die "unknown option: $1" ;;
		esac
	done
	case "$VERSION" in
	'' | v[0-9]*) ;;
	[0-9]*) VERSION=v$VERSION ;;
	*) die "versions look like v1.2.0" ;;
	esac

	[ -n "${HOME:-}" ] || die "HOME is not set"
	detect_asset
	if [ "$PLATFORM" = windows ]; then
		install_windows
		return
	fi

	APP_DIR=${MINESWEEPER_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/minesweeper-plus}
	BIN_DIR=${MINESWEEPER_BIN:-$HOME/.local/bin}
	APPS_DIR=${XDG_DATA_HOME:-$HOME/.local/share}/applications
	BASE_URL=${MINESWEEPER_BASE_URL:-https://github.com/$REPO/releases}
	# Only a mirror or test server given as http:// may use plain HTTP.
	PROTO==https
	case "$BASE_URL" in http://*) PROTO='=http,https' ;; esac

	if [ "$UNINSTALL" = 1 ]; then
		uninstall
	else
		install_game
	fi
}

main "$@"
