# 06 — References (found in research; verify licences before copying code)

| Project | Link | Why it matters |
|---|---|---|
| UTM | https://github.com/utmapp/UTM | Full open-source Mac VM app (Apache-2.0 + some LGPL/GPL parts). Option B base. Has `utmctl`. |
| Apple sample: Running GUI Linux in a VM on a Mac | https://developer.apple.com/documentation/virtualization/running-gui-linux-in-a-virtual-machine-on-a-mac (mirror: https://github.com/phatblat/RunningGUILinuxInAVirtualMachineOnAMac) | Best starting point for our own app (Option A). |
| steamac (FX Steam Launcher) | https://github.com/fxgl/steamac | Reference for first-run flow, sparse disk, update check and the GPU/performance techniques (docs/05). Apache-2.0 with GPL patches. Note: its repository pages could not be opened directly during research; information came from release notes, wiki and an article. |
| Aki | https://github.com/domcorvasce/Aki | Small Virtualization.framework Linux VM example. |
| virt | https://github.com/navicore/virt | CLI for Linux VMs on Apple Silicon; notes on SPICE clipboard agent. |
| cove | https://github.com/tmc/vz-macos | Go CLI for VMs with cloning and one-command setup. |
| Ubuntu overlayroot | package `overlayroot` in Ubuntu | Read-only root + writable overlay on a separate device. |

Agent: add anything new you rely on, with its licence and what you used it for.
