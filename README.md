# Control Station

A Windows tray app: screen-off and sleep timers, routines, monitor brightness (DDC/CI or a laptop's built-in screen), volume and per-app mixer, RGB lights through OpenRGB, and monitor extras such as the Samsung Odyssey OLED G6 light ring.

It works on any Windows 10/11 PC. Features that need particular hardware (light ring, OpenRGB lights, the all-screens row) only show up when the PC has them. **Settings > Customize** shows or hides each item on Home and each tab, and **Displays > Monitor library** says what each monitor model can do.

## Install on a new PC

1. On this repo's **Releases** page, download the latest release's *Source code (zip)* and unzip it.
2. Double-click **Install.bat**.

It installs to `%LOCALAPPDATA%\Control Station`, adds Start menu, Desktop and startup shortcuts, and opens the app.

## Updates

Each PC checks this repo's latest release a couple of minutes after starting and every 6 hours. A release tagged `v<build>` that is higher than the running build is downloaded, checked, and installed, and the app restarts itself. The old copy is kept in the `backup` folder. Turn this off or check by hand in **Settings > App > Updates**.

To publish an update: bump `$AppVersion` in `SleepTimer.ps1`, commit, and create a release tagged `v<that number>`.
