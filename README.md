# Control Station

A Windows tray app: screen-off and sleep timers, routines, monitor brightness (DDC/CI or a laptop's built-in screen), volume and per-app mixer, RGB lights through OpenRGB, and monitor extras such as the Samsung Odyssey OLED G6 light ring.

It works on any Windows 10/11 PC. Features that need particular hardware (light ring, OpenRGB lights, the all-screens row) only show up when the PC has them. **Settings > Customize** shows or hides each item on Home and each tab, and **Displays > Monitor library** says what each monitor model can do.

## Install on a new PC

1. On this repo's page, click **Code > Download ZIP** and unzip it.
2. Double-click **Install.bat**.

It installs to `%LOCALAPPDATA%\Control Station`, adds Start menu, Desktop and startup shortcuts, and opens the app.

## Updates

Each PC checks `version.txt` on this repo's `main` branch a couple of minutes after starting and every 6 hours. If it says a higher build than the one running, the new files are downloaded, checked, and installed, and the app restarts itself. The old copy is kept in the `backup` folder. Turn this off or check by hand in **Settings > App > Updates**.

To publish an update: bump `$AppVersion` in `SleepTimer.ps1`, put the same number in `version.txt`, and push to `main`.
