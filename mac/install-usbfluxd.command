#!/bin/bash
# Allele Collect - MAC OWNER: install usbfluxd (METHOD 2 / backup), one time.
# Builds Corellium's free open-source usbfluxd from https://github.com/corellium/usbfluxd
# Run: double-click (if blocked: right-click > Open), or  bash  + drag this file.

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$1"; }
note() { printf '    %s\n' "$1"; }
fail() { printf '\n\033[1;31mStopped: %s\033[0m\n' "$1"; exit 1; }

if command -v usbfluxd >/dev/null 2>&1; then note "usbfluxd is already installed: $(command -v usbfluxd)"; exit 0; fi

say "1/3 Homebrew (free package manager, https://brew.sh)"
if ! command -v brew >/dev/null 2>&1; then
  read -r -p "    Homebrew is not installed. Install it now (asks for your Mac password)? [Y/n] " A
  case "$A" in [nN]*) fail "Homebrew is needed to build usbfluxd.";; esac
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || fail "Homebrew install failed."
  [ -x /opt/homebrew/bin/brew ] && eval "$(/opt/homebrew/bin/brew shellenv)"
  [ -x /usr/local/bin/brew ] && eval "$(/usr/local/bin/brew shellenv)"
fi

say "2/3 Build tools"
brew install autoconf automake libtool pkg-config libplist || fail "Could not install the build tools."

say "3/3 Building usbfluxd"
SRC="$HOME/usbfluxd-src"
rm -rf "$SRC"
git clone --depth 1 https://github.com/corellium/usbfluxd.git "$SRC" || fail "Download failed."
cd "$SRC" || exit 1
export PKG_CONFIG_PATH="$(brew --prefix)/lib/pkgconfig:$PKG_CONFIG_PATH"
./autogen.sh && make && sudo make install || fail "Build failed. See https://github.com/corellium/usbfluxd for current requirements."
note "Installed. Connect with connect-remote-iphone-usbfluxd.command."
