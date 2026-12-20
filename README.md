<p align="center"><img src="Resources/icon.png" width="128" alt=""></p>
<h1 align="center">Dropnest</h1>
<p align="center">A free, open-source shelf for your Mac. Drop files on it, go where you need them, drag them back out.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/screenshot-dark.png">
    <img src="Resources/screenshot-light.png" width="386" alt="The Dropnest shelf holding two pictures, two PDFs and a folder, with a Drag all 5 button to take everything at once">
  </picture>
</p>

Dropnest sits in the menu bar. Use it to gather files from different folders, then put them all somewhere else in one go, without juggling Finder windows.

## Install

1. Download the latest `.dmg` from [Releases](https://github.com/Tejas-Wagh/dropnest/releases/latest).
2. Open it and drag **Dropnest** to **Applications**.
3. Open Dropnest. The first time, macOS says it can't verify the developer, because the app isn't notarized by Apple (that needs a paid developer account). To allow it, open **System Settings ▸ Privacy & Security**, scroll down, and click **Open Anyway**.

Requires macOS 13 Ventura or later, on Apple silicon or Intel.

## Use

**Put things in**

- Drag files to the menu bar. The icon lights up as soon as you start dragging, and the shelf opens when you get there.
- While dragging a file, shake the pointer from side to side and the shelf opens next to it.
- Right-click files in Finder ▸ **Services ▸ Add to Dropnest**.
- Copy files, text, a link or a picture anywhere, then press ⌘V in the shelf.

**Take things out**

- Drag one item, a selection, or the **Drag all** handle to take everything.
- Press ⌘C, then paste in Finder or another app.
- Right-click ▸ **Copy to Folder…** or **Move to Folder…**

Once you've dragged something out, it leaves the shelf (you can turn that off in Settings). ⌘Z brings it back.

### Keyboard

| Key | Action |
| --- | --- |
| ⌃⌘H | Open or close the shelf, from any app (change it in Settings) |
| Arrow keys, ⌘A | Select |
| Space | Quick Look |
| Return | Open |
| ⌘C / ⌘V | Copy from / paste onto the shelf |
| ⇧⌘C / ⇧⌘M | Copy to a folder / move there and take off the shelf |
| ⌘R | Show in Finder |
| Delete | Take off the shelf |
| ⌘Z | Undo taking off |
| Esc | Close the shelf |

### Accessibility

Everything you can do by dragging can also be done from the keyboard. Items have VoiceOver labels and actions, results are announced, and Reduce Motion is respected.

## Where your files are

- Whatever you drop is **copied** to the `Dropnest` folder in your home folder. Your originals are never changed, moved or deleted. On the same disk, macOS makes these copies without using extra space.
- Because the app works only with its own folder, macOS doesn't keep asking whether it may access Desktop, Documents or Downloads.
- Files that leave the shelf stay in the folder for a week, then go to the Trash. You can choose a day, a month or forever in Settings. Open the folder any time from the **⋯** menu.
- Some apps, such as video editors, link to files instead of importing them. For those, use **Copy to Folder…** first, or set Dropnest to keep files forever.
- Anything you put in the folder yourself is left alone.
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
