# The dmg's window layout

`DS_Store` is Finder's own layout file for the dmg window (docs/decisions.md, 4C-5). `tools/release.sh` copies it into the dmg as `.DS_Store`. It's kept without the dot so git doesn't ignore it.

It holds: icon view, unsorted, 128 pt icons, `Sleight.app` at the left and `Applications` at the right, and the window's size and position (627 × 343, origin 400, 200 on the main display, counted from its bottom-left corner).

## Remaking it

Only needed if the layout changes (new icon names, a background, a different size).

1. Make a writable image of the staged folder: `diskutil image create from --format UDRW --volumeName Sleight <folder with Sleight.app and the Applications link> layout.dmg`, then open it.
2. In Finder: View › Show View Options, set Sort By to None and the icon size; drag the icons into place and resize the window. **Do this on the main display:** the window's position is saved, and a position on a second screen opens off-screen for most people.
3. Close the window (Finder writes the file then), copy `/Volumes/Sleight/.DS_Store` here as `DS_Store`, and eject.
4. Run `bash tools/release.sh`, open the new dmg and check the window.
