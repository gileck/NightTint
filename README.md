# NightTint

A macOS menu bar app that changes the colors of the whole screen for night time.

- Turn night mode on and off from the menu bar.
- Adjust warmth, brightness, contrast, and the red, green and blue levels.
- Save colors as presets and switch between them with one click.
- Turn night mode on and off at set times, with a preset of your choice.
- Start at sunset, or some minutes before or after it.
- Warm up gradually: go slowly from normal colors at the start time to full colors at a later time.

Needs macOS 14 or later. It asks for no special permissions.

## Build and run

    ./scripts/build_app.sh
    open dist/NightTint.app

To install it, copy `dist/NightTint.app` to `/Applications`. Do this before you turn on "Open NightTint at login".

## Test

    swift test

To run the app without touching your real settings:

    open --env NIGHTTINT_SUITE=NightTintDemo dist/NightTint.app

## How it works

The app changes the color table (gamma table) of each display. Display calibration is kept, because
the night colors are applied on top of the normal table. macOS restores the normal colors when the app ends.

- Screenshots and screen recordings show normal colors, because the change happens after the image is made.
- Apps such as f.lux use the same table. Run only one of them at a time.
- At least one color channel always stays at 20% or more, so the screen can never go fully black.
- If you switch night mode by hand, your choice stays until the next set time.
- During a gradual warm-up, picking a preset or switching night mode off and on shows the full colors right away.
- Sunset is worked out on your Mac from the main city of your time zone. No location permission is needed.
  If you live far from that city, use the shift setting to correct the time.
- macOS can reset the table after sleep or a display change. The app checks every 5 seconds and puts it back.
