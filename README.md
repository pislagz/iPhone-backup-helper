# iPhone Backup Helper

A small macOS menu-bar app that backs up your iPhone or iPad to your Mac, over USB or Wi-Fi, on a schedule and under conditions you choose (time window, battery level, Mac on power, free space on this Mac ...). Think "iMazing Mini", without a backup viewer.

- **Finder-compatible.** Backups are ordinary MobileSync backups in `~/Library/Application Support/MobileSync/Backup/<UDID>/`. Finder lists them and restores them. Backups made in Finder count too. There is one incremental backup per device (no snapshots).
- **Encrypted and unencrypted** backups both work. The iPhone does the encrypting, so the app never needs (or sees) your backup password. Each device shows a lock icon for its encryption status. Setting or changing the password stays in Finder.
- **Fully offline.** No internet access, no updater, no analytics, no crash reporting. The app only talks to Apple's local device service (`/var/run/usbmuxd`) and, for Wi-Fi backups, to the phone on your LAN. See [`docs/OFFLINE.md`](docs/OFFLINE.md) for how this is enforced and how to verify it with a firewall.
- **Self-contained.** The libimobiledevice libraries it needs are built from source and shipped inside the app. No Homebrew needed.
- Requires **macOS 13 Ventura or later** (Apple silicon and Intel).

## Install

The app is ad-hoc signed (not notarized), so the first launch needs one extra click.

1. Download the build: on GitHub open the latest successful run of the **CI** workflow for this branch (Actions tab) and download the artifact **iPhone-Backup-Helper**. GitHub wraps it in its own zip, so unzip twice: the inner `iPhone-Backup-Helper.zip` contains `iPhone Backup Helper.app` and an `INSTALL.txt`. With the GitHub CLI: `gh run download <run-id> -n iPhone-Backup-Helper`.
2. Move `iPhone Backup Helper.app` to `/Applications`.
3. **Right-click the app → Open → Open** (once). If macOS still refuses ("cannot be opened because the developer cannot be verified"), open System Settings → Privacy & Security and click "Open Anyway" next to the message. As a last resort: `xattr -dr com.apple.quarantine "/Applications/iPhone Backup Helper.app"`.
4. **Grant Full Disk Access**: System Settings → Privacy & Security → Full Disk Access → add `iPhone Backup Helper` and switch it on. macOS protects the MobileSync folder; without this the app can't write backups or read the date of the last one. **Quit and reopen the app after enabling it.** The menu shows a banner with a button for this until it works.
5. The first time you connect an iPhone, tap **Trust** on the phone (and enter its passcode). The first Wi-Fi use may show a macOS "Local Network" prompt: allow it.
6. For **Wi-Fi backups**: in Finder select the iPhone and tick **"Show this iPhone when on Wi-Fi"**, then Apply (one time per device). Without it, only USB works.
7. Optional: Settings → General → **Launch at login**. macOS may ask you to approve it in System Settings → General → Login Items.

## Use

The app has two modes (Settings → General → **App mode**):

- **Menu bar (default).** The app lives in the menu bar and keeps running there. **Left-click** the iPhone icon for the device list (Back up now, schedule status). **Right-click** (or ctrl-click) it for **Settings…** and **Quit iPhone Backup Helper**. The device list has a small **gear** at the right end of its title row that opens Settings. Under the title, one grey line summarises several devices ("2 of 3 backed up today"); with a single device it only appears for a problem the row doesn't show (Full Disk Access missing, disk full). Opening the app from Applications (or double-clicking it again) shows only the **Settings** window; closing that window doesn't quit the app. A login-item start shows no window. The Dock icon only appears while Settings is open (or always, with Settings → General → **Show icon in Dock**). On MacBooks with a notch, macOS can hide the icon when the menu bar is full: remove other menu-bar items, or switch to Windows mode (see Troubleshooting below).
- **Windows (no menu-bar icon).** No menu-bar icon; the Dock icon is always shown. Opening the app or clicking its Dock icon opens the device window; Settings opens as its own window. Closing windows keeps the app (and its schedules) running; quit with Settings › General › **Quit**, ⌘Q or the Dock menu. The switch applies immediately, no restart.

- **Each device row** shows its name, model, iOS version and whether its backups are encrypted (e.g. `iPhone 14 Pro · iOS 18.2 · Encrypted`), battery level (with a bolt while charging), a USB or Wi-Fi icon, and the time of the last backup (Finder backups included) with the size of its backup on disk, e.g. `Last backup: Today at 20:04 · 48.2 GB` (the size needs Full Disk Access; without it only the time is shown). Devices you connected before stay in the list with a grey "Not connected" label (hover it for when the device was last seen). The phone icon on the left shows that device's own state with the same badges as the menu-bar icon (padlock = waiting for passcode/Trust, smoothly turning ring = backing up (one turn per second), orange ! = overdue or needs action, ✓ = backed up today, including manual and Finder backups; none otherwise). The phone glyph is greyed only when the device is not connected (the badge stays bright; automatic backups on or off makes no difference); hover the icon for a one-line status. The next scheduled window and the **Back up now** button share one line; every status line is a single line, with the full text in its hover tooltip.
- **Back up now** (on the "Next:" line of each row) is always enabled. On a connected device it starts the backup at once; a progress bar with a round **ⓧ** stop button at its right and a grey line below it ("Backing up 42% · about 6 min left") show while it runs; clicking the ⓧ stops the backup cleanly (no confirmation) and the row says "Backup stopped". If another device is being backed up, this one shows **Queued** and starts when its turn comes (one backup at a time; Cancel removes it from the queue).
- **Pending backup.** If the device is not connected (or the attempt fails), the click becomes a *pending backup* that lasts **15 minutes**: the line turns into `Waiting for iPhone…   14:55  Cancel` (or `Enter passcode on iPhone…`, `Retrying…`; the countdown is the time left of the 15 minutes), and the backup starts as soon as the device connects (USB or Wi-Fi). After a failed attempt (passcode not entered, device dropped, ...) it retries every **1 minute**. The Mac is kept awake meanwhile. A scheduled backup due in the same period doesn't run twice: one backup, and a success ends the pending state. When the 15 minutes run out, a grey line says why (`Didn't back up: iPhone wasn't connected`); it goes away with the next successful backup or Back up now click, and no notification is sent. The pending state is not kept across an app restart. The underlined **Cancel** on that line ends the pending backup (no message).
- **Settings…** opens the settings window:
  - per device: a summary card at the top (the same device row as in the device list: icon with badge, battery, connection, last backup, and the Next / Back up now, pending or progress line, live), then automatic backups on/off, frequency (daily, every N hours, or on chosen weekdays), time window (may cross midnight), a battery limit (don't start below 10 / 15 / 20 / 30 %, optionally ignored while charging), USB only or USB + Wi-Fi, require the Mac on AC power, free space on this Mac, minimum time since the last successful backup, how long to wait for the passcode, retry interval (1–3 minutes, default 3, for as long as the backup is still due), and "Forget device" (removes the device and its settings; never its backups);
  - general: launch at login and whether to show the reminder under the menu-bar icon.
- Under a device with automatic backups on, the menu says what happens next: `Next: today 20:00–23:00`, `Waiting: battery 14% < 20%`, `Queued: …`, `Waiting: retry in 2 min`. An orange line `! No backup since 30 Nov, you are 4 scheduled backups behind` appears under the device name when scheduled windows were missed.
- **Show Log** (Settings › General › Advanced) reveals the log file (`~/Library/Logs/iPhoneBackupHelper/`). It contains no passwords.
- **Quit** (Settings › General, bottom, or right-click the menu-bar icon, or ⌘Q) during a backup cancels it cleanly first (partial files removed, the iPhone's sync lock released), which can take a few seconds.

### Restoring

Restores happen in Finder, as always: select the iPhone → **Restore Backup…** and pick the backup.

## What to expect (limits)

- **The iPhone asks for its passcode at the start of every local backup** (iOS 16.1 and later). That can't be bypassed, so a fully unattended overnight backup is impossible. A locked iPhone does not stop a backup from starting (like iMazing, the app starts it and the iPhone shows its passcode prompt on the lock screen); only if the iPhone refuses because it was never unlocked since its restart does the attempt fail and get retried. The app shows a one-line message under the menu-bar icon ("Enter the passcode on … to start the scheduled backup", repeated at every attempt), waits (5 minutes by default, configurable), and if nobody unlocks the phone it stops and tries again 3 minutes later, for as long as the backup is still due.
- Wi-Fi backups need the phone awake or charging, on the same network, with Finder's Wi-Fi sync option on. A phone that is asleep may not be reachable.
- **Finder syncing or restoring the phone while the app runs** (no need to quit it): when a backup start finds the phone's sync lock held by someone else, or a phone that read fine before comes back erased (pairing or activation gone: a restore wipes it), the device row says a grey **"Finder is using this iPhone"** and Back up now is disabled. For that device the app then makes **no contact at all**: no battery/info reads, no Wi-Fi reachability reads, no scheduled, pending or retried backups, and no error badge or Trust reminder in the menu bar. Other devices carry on. A restore reboots the phone one or more times, so the hands-off period (10 minutes, one constant in `FinderGuard.Timing`) starts again each time the phone reappears, and it also lasts while the phone is away (up to an hour). A pending Back up now just waits, and running out of time because of Finder leaves no "Missed …" line. Every switch on/off is in the log (Show Log, category `finder-guard`). Separately, any phone that reappears after a disconnect is left alone for 30 seconds before the first read, so the app never races Finder's own reconnect.
- **Another app syncing the same phone** at the same time: the app leaves the other sync alone and tries again later (see above).
- **Keep the Mac awake during backup windows** (Settings › General, on by default): while a device with automatic backups is inside its window and not backed up yet, and the Mac is on AC power, the app prevents idle sleep (a `PreventUserIdleSystemSleep` assertion, no admin rights), so the Mac doesn't doze off with the screen off or locked (you stay logged in). Closing a MacBook's lid still puts it to sleep unless an external display is connected.
- **Deleted backups.** If you delete a device's backup in Finder › Manage Backups, its row shows `Last backup: never` within 10 minutes (or as soon as you open the popover, device window or Settings).
- If the **Mac sleeps** mid-backup, the backup is stopped cleanly and started again after wake-up if it's still due. While a backup runs, the Mac is kept awake (idle sleep only).
- If the phone is **unplugged or the disk fills up** mid-backup, the run stops cleanly. The previous backup stays intact and the app tries again later.
- No backup viewer, no snapshots or history, no custom backup location, no automatic updates (to update, install a newer build manually).
- The Applications list in a *first* backup made by this app may be empty in Finder's backup list. The phone restores from the backup's manifest regardless. (Backups that Finder made earlier keep their list.)
- Built and unit-tested in CI. Real-device behaviour has to be checked by hand: see [`docs/TESTING.md`](docs/TESTING.md).

## Troubleshooting

- **I can't see the menu-bar icon.** When the menu bar is full, macOS hides the icon (on MacBooks with a notch, extra icons vanish behind the notch). The app still runs. If it detects this, a manual launch shows a notice (and a login-item start posts a notification) with a **Switch to Windows mode** button; Settings › General also shows a warning next to **App mode**. Windows mode needs no menu-bar icon: the app uses a Dock icon and a regular window. Switch any time in Settings › General › App mode. The detection is a heuristic and can be wrong; "Don't show this again" silences the notice.

## Uninstall

1. Quit the app: Settings › General › **Quit iPhone Backup Helper**, or right-click the menu-bar icon › **Quit iPhone Backup Helper** (⌘Q in Windows mode).
2. Remove it from Login Items: System Settings › General › Login Items (or turn off Settings › General › **Launch at login** before quitting).
3. Delete **iPhone Backup Helper.app** from `/Applications`.
4. Optional, delete its settings and logs:
   - `~/Library/Application Support/iPhoneBackupHelper/` (`settings.json`, `devices.json`, `state.json`)
   - `~/Library/Logs/iPhoneBackupHelper/`
5. Remove it from System Settings › Privacy & Security › **Full Disk Access** (select it, press −).

Your backups in `~/Library/Application Support/MobileSync/Backup` belong to Finder and are **not** deleted by any of this. Manage or delete them in Finder › (select the iPhone) › **Manage Backups…**.

## Documents

- [`docs/PLAN.md`](docs/PLAN.md): research, architecture and binding decisions.
- [`docs/TASKS.md`](docs/TASKS.md): milestones M1–M4.
- [`docs/DECISIONS-FOR-PP.md`](docs/DECISIONS-FOR-PP.md): every judgement call made along the way.
- [`docs/TESTING.md`](docs/TESTING.md): manual test checklist for a real Mac and iPhone.
- [`docs/OFFLINE.md`](docs/OFFLINE.md): offline design and firewall verification (LuLu, Little Snitch, pf).

## Build from source

Needs a Mac with Xcode command line tools. CI does exactly this.

```sh
scripts/build-deps.sh       # libplist, libimobiledevice-glue, libusbmuxd, libimobiledevice, OpenSSL -> vendor/ (universal)
swift test                  # unit tests (no device needed)
scripts/make-app.sh         # dist/iPhone Backup Helper.app and dist/iPhone-Backup-Helper.zip
scripts/check-offline.sh    # fails if the bundle or sources could use the network
```

## Licenses

- **iPhone Backup Helper** itself: no license has been chosen yet (open question in `docs/DECISIONS-FOR-PP.md`).
- Bundled libraries, linked **dynamically** as separate dylibs in `Contents/Frameworks` so they can be replaced:
  - [libimobiledevice](https://github.com/libimobiledevice/libimobiledevice), [libimobiledevice-glue](https://github.com/libimobiledevice/libimobiledevice-glue), [libplist](https://github.com/libimobiledevice/libplist): **LGPL-2.1**
  - [libusbmuxd](https://github.com/libimobiledevice/libusbmuxd): **LGPL-2.1** (its `usbmuxd` tools are GPL-2.0 and are not built or shipped)
  - [OpenSSL 3.x](https://github.com/openssl/openssl): **Apache-2.0**, linked statically into libimobiledevice
- The exact versions/commits, source locations and license texts are inside the app: `iPhone Backup Helper.app/Contents/Resources/Licenses/` (start with `VERSIONS.txt`). The source of each library is public at the commits listed there; `scripts/build-deps.sh` rebuilds them. Because the libraries are separate dylibs, you can rebuild and swap any of them.
- The backup driver is our own Swift code written against the libimobiledevice library API. No code from libimobiledevice's GPL command-line tools was copied.
