# Orbit

A macOS menu bar app for converting files. **Hold ⌥ Option while dragging a file** and a ring of formats opens under the cursor. Drop the file on a format and the result is saved next to the original. Nothing is uploaded; everything runs on your Mac.

![Orbit demo: hold Option while dragging files to open the format ring](docs/demo.gif)

It also creates files. Press **⌃⌥N** (or use menu bar → New File) to open the new-file ring. The file is created in the front Finder window's folder, or on the Desktop if Finder isn't in front. You can change the shortcut to any combination in Settings → New file.

## Download

Get `Orbit-<version>.dmg` from the [latest release](https://github.com/umitkayacan/orbit/releases/latest), open it and drag Orbit to Applications. On first launch, right-click Orbit → Open (see the Gatekeeper note below). Requires macOS 13 or later.

## Building

```sh
scripts/build-app.sh            # build/Orbit.app
scripts/build-app.sh --install  # install to /Applications and launch
scripts/build-app.sh --dmg      # also create build/Orbit-<version>.dmg for sharing
```

The DMG is the usual drag-to-Applications installer. The app is only ad-hoc signed, so on another Mac Gatekeeper blocks the first launch: right-click Orbit → Open, or allow it under System Settings → Privacy & Security → Open Anyway. Opening without any warning requires a Developer ID signature and Apple notarization.

Requires only the Command Line Tools (Swift 5.9+) and macOS 13+.

## What it supports

| Kind | Built in, nothing to install | With an optional tool |
|---|---|---|
| Images | PNG, JPG (70% / 90% / 100%), HEIC, AVIF, TIFF, BMP, GIF, ICO, ICNS, PSD, TGA, JPEG 2000, PDF, half size, grayscale, one PDF | WEBP (`brew install webp` or ffmpeg) |
| PDF | Pages → PNG/JPG/TIFF, TXT/DOCX/RTF/HTML (text), merge, split | |
| Documents | DOCX, DOC, RTF, ODT, HTML, TXT, Markdown, PDF | Better PDF output (LibreOffice) |
| Spreadsheets | CSV ↔ XLSX | PDF, ODS, XLS (LibreOffice) |
| Presentations | | PDF, PPTX, ODP (LibreOffice) |
| Video/Audio | MP4, MOV, M4A, WAV, AIFF, FLAC | WEBM, MKV, animated GIF, MP3, OGG… (ffmpeg) |
| Everything | ZIP, New file… | |

Slices that need a missing tool are hidden from the ring.

Photo conversions keep the date taken, camera and GPS metadata, and apply the EXIF rotation. Video and audio show real encoder progress; click the progress ring to cancel, and any half-written output is removed. At most two video/audio jobs run at once so the Mac stays responsive.

## New files

- **New file… (Type a name):** present in every profile's ring and as the first slice of the new-file ring. Type any name: `asd.php`, `notes.txt`, `README`, or `Project/` for a folder. Known types (`.docx`, `.xlsx`, `.rtf`, `.html`, `.php`, `.py`…) get valid starter content; anything else is created empty. When you drop a file on this slice, the new file goes into that file's folder.
- **Built-in templates:** TXT, Markdown, Word, Excel, RTF, CSV, HTML, Folder, and more (toggle them in Settings).
- **Your own templates:** every file in `~/Library/Application Support/Orbit/Templates` gets its own slice and is copied when picked.

## Settings

- **General:** trigger key (⌥ by default, or ⌃ / ⌘), launch at login (on by default), reveal results in Finder. ⌥ can be held before or during the drag. With ⌃, start the drag first: on a Mac, Control-click opens the context menu.
- **Format ring:** one profile per file type, its slices and their order, and which extensions it applies to. Files of different kinds dragged together use the "Mixed files" profile. A warning appears if an extension belongs to two profiles.
- **New file:** shortcut recorder, which built-in templates are shown, and what to do after creating a file.
- **Tools:** whether ffmpeg, cwebp and LibreOffice were found.

## CLI

```sh
ln -s /Applications/Orbit.app/Contents/Resources/orbit /usr/local/bin/orbit
orbit convert photo.heic --to jpg100
orbit convert movie.mov --to mp4-720 --progress   # Ctrl-C cancels and cleans up
orbit convert a.pdf b.pdf --to merge-pdf
orbit new index.php ~/Sites/project
orbit presets photo.png
```

## How it works

Drag detection needs no Accessibility permission. When idle, only a mouse-down monitor is registered (≈0% CPU). While the mouse is held, Orbit checks the trigger key and the system drag pasteboard's `changeCount`, and stops as soon as the mouse is released. The ring is a non-activating panel that acts as a drop target, so Finder keeps focus. Source files are never modified.
