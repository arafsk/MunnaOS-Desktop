# 09 — User guide (plain English)

MunnaOS Desktop is a Mac app that shows a complete Ubuntu Linux desktop in a window.
The first time you open it, it downloads Ubuntu from GitHub. Everything you change inside
Linux (programs, settings, files) is saved in a private disk file on your Mac that starts
small and grows as you use it. The downloaded Ubuntu image is never changed, so you can
always start clean again.

## What you need
- An Apple Silicon Mac (M1 or newer).
- macOS 13 (Ventura) or newer.
- An internet connection for the first download.
- About 40 GB of free disk space is recommended (Ubuntu itself takes about 12 GB; the rest is room for the temporary download and your own files).

## First time
1. Open the **MunnaOS Desktop** app (from Applications, or from the DMG).
   - The first time, macOS may say the app is from an unidentified developer because it is signed ad-hoc (no paid Apple Developer account). Open **System Settings → Privacy & Security**, scroll down, click **Open Anyway**, then open the app again. (Or right-click the app → **Open**.)
2. Click **Get Ubuntu**.
   - The download is several GB. You can watch the progress and click **Cancel** at any time; clicking **Get Ubuntu** again continues from where it stopped.
   - After the download the app checks every part, unpacks the image and sets it read-only. This also takes a few minutes.
3. The Ubuntu desktop appears in the window. The first boot can take a minute or two.
   - You do not need to log in: the desktop logs in automatically as the user `munna` (password `munna`, also works for `sudo` inside Linux — you can change it inside Linux, but note this is a personal local VM).

## Using the desktop
- **Window size** — drag the window corner; the Linux display resizes to fit.
- **Keyboard and mouse** — click inside the window to use them. Keys like Command are passed to Linux while the window is focused.
- **Copy and paste** — works both ways between macOS and Linux.
- **Shared folder** — a folder called **MunnaOS Shared** in your home folder on the Mac appears inside Linux at `/mnt/macshare` (for example in the Files app: Other Locations → Computer → mnt → macshare). The **Open Shared Folder** button in the app opens the Mac side.
- **Sound** — Linux sound plays through your Mac's speakers.
- **Internet** — Linux uses your Mac's internet connection automatically.
- **Saved changes** — anything you install or save inside Linux is written to your private disk file on the Mac. Close the app, open it again later, and your programs and files are still there.

## Buttons and menu
In the window toolbar (and in the **Virtual Machine** menu):
- **Start** — start the Linux desktop.
- **Stop** — ask Linux to shut down politely (like the normal Linux shut-down).
- **Force stop** — stop immediately, like holding the power button. Use this only if **Stop** does not work; unsaved work inside Linux may be lost.
- **Reset system…** — after you stop Linux, this deletes everything you added inside Linux and gives you a clean system on the next **Start**. The downloaded Ubuntu image is kept, so no new download is needed. You can also use it if the desktop will not start.
- **Open shared folder** — opens the **MunnaOS Shared** folder on the Mac.
- **Check for Updates…** — asks GitHub if a newer version of the app is out. Only the app version number is sent; nothing else about you or your Mac. You can also click **Download** in the banner that appears when a new version is available.

## Where things are stored on the Mac
Everything MunnaOS Desktop creates lives in two places in your home folder:

```
~/Library/Application Support/MunnaOS Desktop/
  images/<image-id>/base.img        the downloaded Ubuntu image (read-only)
  images/<image-id>/manifest.json   what was downloaded
  images/<image-id>/overlay-template.img
  users/default/overlay.img         your private disk with all your changes (sparse, grows over time)
  users/default/efi-vars.fd         boot settings
  users/default/machine-id.bin      virtual machine identifier
  users/default/profile.json        profile details
~/MunnaOS Shared/                   the folder shared with Linux
```

You normally never need to open these folders.

## Removing the app
1. Quit MunnaOS Desktop.
2. Drag **MunnaOS Desktop** to the Trash.
3. Optional: to remove the downloaded Ubuntu image and your Linux files too, delete
   `~/Library/Application Support/MunnaOS Desktop` and `~/MunnaOS Shared` from your home folder
   (in Finder: press Command+Shift+G, type the path, press Enter).

## Advanced
- On the first-run screen, open **Advanced** to enter a different `manifest.json` download address.
- For testing, the environment variable `MUNNA_MANIFEST_URL` overrides the Ubuntu download address and
  `MUNNA_RELEASES_URL` overrides the update-check address.
- If something goes wrong, see `docs/10-TROUBLESHOOTING.md`.
