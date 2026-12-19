<p align="center"><img src="Resources/icon.png" width="128" alt=""></p>
<h1 align="center">Dropnest</h1>
<p align="center">A free, open-source shelf for your Mac. Drop files on it, go where you need them, drag them back out.</p>

Dropnest sits in the menu bar. Use it to gather files from different folders, then put them all somewhere else in one go, without juggling Finder windows.

## Install

1. Download the latest `.dmg` from [Releases](https://github.com/Tejas-Wagh/dropnest/releases/latest).
2. Open it and drag **Dropnest** to **Applications**.
3. Open Dropnest. The first time, macOS says it can't verify the developer, because the app isn't notarized by Apple (that needs a paid developer account). To allow it, open **System Settings ▸ Privacy & Security**, scroll down, and click **Open Anyway**.

Requires macOS 13 Ventura or later, on Apple silicon or Intel.

## Use

**Put things in**

- Drag files onto the shelf or the menu bar icon.
- While dragging a file, shake the pointer from side to side and the shelf opens next to it.
- Right-click files in Finder ▸ **Services ▸ Add to Dropnest**.
- Copy files, text, a link or a picture anywhere, then press ⌘V in the shelf.

**Take things out**

- Drag one item, a selection, or the **Drag all** handle to take everything.
- Press ⌘C, then paste in Finder or another app.
- Right-click ▸ **Copy to Folder…** or **Move to Folder…**

Dragging out always makes a copy. Your originals stay where they are unless you choose **Move to Folder…**

### Keyboard

| Key | Action |
| --- | --- |
| ⌃⌘H | Open or close the shelf, from any app (change it in Settings) |
| Arrow keys, ⌘A | Select |
| Space | Quick Look |
| Return | Open |
| ⌘C / ⌘V | Copy from / paste onto the shelf |
| ⇧⌘C / ⇧⌘M | Copy / move to a folder |
| ⌘R | Show in Finder |
| Delete | Take off the shelf |
| ⌘Z | Undo taking off |
| Esc | Close the shelf |

### Accessibility

Everything you can do by dragging can also be done from the keyboard. Items have VoiceOver labels and actions, results are announced, and Reduce Motion is respected.

## Where your files are

- Files already on your Mac are **not** duplicated. The shelf remembers where they are and follows them if they're moved or renamed. If you delete an original, its item fades and can no longer be used.
- Things without a file of their own (pasted text, pictures from a browser) are saved in `~/Library/Application Support/Dropnest`. They are deleted the next time Dropnest starts after you take them off the shelf.
- Dropnest makes no network connections and collects nothing.

## Build it yourself

You need the Xcode command line tools (`xcode-select --install`), not the full Xcode.

```bash
scripts/test.sh             # run the tests
scripts/build-app.sh        # make dist/Dropnest.app and a DMG
```

`Sources/DropnestCore` is everything that touches files, with tests. `Sources/Dropnest` is the interface (AppKit).

To publish a release, push a tag: `git tag v1.0.0 && git push origin v1.0.0`. GitHub Actions builds the DMG and attaches it.

With an Apple Developer ID you can make builds that open without the warning: set `SIGN_IDENTITY` and `NOTARY_PROFILE`, described at the top of `scripts/build-app.sh`.

## License

[MIT](LICENSE). Dropnest is not affiliated with Dropzone or Aptonic.
