## Kindle Bluetooth Setup for KOReader

[中文文档](README.md)

This is a standalone KOReader plugin for preparing and pairing Classic Bluetooth HID devices on Kindle, such as controllers, remotes, and keyboards.

It is intentionally separate from `kindlebtcontroller.koplugin`:

- `kindlebtsetup.koplugin`: system prep, scan, pairing, input device discovery, rollback.
- `kindlebtcontroller.koplugin`: reads `/dev/input/eventX` and maps button events to KOReader actions.

### Safety Warning

After explicit confirmation, this plugin modifies Kindle system files:

- `/usr/local/bin/dev_is_keyboard.sh`
- `/etc/udev/rules.d/99-bt-keyboard.rules`
- `/usr/bin/dmcc.sh`
- `/mnt/us/DISABLE_CORE_DUMP`
- `/mnt/us/DISABLE_CORE_DUMP_ALERT`

The plugin creates a transactional backup before writing files and provides one-tap rollback. Unknown or unverified Kindle models require an extra confirmation. Do not run system prep on older Kindle models known to be incompatible with the HID pairing method.

### Features

- Environment check for Kindle status, Bluetooth state, system file state, and latest backup.
- One-tap system prep for the udev rule and helper script needed by Bluetooth HID devices.
- Bluetooth scan using `ace_bt_cli` `classic scan` when available.
- Manual MAC fallback when HID devices are filtered from scan results.
- Paired device list from Kindle Bluetooth configuration.
- Input path discovery through `/sys/class/input/event*/device/name`.
- Optional write-back to `settings/kindlebtcontroller.lua` while preserving key mappings.
- One-tap rollback for system files, plugin-created markers, and the previous controller `device_path`.

### Limitations

- v1 targets Classic BR/EDR Bluetooth HID. BLE HID is not supported.
- Kindle `classic scan` may filter non-audio HID devices, so an empty scan does not necessarily mean the device cannot pair.
- Devices requiring PIN entry or device-side confirmation are not force-handled; the plugin shows raw `ace_bt_cli` output for troubleshooting.
- Rollback does not delete Kindle paired Bluetooth records, to avoid removing existing audio devices or user pairings.

### Installation

Copy the plugin directory into KOReader's plugin directory:

```sh
cp -r plugin/kindlebtsetup.koplugin /mnt/us/koreader/plugins/
```

Restart KOReader, then open "Bluetooth Setup Wizard" from the tools menu.

### Recommended Flow

1. Open "Environment Check".
2. Run "One-Tap System Prep".
3. Put the Bluetooth device into pairing mode.
4. Run "Scan Bluetooth Devices".
5. If scan does not show the HID device, use "Pair by MAC Address".
6. After pairing, save the discovered input path to the controller plugin from the result screen or paired device list.
7. Open `kindlebtcontroller.koplugin` to test buttons and configure mappings.

### Backup and Rollback

Each system prep creates:

```text
/mnt/us/kindlebtsetup-backups/<timestamp>/manifest.lua
/mnt/us/kindlebtsetup-backups/latest
```

One-tap rollback reads the latest backup:

- Existing original files are restored from backup.
- Files that did not exist before are deleted.
- CoreDump markers are deleted only if this plugin created them.
- The controller plugin `device_path` is restored to the value recorded before system prep.
- Kindle paired Bluetooth device records are left untouched.

### Debugging

The plugin displays raw `ace_bt_cli` output. In KOReader logs, search for:

```text
Kindle BT Setup
```

If scanning does not find your device, check:

- The device is Classic Bluetooth HID, not BLE-only.
- The device is in pairing mode.
- The device is not connected to a phone, computer, or other host.
- The MAC address is correct.
