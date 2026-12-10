#!/usr/bin/env bash
# Summon/stash the Linear web app (a Vivaldi PWA) via the niri scratchpad
# emulation, so an in-progress view isn't lost by tucking the window away.
# Matches both app-ids the PWA can get: vivaldi-<crx>-Default (native Wayland)
# and crx_<crx> (X11); the window-rule in config.kdl opens it floating.
# Needs Vivaldi with Linear installed as an app (linear.app > Install); without
# Vivaldi it just opens linear.app in the default browser.
LINEAR_CRX=bgdbmehlmdmddlgneophbcddadgknlpm
VIVALDI=""
for b in vivaldi-stable vivaldi /opt/vivaldi/vivaldi; do
  command -v "$b" >/dev/null 2>&1 && { VIVALDI="$b"; break; }
done
if [ -z "$VIVALDI" ]; then
  exec xdg-open "https://linear.app/"
fi
exec ~/.local/bin/niri-scratch.sh "^(crx_$LINEAR_CRX|vivaldi-$LINEAR_CRX-Default)\$" \
  "$VIVALDI" --profile-directory=Default --app-id="$LINEAR_CRX"
