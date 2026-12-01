> [!IMPORTANT]
> **macOS will refuse to open Sleeppy at first, and may say it is damaged. It
> isn't.** Sleeppy is not notarized by Apple, so macOS blocks a downloaded
> copy until its quarantine flag is cleared. One line in Terminal does that:
> see the steps below.

### Installing

1. Open `Sleeppy_{{VERSION}}_macos_universal.dmg` and drag **Sleeppy** into
   **Applications**.
2. Open **Terminal**: press ⌘ Space, type `Terminal`, and press Return.
3. Paste this line into Terminal and press Return:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Sleeppy.app
   ```

   It prints nothing when it works. It removes the quarantine flag macOS puts
   on everything downloaded from the internet, from the app and the files
   inside it, and changes nothing else.
4. Open Sleeppy from Applications. It has no Dock icon and no window: look for
   the moon in the menu bar.

Run the line again after each update, because every new download arrives
quarantined. If you put Sleeppy somewhere other than Applications, type
`xattr -dr com.apple.quarantine ` (with the space at the end), drag Sleeppy
onto the Terminal window to fill in its location, and press Return.

To check it worked, run `xattr -p com.apple.quarantine /Applications/Sleeppy.app`.
It answers `No such xattr` once the flag is gone.

### Which file do I download?

| Your Mac | File |
| --- | --- |
| macOS 13 Ventura or later, Apple silicon or Intel | [`Sleeppy_{{VERSION}}_macos_universal.dmg`](https://github.com/lockekk/sleeppy/releases/download/{{TAG}}/Sleeppy_{{VERSION}}_macos_universal.dmg) |

`SHA256SUMS.txt` lists the file's checksum. To check a download, run
`shasum -a 256 -c SHA256SUMS.txt` in the folder you saved both to.
