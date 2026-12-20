# 10 — Troubleshooting

Find your message or problem below. Each entry says what it means and what to do.
If nothing helps, run `bash scripts/verify.sh` on the Mac and note the output; `STATUS.md` lists what is verified and what is not.

## Opening the app
**"MunnaOS Desktop cannot be opened because the developer cannot be verified"**
The app is signed ad-hoc (no paid Apple Developer account). Open **System Settings → Privacy & Security**, scroll down to the message about MunnaOS Desktop and click **Open Anyway**. (Or right-click the app in Finder → **Open**.) You only need to do this once.

**The app window is empty or closes right away**
Make sure you have macOS 13 or newer on an Apple Silicon Mac. Rebuild with `scripts/verify.sh` and `scripts/build_app.sh` and check their output.

## First-run download
**"The GitHub download location is not set up yet."**
The built-in address is not filled in. Open **Advanced** on the welcome screen and paste the full address of `manifest.json`, or set `MUNNA_MANIFEST_URL`. For this project the address is
`https://github.com/arafsk/MunnaOS-Desktop/releases/latest/download/manifest.json`.

**"The download server answered with an error (HTTP 404)."**
No release with `manifest.json` exists yet on GitHub. Build and publish the base image from the repository's **Actions** tab (workflow `build-base-image`, or push a tag like `base-20261220-1`), then try again.

**"Could not reach the internet. Check your connection and try again."**
The Mac is offline or GitHub is unreachable. Check the connection and click **Try again**. Parts that were already downloaded are kept; the next attempt resumes where it stopped.

**"GitHub is busy or the request limit was reached. Please try again later."**
GitHub asked us to slow down (usually only happens on shared networks). Wait a few minutes and try again.

**"Not enough free disk space. This needs about X GB free, but only Y GB is available."**
Free up disk space on the Mac (the unpacked Ubuntu image is about 12 GB, plus the download parts until unpacking finishes) and click **Try again**.

**"The download was damaged (checksum mismatch: …)"**
A part arrived corrupted. The app deletes it automatically; click **Try again** to download that part again. If it keeps happening, the published release files may be wrong — check the Actions log of the image build.

**"Could not unpack the downloaded image (gunzip …)"** or **"The system tool /usr/bin/gunzip was not found."**
The macOS system `gunzip` tool failed or is missing. Try downloading again. If it persists, open Terminal and run `/usr/bin/gunzip --version` and check the free disk space.

**The download stops at "Unpacking Ubuntu…" or "Checking the download…" for a long time**
Those steps show a spinning bar, not a percentage, because they process the whole image at once. On a slow Mac they can take several minutes. If the Mac is out of disk space they fail with the disk-space message above.

## Starting and using Linux
**"The Ubuntu image is missing. Please download it again."**
The `base.img` file was removed from `~/Library/Application Support/MunnaOS Desktop/images/`. Delete that images folder and use the welcome screen to download again.

**"Could not start: …"**
Usually the overlay disk is damaged or the disk is full. First click **Reset system…** and then **Start**. If it still fails, check disk space and make sure macOS is 13 or newer.

**The window stays black for more than two minutes**
1. Click **Force stop**, then **Start** again.
2. The guest is set up to use the X11 desktop session (not Wayland) because clipboard sharing and automatic display resizing through `spice-vdagent` are reliable there. If a base image built before that change is installed, rebuild/re-download the image.

**The desktop does not resize when I resize the window**
Make sure `spice-vdagent` is installed and running in Linux (it is included in the base image). Live resizing needs macOS 14 or newer (`automaticallyReconfiguresDisplay`); on macOS 13 the initial display size is used.

**Copy and paste does not work between Mac and Linux**
Clipboard sharing needs macOS 14 or newer, `spice-vdagent` in the guest (included) and the X11 session. Click inside the Linux window first, then copy again. Clipboard sync also requires the VM to have been started after the app was updated to a version with clipboard support.

**I cannot see the shared folder in Linux**
In Linux open Files → Other Locations → Computer → `mnt` → `macshare`. On the Mac, click **Open shared folder** once so the folder exists. The guest mounts it automatically at `/mnt/macshare` (systemd unit `mnt-macshare.mount`); if it is missing, run `systemctl status mnt-macshare.mount` in a Linux terminal and check that the VM was booted with the shared folder enabled.

**No sound**
Linux audio goes to the Mac's current output device. Check the Mac's volume, then the volume inside Linux.

**Stop does nothing**
If Linux is busy or hung it may ignore the polite shutdown request. Use **Force stop**. Unsaved work inside Linux may be lost.

**Reset does not work / the button is greyed out**
**Reset system…** only works while Linux is stopped. Click **Stop** (or **Force stop**) first. Reset deletes the overlay disk, boot settings and machine ID, then the next **Start** creates a fresh, clean system. The downloaded Ubuntu image is kept.

## Updates
**"Check for Updates…" says "Could not check for updates."**
You need internet access. If the message mentions the request limit (HTTP 403/429), wait a few minutes — GitHub limits how many anonymous requests one network address can make per hour.

**"A new version of MunnaOS Desktop (X) is available."**
Click **Download** to open the release's `.dmg` (or its GitHub page) in your browser. App releases are tagged `app-vX.Y.Z` in the repository's Releases page. After installing the new app, your existing overlay disk and Linux files are kept.

**The update check never finds new versions**
Only releases whose tag starts with `app-` and that are not marked "pre-release" or "draft" are considered. Publish the app with a tag like `app-v0.2.0` and attach the `.dmg`.

## Checking the installation
- `bash scripts/verify.sh` — runs all automatic checks (shell syntax, plists, manifest tests, Swift tests; on macOS also builds and signs the app).
- `bash scripts/bootstrap.sh` — checks the Mac is ready.
- `swift test` — runs the core library tests (downloads, checksums, profiles, update check).
- `STATUS.md` and `DECISIONS.md` — what has been verified and what still needs a real Mac or GitHub run.
