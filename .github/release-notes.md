> [!IMPORTANT]
> **macOS will refuse to open Sleeppy at first, and may call it damaged. It
> isn't.** Sleeppy is not notarized by
> Apple, so macOS refuses a downloaded copy until its quarantine flag is
> cleared. After dragging it to Applications, run this once in Terminal, and
> again after each update:
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/Sleeppy.app
> ```

### Which file do I download?

| Your Mac | File |
| --- | --- |
| macOS 13 Ventura or later, Apple silicon or Intel | [`Sleeppy_{{VERSION}}_macos_universal.dmg`](https://github.com/lockekk/sleeppy/releases/download/{{TAG}}/Sleeppy_{{VERSION}}_macos_universal.dmg) |

`SHA256SUMS.txt` lists the file's checksum. To check a download, run
`shasum -a 256 -c SHA256SUMS.txt` in the folder you saved both to.
