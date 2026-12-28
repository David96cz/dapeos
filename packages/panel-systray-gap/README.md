# DapeOS xfce4-panel with configurable systray spacing

Stock XFCE systray has a hardcoded icon spacing (`SPACING 2`) and the
"square icons" option only switches it to 0. This patch makes both the legacy XEmbed box and the StatusNotifier box read
`systray_gap` from `~/.config/dapeos/tray.json` (default 14) and use it for
square and non-square icons alike.

The setting is exposed in DapeOS Tray Settings. No custom panel plugin is
involved; only the native `librarysystray` allocation is changed.

Build on the target architecture:

```bash
sudo packages/panel-systray-gap/build.sh
```

The DapeOS installer and `fix-desktop.sh` install the matching prebuilt
`xfce4-panel` package and keep the DapeOS panel wrapper.
