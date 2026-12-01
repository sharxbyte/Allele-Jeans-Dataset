#!/bin/bash
# Allele Collect - MAC OWNER: connect to a friend's iPhone over the network with
# VirtualHere (METHOD 1). Installs the free VirtualHere client if needed, adds
# the iPhone owner's VirtualHere address, and shows you the last click.
# Run: double-click (if blocked: right-click > Open), or  bash  + drag this file.

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$1"; }
note() { printf '    %s\n' "$1"; }

say "1/3 VirtualHere client (free)"
APP=$(ls -d /Applications/VirtualHere*.app 2>/dev/null | head -1)
if [ -z "$APP" ]; then
  note "Downloading from https://www.virtualhere.com/usb_client_software ..."
  TMP=$(mktemp -d)
  curl -fL -o "$TMP/vh.dmg" https://www.virtualhere.com/sites/default/files/usbclient/VirtualHereUniversal.dmg || { note "Download failed. Get it manually from https://www.virtualhere.com/usb_client_software"; exit 1; }
  hdiutil attach -nobrowse -quiet -mountpoint "$TMP/mnt" "$TMP/vh.dmg"
  cp -R "$TMP"/mnt/*.app /Applications/ && note "Installed to /Applications."
  hdiutil detach -quiet "$TMP/mnt"
  APP=$(ls -d /Applications/VirtualHere*.app 2>/dev/null | head -1)
fi
[ -n "$APP" ] || { note "VirtualHere could not be installed. Get it from https://www.virtualhere.com/usb_client_software"; exit 1; }
open "$APP"
note "If macOS asks to allow a system extension or 'blocked software from VirtualHere':"
note "System Settings > Privacy & Security > Allow, then open VirtualHere again."

say "2/3 Connect to the iPhone owner's computer"
read -r -p "    VirtualHere address the iPhone owner gave you (e.g. 100.101.102.103:7575): " ADDR
case "$ADDR" in *:*) ;; *) ADDR="$ADDR:7575";; esac
BIN=$(ls "$APP"/Contents/MacOS/* 2>/dev/null | head -1)
sleep 3
if [ -n "$BIN" ] && "$BIN" -t "MANUAL HUB ADD,$ADDR" >/dev/null 2>&1; then
  note "Added $ADDR to VirtualHere."
else
  note "Add it by hand: in the VirtualHere window, right-click 'USB Hubs' > Specify Hubs... > Add > $ADDR > OK."
fi

say "3/3 Use the iPhone"
note "In the VirtualHere window the iPhone owner's computer appears with the iPhone under it."
note "Right-click the iPhone > Use. (If it drops back to unused, click Use again.)"
note "The iPhone owner taps 'Trust' on the iPhone if asked."
read -r -p "    Press Return when the iPhone shows as 'In use by you'... " _
FLUTTER=$(command -v flutter || echo "$HOME/allele-flutter/bin/flutter")
if [ -x "$FLUTTER" ]; then "$FLUTTER" devices; fi
note "If the iPhone is listed, run 'Install Allele Collect.command' (choose the iPhone when asked)."
note "When finished: right-click the iPhone in VirtualHere > Stop Using."
