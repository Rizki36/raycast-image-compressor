# Clipboard Image Compressor

Take a screenshot with ⇧⌘4, place the cursor in the app where you want to paste, and open **Compress Clipboard Image** in Raycast. **Latest Screenshot** shows the newest macOS screenshot from the last 5 minutes. The command looks in the **Save to** folder set under ⇧⌘5 → **Options** (Desktop by default). If the floating thumbnail is still visible, the screenshot appears after macOS saves the file.

If you copy a screenshot with ⌃⇧⌘4 or copy one PNG or JPEG file in Finder, use **Clipboard Image**. Choose a preset from either section with the arrow keys and press **Enter** to paste. The result stays on the clipboard so you can paste it again with ⌘V. Press **Esc** to cancel.

| Preset | JPEG quality | Dimensions |
| --- | --- | --- |
| Balanced (default) | 75% | Original resolution |
| High Quality | 90% | Original resolution |
| Small File | 60% | Up to 1,600 pixels on the longest side |

The list shows the actual output size for each preset. Hover over a size to see the exact byte count. If the JPEG is as large as or larger than the source PNG or JPEG, the preset keeps the original file, including its dimensions and any transparency. JPEG conversion fills transparent areas with white. All image processing takes place in memory on your Mac.

To set a keyboard shortcut, open **Raycast Settings → Extensions → Compress Clipboard Image → Record Hotkey**. Automatic pasting requires Raycast permission in **System Settings → Privacy & Security → Accessibility** and an app that accepts pasted images. If focus does not return to the app or keyboard access is denied, paste with ⌘V. The receiving app may re-encode the pasted image.

## Local development

Use macOS, Raycast, Node.js 22.22.2 or later, and Xcode Command Line Tools. Run these commands from this folder.

```sh
npm ci
npm run dev
```

The development command compiles the Swift helper for your Mac and registers the local extension with Raycast. Run it again after changing the Swift code.

```sh
npm run lint
npm test
npm run build
```

The tests use temporary screenshot files and a private pasteboard. The standalone build is saved in `dist/`.
# raycast-image-compressor
