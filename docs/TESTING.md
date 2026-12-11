# Manual test checklist (real Mac + real iPhone)

CI only runs unit tests against fakes, so everything that touches a real device is checked here. Tick each item and note the macOS version, iOS version, USB or Wi-Fi, and the result. Do the whole list once per release candidate.

## Setup

- A Mac on macOS 13 or later (ideally also one on the newest macOS). An iPhone on a current iOS, and if you can, a second device (an older iPhone or an iPad) for the queue test.
- Install the CI artifact as in the README (right-click → Open, Full Disk Access, restart the app). After launch the Settings window opens (Menu bar mode); the menu-bar icon may be hidden by the notch.
- Pair the iPhone with this Mac (tap "Trust" on the phone). For Wi-Fi: Finder → select the iPhone → "Show this iPhone when on Wi-Fi" → Apply.
- Have a way to see the log: Settings › General › Advanced › Show Log (`~/Library/Logs/iPhoneBackupHelper/iPhoneBackupHelper.log`).
- Know where backups go: `~/Library/Application Support/MobileSync/Backup/<UDID>/`.
- Delete or move away any old backup of the test phone if you want to see a first (full) backup too. Never test destructive steps on the only copy of a backup you need.

## 1. Discovery and display

- [ ] Plug in the iPhone by USB: it appears within a few seconds with name, model, iOS version, battery % (and the bolt when charging), lock icon (encrypted or not), USB icon, "Last backup" time.
- [ ] Unplug: the row stays; only the phone icon and name fade; top right shows grey "Not connected" (hover: "Last seen …"); the line below reads just `Last backup: … · size` on one line.
- [ ] **Row icon (popover and Windows-mode window)**: backed up today → ✓ at the bottom right of the row's phone; none if the last backup was yesterday (and at 00:00 the ✓ goes within a minute). Hover the icon: "Backed up today at HH:MM".
- [ ] Unplug a device with ✓: the phone glyph greys out, the ✓ stays fully bright; hover: "Not connected · backed up today at …". Plug in again: whole icon full white/black.
- [ ] Automatic backups off for the device (connected): glyph at full brightness like any other (the glyph dims only when not connected); ✓ still there after a manual Back up now. Not connected + automatic off: glyph dimmed, badge bright.
- [ ] Back up now with a locked phone / before Trust: padlock on the row (also with automatic off); during the transfer: spinner ring only on that device's row (other rows stay still); hover "Backing up 42%".
- [ ] Overdue device or disk full / missing Full Disk Access: orange "!" on the row (the only coloured badge; the menu-bar icon stays black/white). No ✓✓ ever in the list. Check light and dark mode, and an iPad if available.
- [ ] Popover layout: model line ends "· Encrypted" / "· Not encrypted" (no padlock icon in the row); "Next: …" and **Back up now** sit on the same line; no status line wraps (long ones truncate with …, full text on hover); no blue focus ring on a button when the popover opens. No bottom bar or bottom divider. The title row has a plain grey gear at its right end (vertically centred on the title, right edge aligned with the Back up now button, tints darker on hover, tooltip "Settings…", no focus ring until Tab); **Back up now** is the only bezel button. Summary line (small, grey, one line, truncates with a tooltip, no icon) directly under the title: with two or more devices e.g. "2 of 3 backed up today" / "All backed up"; with one device nothing, unless a problem the row doesn't show applies ("Full Disk Access needed", "Disk full: …", orange). Overdue / backing up / pending for a single device appear only in the row.
- [ ] Locked phone: the row says the status can't be read but a backup can still start (see section 9). Untrusted Mac (Reset Location & Privacy on the phone): "Tap Trust …", and after tapping Trust it recovers without restarting the app.
- [ ] Wi-Fi: with the cable unplugged and "Show this iPhone when on Wi-Fi" on, the phone shows the Wi-Fi icon (it may need to be charging or awake). With Wi-Fi sync off in Finder the row says so.
- [ ] Without Full Disk Access the menu shows the banner and the button opens the right Privacy pane.

## 2. Manual backups

- [ ] **USB, unencrypted** phone (Finder: turn "Encrypt local backup" off): "Back up now", unlock the phone and enter the passcode when asked, progress moves, notification "finished" appears, "Last backup" updates.
- [ ] **USB, encrypted** phone (Finder: "Encrypt local backup" on, with a known password): same flow; the app never asks for the password.
- [ ] **Wi-Fi**, encrypted and unencrypted (cable unplugged, phone awake and on the same network): same flow.
- [ ] Second run is incremental: much faster than the first and the folder doesn't grow by a full copy.
- [ ] Cancel in the middle of a backup: stops within about 10 s, the row says "Backup cancelled", the phone's "Sync in progress" indicator disappears, and `*.ibh-part` files are gone from the backup folder (`find ~/Library/Application\ Support/MobileSync/Backup -name '*.ibh-part'` prints nothing).
- [ ] After a cancelled or failed run, Finder still lists the previous backup with its old date, and a new backup completes normally.

## 3. Finder compatibility (the important one)

- [ ] After a backup made by this app, open Finder → the iPhone → "Manage Backups…": the backup is listed with the right device name and a recent date (and the lock icon for encrypted ones).
- [ ] **Restore** that backup to the phone from Finder ("Restore Backup…"). Use a spare phone or one you can wipe. Check that apps, photos, messages and settings come back. For an encrypted backup, enter the password in Finder.
- [ ] Make a backup in Finder, then one with this app, then another in Finder: all work, "Last backup" is right everywhere.
- [ ] Known limit to confirm: the app list shown by Finder for a *first* backup made by this app may be empty (the device restores from the manifest anyway).

## 4. Passcode flow

- [ ] Start a backup (Back up now, or a scheduled one) with the phone **locked**: the backup starts anyway (the row does not say "Waiting: unlock"), the phone shows its passcode prompt on the lock screen, no macOS notification appears; instead the one-line popover under the menu-bar icon says "Enter the passcode on <name> to start the scheduled backup" (see section 10), and the row says "Enter the passcode on your iPhone…".
- [ ] Unlock and enter the passcode within the wait time: the backup continues.
- [ ] Set the passcode wait to 1 minute (Settings → device) and ignore the prompt: after about a minute the backup stops with "was not unlocked in time", a failure notification appears once, and the phone returns to normal.
- [ ] Scheduled run: after a failed or abandoned attempt the retry happens 3 minutes later (the row counts "Waiting: retry in N min"), repeatedly, for as long as the device is still due (inside its window, until a backup succeeds); not every minute, and never outside the window.

## 5. Schedule rules (enable automatic backups in Settings for the device)

- [ ] **Window rule**: set a window starting 2 minutes from now. Before it: the row says "Next: today HH:MM–HH:MM". At the start the backup begins (and asks for the passcode). Outside the window nothing starts.
- [ ] **Window across midnight** (e.g. 23:00–02:00): "Next:" text is right before and after midnight, and one backup only runs per night.
- [ ] **Battery rule**: Settings › device › Conditions shows a checkbox "Don't start a backup when the iPhone's battery is below" with a 10% / 15% / 20% / 30% picker (on, 20% by default). Pick a limit above the phone's level with "Ignore the battery level while charging" off: the row says "Waiting: battery 14% < 20%" style text and nothing starts. Charge the phone above the limit: the backup starts without touching the app. With "ignore while charging" on and the phone charging: it starts. Untick the checkbox: the picker and the "ignore while charging" toggle are greyed out and a low battery no longer blocks. An old settings file with a 0–100 value shows the nearest option (0 = checkbox off).
- [ ] **Connection rule**: "USB only" with the phone on Wi-Fi only: "Waiting: connect by USB".
- [ ] **AC power rule** (laptop): unplug the charger: "Waiting: Mac is on battery power".
- [ ] **Min free disk** set above the real free space: "Waiting: only 7.4 GB free on this Mac (needs 10 GB)"; Settings › device › Conditions reads "Free space on this Mac: at least 10 GB" ("no minimum" at 0) with a grey help line.
- [ ] **Min interval** (counts Finder backups): make a backup in Finder, then see that the app waits ("Next: …").
- [ ] **Persistence across restarts**: let a scheduled backup finish, quit and reopen the app: it does **not** back up again (with and without Full Disk Access). Let one fail (pull the cable), quit and reopen within the retry interval: "Waiting: retry in N min".

## 6. Robustness

- [ ] **Queueing two devices** (two phones, or one phone plus one iPad): start both with "Back up now" within a second. One runs, the other shows "Queued (next)" (no icon) with an underlined "Cancel" link, then starts by itself when the first finishes. Never two at once. Cancel the queued one: it leaves the queue and doesn't run.
- [ ] Same with scheduled backups: both due at the window start; the menu shows "Queued…" text for the second.
- [ ] **Disconnect mid-backup**: pull the cable during the transfer (or, for Wi-Fi, turn Wi-Fi off on the phone). Within about 15 s the row says "The iPhone was disconnected during the backup", the sync lock on the phone is released, no `*.ibh-part` files remain, Finder still shows the previous backup. Plug in again: the scheduler retries after the retry interval (inside the window), or "Back up now" works at once.
- [ ] **Sleep mid-backup**: start a backup and close the lid / `pmset sleepnow`. On wake: the backup is reported as interrupted ("the Mac went to sleep"), no error notification, and within about 20 s of wake a due backup starts again by itself. While a backup is running and the Mac is idle, the Mac does not go to sleep by itself.
- [ ] **Device unplugged during sleep**: start a backup, sleep the Mac, unplug the phone, wake: no backup is attempted against the missing phone and no retry delay appears; plug it in again and the backup starts right away.
- [ ] **Quit mid-backup**: right-click menu or Settings › General › Quit (and also ⌘Q, and a logout/restart as a second check). The app stops the backup first (the quit may take up to ~25 s), the phone's sync indicator disappears, no `*.ibh-part` files remain, and Finder still shows the previous backup. Reopen the app: the interrupted run is not counted as a success or a failure.
- [ ] **Finder syncing at the same time**: start a backup in Finder, then "Back up now" here: the row says "Device busy (Finder or another app is syncing)", Finder's backup is **not** disturbed. The reverse (Finder started while we run) must not corrupt anything either. Later the scheduler retries.
- [ ] **Disk full**: make the Mac's free space small (e.g. fill a disk image's worth, or test with a small volume). The app refuses to start under about 200 MB free with "the Mac's disk is full"; with less space than the backup needs the device stops with the same message. No partial files remain, the old backup is untouched.
- [ ] **Forget device**: unplugged device → Settings → Forget: its row and settings disappear, its backup folder is untouched. Plug it in again: it comes back with default settings (automatic backups off).

## 7. Launch at login and settings

- [ ] **Menu bar mode (default)**: launch the app from Finder: only the Settings window opens (never the device-list window), with a Dock icon. Close it: Dock icon disappears, **the app keeps running** (menu-bar icon still there; check Activity Monitor). Double-click the app again: Settings comes back, still no device window.
- [ ] **Left click** on the menu-bar icon: popover with the device list. Click elsewhere: it closes. Its gear (title row) opens Settings and closes the popover.
- [ ] **Right click** (and ctrl-click) on the icon: menu with "Settings…", a separator and "Quit iPhone Backup Helper" (nothing else; no Show Log, no Cancel/Stop items). Settings… opens Settings; Quit quits (during a backup: the backup is cancelled cleanly first, as before).
- [ ] The log (Settings › General › Advanced › Show Log) has `menu bar status item created (button has window: true)`. If the icon is hidden by the notch it may say false: report it with the macOS version.
- [ ] **Windows mode**: Settings → General → App mode → "Windows (no menu-bar icon)". The menu-bar icon disappears at once, the Dock icon stays, Settings stays open. Click the Dock icon: the device window opens (device list with the gear in the title row; no second Settings control in the window, the app menu has Settings… and ⌘,). Close all windows: the app keeps running (Dock icon stays); Dock click brings the window back. ⌘Q, the Dock menu's Quit and Settings › General › Quit all quit.
- [ ] Switch back to "Menu bar (default)" with the device window open: it closes, the icon appears at once, Settings stays open. Quit and relaunch: the chosen mode persists.
- [ ] In Windows mode, launch again from Finder: the device window opens (not Settings).
- [ ] Minimise a window, double-click the app: it is restored. Resize works, the content scrolls when small.
- [ ] Settings → General → "Show icon in Dock" on (Menu bar mode): Dock icon stays after Settings is closed; off: it goes away.
- [ ] **Hidden icon (Menu bar mode, notched Mac)**: fill the menu bar until the app's icon is pushed under the notch, then launch from Finder. Settings opens and ~4.5 s later a sheet "…its menu-bar icon is hidden" appears (once). The log has `menu bar icon (launch check 1/2): hidden(...)` with frame/screen/notch values (report them, the heuristics are unverified). With room in the menu bar: no notice.
- [ ] "Switch to Windows mode" in the notice flips to Windows mode live (Dock icon, no status item) and persists. "Keep menu bar mode" leaves everything. "Don't show this again" sticks across relaunches.
- [ ] Hidden icon + login start (log out/in): no window, one notification "…hidden by other icons"; clicking it opens Settings. Not shown again if "Don't show again" was ticked, or if notifications are denied.
- [ ] Settings › General: while the icon is hidden, a warning row with a "Switch to Windows mode" button sits under App mode; it disappears after making room (re-checked when Settings becomes key or the screens change). The Windows-mode footnote is always shown.
- [ ] **Login item**: with "Launch at login" on, log out and in: no window opens in either mode (the log says "launched as login item: true"; Windows mode shows the Dock icon). If the window opens anyway, SMAppService doesn't set the login-item Apple event: report it.

- [ ] Settings → General → "Launch at login" on: log out and in (or restart): the menu-bar icon is back without opening the app. If macOS asks for approval, System Settings → General → Login Items shows the app.
- [ ] Turn it off: it no longer starts at login.
- [ ] Settings persist across restarts (`~/Library/Application Support/iPhoneBackupHelper/settings.json`).
- [ ] The "Show a reminder under the menu-bar icon…" toggle (on by default) controls the one-line popovers (section 10). There are no other notification toggles: macOS notifications only appear for "disk full" and "Full Disk Access missing".

## 7b. Row details, size and shortcuts

- [ ] **Last backup time**: after a backup the row reads `Last backup: Today at HH:MM`; the next day `Yesterday at HH:MM`; older `30 Nov at HH:MM` (with the year only for a previous year); a device never backed up says `Last backup: never`. Same text on a "Not connected" row. Switch System Settings › General › Date & Time to 12-hour/24-hour clock and relaunch: the row follows it.
- [ ] **Failed backup keeps the last success**: make a backup fail (unplug mid-backup). The row still shows the previous successful time (not "never"); the failure is still reported as before.
- [ ] **Backup size**: the row shows ` · 48.2 GB` after the time, similar to Finder's Manage Backups (allocated size). It appears a few seconds after launch (also for not-reachable devices), is updated after a successful backup, and is there at once on the next launch (cached in `devices.json`). The UI never freezes while it is computed.
- [ ] Without Full Disk Access (and no cached size): no size is shown, just the time; no error.
- [ ] **⌘W** closes the Settings window and the device window (Windows mode); the app keeps running. File › Close is enabled while a window is key. **⌘M** (Window › Minimize) minimises the window.

## 9. Locked iPhone, retries, overdue, awake, deleted backups, Settings

- [ ] **Locked iPhone does not block.** Lock the phone, enable automatic backups with a window that is open now (or press Back up now): the backup starts, the phone shows the passcode prompt on its lock screen, entering the passcode lets it continue. Compare with iMazing.
- [ ] **Locked and refused.** Restart the iPhone and don't unlock it even once (the "not unlocked since restart" case), then start a backup: it fails; the log (Show Log) has a line `[lockdown] … failed with lockdownd error -17 …`; the row shows a failure mentioning the locked iPhone; the next automatic attempt comes 3 minutes later.
- [ ] **Retry interval.** Settings › device › Passcode and retries: the stepper goes 1…3 min, default 3. A settings.json that had `"retryIntervalMinutes": 30` shows 3 after launch.
- [ ] **Reachability.** With the phone unplugged (or Wi-Fi only while "USB only" is set) and a due window: no attempts, the row says "Waiting: iPhone not connected" / "Waiting: connect by USB (Wi-Fi backups are off)". Plug in: the backup starts at once.
- [ ] **Overdue line.** Device with automatic backups on, daily window: stop backing up for 2+ windows (unplug it, or set a time window in the past). An orange line "! No backup since 30 Nov, you are 2 scheduled backups behind" shows under the device name in the popover and in the device window ("1 scheduled backup behind" when it is one). A manual "Back up now" (or a Finder backup) makes it disappear. Automatic backups off: no line. A phone never backed up: "! No backup yet, you are N scheduled backups behind" (counted from when automatic backups were switched on, or when the app first saw the device, whichever is later).
- [ ] **Keep awake.** On AC power, with a window open and no backup yet: `pmset -g assertions` lists "iPhone backup window is open" (PreventUserIdleSystemSleep); the log has "keeping the Mac awake … (assertion taken)". It is gone (and logged as released) when the window ends, when a backup succeeds, when you unplug the charger, or when Settings › General › "Keep the Mac awake during backup windows (when on power)" is switched off. Leave the screen locked and the Mac idle during a window: it doesn't sleep by itself. Closing the lid still sleeps the Mac (the setting's help text says so).
- [ ] **Deleted backup.** Delete a device's backup in Finder › Manage Backups…. Within 10 minutes (or at once when you open the popover, the device window or Settings) its row says "Last backup: never" with no size, and stays that way after restarting the app. Run a new backup: date and size appear again. A backup folder that changes (a Finder backup) refreshes the date and size within 10 minutes / on opening.
- [ ] **Full Disk Access in Settings.** Without Full Disk Access, Settings › General shows the same orange warning as the popover, with "Open Privacy Settings" (opens System Settings › Privacy & Security › Full Disk Access). After granting it (and restarting the app, as the warning says) it is gone.
- [ ] **Advanced.** At the bottom of Settings › General a collapsed "Advanced" disclosure. Open it: uninstall steps, the settings and log paths, the sentence that backups are Finder's and are not deleted, and two buttons that open the settings folder and the backups folder in Finder.
- [ ] **Per device.** With two phones: each has its own Settings entry (schedule, window, conditions); each row has its own "Back up now" that works with automatic backups off and outside the window (it is disabled only while the phone is not connected, not trusted, or a backup runs/queues).

## 8. Offline

- [ ] Run the firewall procedure in `docs/OFFLINE.md` for USB and Wi-Fi. Zero non-local connections.

## Reporting

For every failed item: macOS and iOS versions, USB or Wi-Fi, encrypted or not, the relevant part of the log (Settings › General › Advanced › Show Log; it contains no passwords and shortens UDIDs), and what the menu said.

## 10. Menu-bar icon states, one-line popover, tooltip, summary, progress (issue #2)

Priority everywhere (icon, summary line): Passcode (or Trust) › Backing up › Overdue / needs action › ✓✓/✓ › plain. Check light **and** dark menu bars (System Settings › Appearance, and a very dark/light wallpaper with "Automatically hide and show the menu bar" off) for every icon state; the badge must stay fully opaque while the phone glyph is dimmed.

**Icon states**
- [ ] **Plain**: automatic backups on, today's window not open yet (or nothing done): plain phone, no badge.
- [ ] **Waiting for passcode**: start a backup with the iPhone locked: phone dimmed, padlock badge (bottom-right, not dimmed). It stays while the phone waits, also between the 30 s popover and the next attempt.
- [ ] **Waiting for Trust** (device with automatic backups on, reset trust on the phone): same padlock icon.
- [ ] **Backing up**: after the passcode, a small round spinner ring (monochrome) turns smoothly, one turn per second, at the bottom right of the icon; check it reads well at menu-bar size and at the row's 1.3x size, in light and dark (the arc must follow the menu-bar colour, also while the menu/popover highlights the icon), and that the arc sits exactly on the faint ring and turns clockwise. **Sync**: the menu-bar icon and the spinner in every open row (popover, Windows-mode window, Settings device card) show the same angle at the same moment (no visible phase offset). It does not turn while waiting for the passcode (padlock). CPU: ~0 % when nothing runs; while backing up with the popover closed only the menu-bar layer animates (near 0 % CPU, no timer); the row animation runs only while a row is visible and backing up; both stop when the backup ends.
- [ ] **Overdue**: skip 2 windows: phone dimmed, "!" badge; panel summary "N overdue".
- [ ] **Disk full / Full Disk Access missing**: "!" badge, summary "Disk full: …" / "Full Disk Access needed", the reason in the row/banner, and one macOS notification each (disk full: when the backup stops; FDA: once per launch). No other failure (busy, disconnect, timeout, generic) shows "!" or a notification.
- [ ] **✓**: with one scheduled device backed up in its window: ✓. With two devices, one backed up: ✓ (summary "1 of 2 backed up today"). Only device, backed up: ✓ (not ✓✓).
- [ ] **✓✓**: two or more devices scheduled today, all backed up: ✓✓ (summary "All backed up").
- [ ] A manual "Back up now" earlier the same day counts as done (✓ right after it finishes, within a second or two).
- [ ] ✓ resets when the next window opens (next day / next window start): back to plain.
- [ ] A device whose window has not opened yet today is not in the set: with A done and B's window at 22:00, the icon is ✓ (not partial) until B's window opens, then still ✓ until B is done, then ✓✓.
- [ ] Overdue beats ✓; Backing up beats overdue; Passcode beats everything (check with two phones).
- [ ] **All automatic backups off**: whole icon dimmed, no badge.
- [ ] No success notification when a backup finishes (✓ only).
- [ ] Appearance switch (light↔dark) while running: the icon redraws correctly without relaunch.

**One-line popover** (setting on)
- [ ] Scheduled backup, phone locked: under the icon appears "Enter the passcode on <name> to start the scheduled backup". No focus change: typing in another app continues; the menu-bar app does not become active. Disappears by itself after ~30 s.
- [ ] Ignore the prompt: after the attempt fails and ~3 min later the next attempt shows it again (every retry). Padlock stays on the icon in between.
- [ ] Enter the passcode: the popover closes at once when the transfer starts. Unplug the phone while it shows: it closes.
- [ ] Click the popover: it closes and the device panel opens.
- [ ] **Manual "Back up now"** with the device panel open: no popover; the row says "Enter the passcode on your iPhone…". Start it, close the panel (click elsewhere) while still waiting: the popover appears ("…to start the backup").
- [ ] Opening the device panel hides a visible popover; closing the panel does not repeat an already-shown message.
- [ ] **Trust**: "Tap Trust on <name> to allow backups" (same style; repeats every 3 min while needed). Never both Trust and passcode at once: the passcode text wins. "Finder is syncing this iPhone" never shows a popover (panel only).
- [ ] **Blocked**: battery below the limit inside the window: one popover "Backup won't start until you charge <name>"; not again the same day, also not after quitting and relaunching the app; a second device gets its own message. Same for low disk space ("…until you free up disk space for <name>"). The icon stays plain; the reason is in the row and the tooltip. After charging, passcode popovers resume every 3 min as usual.
- [ ] **Mac locked / screensaver / display asleep**: no popover appears, but the iPhone still shows its own passcode prompt and the attempts continue every 3 min (see the log). After unlocking the Mac, a still-waiting attempt shows its popover.
- [ ] **Windows mode / hidden icon (notch)**: no popover, no Dock badge, no floating panel.
- [ ] Setting off ("Show a reminder under the menu-bar icon…"): no popover of any kind; icon states and backups unchanged.

**Tooltip and summary**
- [ ] Hover the icon: one line per device, e.g. "Paweł's iPhone: backed up today at 21:14", "…: waiting — battery 14% < 20%", "…: backing up 42%", "…: 3 scheduled backups behind", "…: waiting for passcode", "…: never backed up".
- [ ] Top of the device panel: "All backed up", "1 of 2 backed up today", "2 overdue", "Backing up Paweł's iPhone · 42%", "Waiting for passcode on …", "Waiting for Trust on …", "Automatic backups are off" (same priority as the icon).

**Progress**
- [ ] Row while transferring: "37%" for the first ~30 s, then "42% · about 6 min left"; the estimate counts down smoothly (no jumps of minutes), rounded to whole minutes, "less than a minute left" at the end.

## 11. Pending manual backup, Cancel / Stop, gear and summary

- [ ] **Never greyed out.** Unplug the iPhone (turn Wi-Fi sync off, or let it sleep): its row still shows an enabled **Back up now** on the "Next:" line (also with automatic backups off: "Automatic backups off" + button). Same in the Windows-mode device window.
- [ ] **Reachable click.** Connected, trusted phone: click Back up now: the backup starts as before; the "Next:" line becomes one progress bar with a round ⓧ (xmark.circle.fill, grey, ~15 pt) directly to its right and the grey "Backing up 42% · about 6 min left" line under the bar (orange only while waiting for the passcode; indeterminate bar while the percentage is unknown). Only one bar. Hover the ⓧ: "Stop backup".
- [ ] **Stop.** Click the ⓧ: the backup stops cleanly (no dialog; partial files removed, sync lock released), the row goes back to "Next: … [Back up now]" and a grey "Backup stopped" shows under it. No pending state remains. Works for scheduled backups too, in the popover and the Windows-mode window.
- [ ] **Pending, not connected.** Unplugged: click. The line becomes `Waiting for iPhone…   14:55  Cancel` (no icon, no emoji, no Back up now button): grey text, grey countdown (mm:ss, monospaced digits, counts down every second from 15:00), and an underlined primary-colour "Cancel" link (VoiceOver: "Cancel pending backup"). One line, no wrapping. Hover the text: "Will back up as soon as this iPhone connects (until HH:mm)." No "!" badge, no error in the menu-bar icon.
- [ ] **Cancel.** Click Cancel: the line returns to "Next: … [Back up now]" at once, with no message; plugging the phone in now starts nothing. Cancel while "Enter passcode on iPhone…" is shown also stops that attempt.
- [ ] **Starts on connect (USB).** While pending, plug in by USB (phone unlocked): the backup starts within a few seconds. The padlock and the one-line popover ("Enter the passcode on … to start the backup") behave as for a scheduled backup; after the passcode the line shows the progress. When it finishes: normal "Next:" line, ✓ on the row, no "Didn't back up" line.
- [ ] **Starts on connect (Wi-Fi).** Same, but the connection becomes available over Wi-Fi (unplugged phone, charging, Wi-Fi sync on).
- [ ] **Passcode not entered.** Click with the phone connected and locked; don't enter the passcode. The line reads `Enter passcode on iPhone…` in orange; after the passcode wait (Settings › device › "Wait for the passcode"; set it to 1 min for the test) it fails and the line reads `Retrying…` in grey (the single countdown keeps running; the retry comes **1 minute** after the failure, not 3). Enter the passcode on a later attempt: the backup runs and the pending state ends.
- [ ] **Timeout, never connected.** Click on an unplugged phone and wait 15 minutes: the pending line goes, the normal "Next:" line returns, and a grey line shows `Missed at HH:MM: iPhone wasn't connected` (HH:MM = when it gave up; `Missed yesterday at …` the next day, `Missed on 7 Dec at …` later). No notification, no "!" badge, the menu-bar icon doesn't call the device overdue because of it. The line clears at the next successful backup or the next Back up now click.
- [ ] **Timeout, connected but failed.** Same with the phone connected and the passcode never entered: `Missed at HH:MM: passcode not entered`.
- [ ] **Awake.** During the pending 15 minutes `pmset -g assertions` lists "iPhone backup pending" (PreventUserIdleSystemSleep); it is gone after success, cancel and timeout. The Mac does not idle-sleep meanwhile (Settings › General "Keep the Mac awake during backup windows" must be on; on battery power the assertion is still taken).
- [ ] **Overlap with the schedule.** Set a window that opens in a few minutes, click Back up now on an unplugged phone, plug it in after the window opened: exactly one backup runs (check the log: one "attempt started"/"started" for the device) and afterwards neither a second scheduled run nor a pending line remains.
- [ ] **Restart.** Quit and reopen during a pending backup: it is gone (not remembered); no message.
- [ ] **Settings.** General › bottom: "Quit iPhone Backup Helper" button (tooltip warns when a backup runs; quitting then cancels it cleanly). General › Advanced: "Show Log" button with a one-line description.

## 12. Summary card in Settings › device

- [ ] Settings › Devices › (a device): at the top, above "Back up automatically", a card (a section without header text) shows the same row as the popover: phone icon with badge (dimmed only when not connected, badge bright, same tooltip), name (tail-truncated, never wraps), "model · iOS · Encrypted", battery and USB/Wi-Fi glyphs or "Not connected", the "Last backup: …" line and the "Next: … [Back up now]" line. The old section header with the device name is gone. No wrapping at the default window width; Back up now is the only bezel button in the card.
- [ ] Live: with the card and the popover open together, start a backup in either: both show the same progress bar with the round stop button and "Backing up 42% · about 6 min left"; stopping in one stops the other (one job, no duplicates). Same for a pending backup ("Waiting for iPhone…   14:55  Cancel") and for the padlock / ✓ badge.
- [ ] Unplug the phone: the card shows "Not connected" and a dimmed glyph; Back up now is still enabled and starts a pending backup. Colours as in the popover (grey info, orange only for passcode / Trust).

- [ ] **Missed line goes away when it no longer applies.** After a "Missed … wasn't connected" line, plug the phone in (USB or Wi-Fi): the line disappears at once and does not come back when you unplug it again. "Trust wasn't tapped" goes once the phone is trusted. "Passcode not entered" goes when a backup starts, or when the phone was seen locked and is then unlocked. It also never shows when a backup (this app's or Finder's) exists from the same calendar day as the missed attempt, or later. The line clears at the next successful backup or Back up now click. Same in the popover, the Windows-mode window and the Settings card.

## 13. Finder restore with the app running ("Finder is using this iPhone")
Do this with the app **running and untouched** (no quitting, no pausing). Repeat for each combination: USB and Wi-Fi (for Wi-Fi: the phone shown in Finder via "Show this iPhone when on Wi-Fi", cable unplugged; note in the log which connection was used), encrypted and unencrypted backup. Use a backup made by this app.
1. In Finder select the iPhone › **Restore Backup…** › pick the backup (enter the backup password if encrypted) and let it start. Keep the popover / device window open and watch the row. Optionally turn automatic backups on for the device with the window open now, and click Back up now once during the restore.
2. Expected: the row shows grey **"Finder is using this iPhone"** instead of the Next:/Back up now line, Back up now is disabled (tooltip "Finder is syncing or restoring this iPhone"). No orange text, no padlock/! badge and no Trust popover in the menu bar, even while the phone is on its setup screens or reboots.
3. Show Log (Settings › General › Advanced): a `finder-guard` line when the guard turns on and why ("sync lock … held by another host" or "looks erased … probably a restore"), "extended" lines when the phone disappears and reappears, and an OFF line about 10 minutes after the last sign.
4. **The restore must complete on the first try** (no "there was a problem during restore, restart your iPhone"), including the phone rebooting and Finder continuing "Restoring…". No unplug/replug needed.
5. After the restore finished: the row returns to normal about 10 minutes after the phone is back (the phone may show Trust / setup first; that is expected). A pending Back up now clicked during the restore ends without a "Missed …" line. A scheduled backup due in the meantime starts after the guard (if still in its window).
6. Other devices connected at the same time keep their normal rows, battery readouts and backups.
7. Our own backups are not mistaken for Finder: start a backup from the app, let it finish; the row never says "Finder is using this iPhone" for it. After it, a Back up now works at once.
8. Offline check as in section 8 still passes (no new network use).
