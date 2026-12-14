# KVM Mouse Switch

A macOS menu bar app that moves a Bluetooth mouse to another computer when you press the
button on your KVM switch.

A KVM moves the monitors and USB devices from one Mac to the other, but a Bluetooth mouse stays
paired with the Mac it was on. KVM Mouse Switch notices that the KVM has taken a USB device away
from this Mac (for example the keyboard) and tells the mouse to jump to another Easy-Switch
channel, the same thing the button under the mouse does.

It talks to the mouse over Logitech's HID++ 2.0 protocol (feature `0x1814`, Change Host), so it
works with Logitech mice and keyboards that have Easy-Switch and are connected over Bluetooth.
It was tested with an MX Vertical. The UI is in Polish.

## Features

- Menu bar status: the mouse, its current channel, and whether the KVM is at this Mac.
- Buttons to move the mouse to channel 1, 2 or 3 by hand.
- Automatic switching when the KVM button is pressed, triggered by a USB device you choose.
- Switch rules per channel: "mouse on channel 1 → go to channel 2", "on 2 → go to 1", or
  "stay" for any channel.
- Ignores the USB device dropping out during sleep and wake.
- Launch at login, Input Monitoring permission check, event log.

## How it works

1. Pair the mouse with each Mac on its own Easy-Switch channel, for example channel 1 for this Mac
   and channel 2 for the other one.
2. Install the app on both Macs and pick the same trigger device and the same rules on both.
3. Press the KVM button. The Mac that loses the KVM sees the trigger device disappear and, after
   0.7 s, sends the mouse to the channel from its rules. The other Mac does nothing; the mouse
   reconnects to it on its own.

Only the Mac the mouse is connected to can send the command, so each Mac handles the presses
that take the KVM away from it.

## Requirements

- macOS 13 or newer, Apple silicon or Intel.
- A Logitech mouse or keyboard with Easy-Switch, connected over Bluetooth.
- A KVM that moves at least one USB device between the Macs.
- The Input Monitoring permission (System Settings → Privacy & Security → Input Monitoring).
  macOS needs it to open the mouse's HID++ interface.

## Install

Download the DMG from [Releases](../../releases), drag the app to Applications and start it.
Then open the menu bar icon, grant Input Monitoring and pick the trigger device in Settings.

## Build

```sh
./scripts/build-app.sh --no-notarize   # build and sign
./scripts/build-app.sh                 # build, sign, notarize and make a DMG
```

The script builds a universal app into `build/`, signs it with the first
`Developer ID Application` certificate in the keychain (override with `SIGN_IDENTITY`) and,
unless `--no-notarize` is given, notarizes the app and the DMG with an App Store Connect API key.
It reads `keyId`, `issuerId` and `p8Path` from `~/.appstoreconnect/fastlane-cli.json`
(override with `ASC_CONFIG`).

## Command line tool

The build also produces `build/mx-kvm-switch` for diagnostics. Run it from a terminal that has
the Input Monitoring permission.

```sh
mx-kvm-switch info                          # mouse and current channel
mx-kvm-switch switch 2                      # move the mouse to channel 2
mx-kvm-switch switch-by-rules --rules 1>2,2>1
mx-kvm-switch list-usb                      # trigger device candidates
mx-kvm-switch watch-usb                     # log USB devices appearing and disappearing
mx-kvm-switch -v info                       # print HID++ traffic
```

## Limitations

- If a Mac is asleep or off when you press the KVM button, it cannot send the mouse away. Use the
  Easy-Switch button on the mouse.
- The trigger is a USB device disappearing. Unplugging that device by hand also moves the mouse.

## License

MIT. Logitech, MX and Easy-Switch are trademarks of Logitech. This project is not affiliated
with Logitech.
