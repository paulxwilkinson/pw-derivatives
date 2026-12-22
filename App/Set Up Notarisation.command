#!/bin/bash
# One-off: stores your notarisation credentials in the keychain as "PWNotary",
# so future builds are notarised and open cleanly on the team's Macs.
# You'll need your Apple ID, your Team ID (developer.apple.com → Membership),
# and an app-specific password (appleid.apple.com → Sign-In and Security).
xcrun notarytool store-credentials PWNotary
read -n1 -p "Press a key to close"
