# PW Derivatives

A Mac app that turns finished images into the studio's JPEG derivatives — full size, 2500px, 1800px branded,
heroes, keepers and Portfolio copies — replacing the PW_Derivatives_2023.jsx Photoshop script and its droplet.
Photoshop isn't involved: the app reads, resizes, watermarks and saves the files itself, matching Photoshop's output
(same sizes, JPEG tables, sRGB profile and metadata).

## What's here

- `App/` — the app's source (Swift) and build scripts
  - `Build PW Derivatives.command` — builds, signs and installs PW Derivatives and PW Derivatives Inbox
  - `Run Comparison Test.command` — runs the app on test images into `Test Output/` (nothing real is touched)
  - `Set Up Notarisation.command` — one-off notarisation set-up for the team's Macs
  - `Inbox/` — the background helper Lightroom's After Export menu hands files to
- `PW Derivatives Recipes.json` — the shared recipes (outputs, folders, watermarks), edited in the app
- `Watermarks/` — signature and initials artwork used by the recipes
- `PW Derivatives.applescript` — the earlier stop-gap droplet replacement (kept for reference)

## Using it from Lightroom

Each recipe appears in Lightroom's After Export menu as "PW Derivatives – <recipe>". Point each export preset
(SOOC, Drafts, Finals) at its own entry. Restart Lightroom after adding or renaming a recipe.
