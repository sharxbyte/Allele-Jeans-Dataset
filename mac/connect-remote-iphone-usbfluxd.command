#!/bin/bash
# Allele Collect - MAC OWNER: connect to a friend's iPhone with usbfluxd (METHOD 2 / backup).
# Needs install-usbfluxd.command first. Keep this window open while installing the app;
# press Ctrl+C here when done to give the Mac its normal iPhone connection back.

note() { printf '    %s\n' "$1"; }
command -v usbfluxd >/dev/null 2>&1 || { note "usbfluxd is not installed. Run install-usbfluxd.command first."; exit 1; }
read -r -p "    usbfluxd address the iPhone owner gave you (e.g. 100.101.102.103:5000): " ADDR
case "$ADDR" in *:*) ;; *) ADDR="$ADDR:5000";; esac
HOST=${ADDR%:*}; PORT=${ADDR##*:}
if nc -z -G 5 "$HOST" "$PORT" 2>/dev/null; then note "Reached $ADDR."; else note "Can't reach $ADDR yet: check the VPN and that the iPhone owner is sharing. Trying anyway."; fi
note "Starting usbfluxd (asks for your Mac password). In ANOTHER window, run"
note "'Install Allele Collect.command' and choose the iPhone when asked."
note "Press Ctrl+C here when finished."
sudo usbfluxd -f -r "$ADDR"
