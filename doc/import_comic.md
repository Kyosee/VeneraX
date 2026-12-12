# Import Comic

## Introduction

VeneraX supports importing comics from local files.
However, the comic files must be in a specific format.

## Restore Local Downloads

If you migrated the app and kept the local download folder but lost `local.db`,
you can restore the local database by scanning the current local path.

- Open `Local` -> `Import` -> `Restore local downloads`.
- The app scans the current local storage path and rebuilds entries.
- It does not copy files or add favorites.
- Duplicates (same title or directory) are skipped.

Before running this, check Settings → Downloads & storage → Storage locations →
"Storage Path for local comics". It must point to the folder containing the
downloaded comics. Use "Set New Storage Path" on the same page to change it.

## Comic Directory

A directory considered as a comic directory only if it follows one of the following two types of structure:

**Without Chapter**

```
comic_directory
├── cover.[ext]
├── img1.[ext]
├── img2.[ext]
├── img3.[ext]
├── ...
```

**With Chapter**

```
comic_directory
├── cover.[ext]
├── chapter1
│   ├── img1.[ext]
│   ├── img2.[ext]
│   ├── img3.[ext]
│   ├── ...
├── chapter2
│   ├── img1.[ext]
│   ├── img2.[ext]
│   ├── img3.[ext]
│   ├── ...
├── ...
```

The file name can be anything, but the extension must be a valid image extension.

The page order is determined by the file name. App will sort the files by name and display them in that order.

Cover image is optional. 
If there is a file named `cover.[ext]` in the directory, it will be considered as the cover image.
Otherwise, the first image will be considered as the cover image.

The name of directory will be used as comic title. And the name of chapter directory will be used as chapter title.

## PDF

Choose **Import files** for a PDF or a ZIP containing multiple PDFs. To import
separate volumes together, choose **Import folder** and select the folder
that directly contains the PDFs. Each PDF becomes one comic named after the
file. Pages keep their original order, and the first page serves as the cover.

On iPhone and iPad, **Import files** also lets you select multiple PDFs or
comic archives at once. Try this if the system picker does not return the
selected folder. If some files fail, successfully imported comics stay in your library.

Pages are converted to PNG images in the app local path, even when
**Copy to app local path** is unchecked. The source PDF is unchanged and is no longer needed
after import. Conversion requires additional storage and may take time for large
documents. Images are rendered at up to 144 dpi, with the longest edge capped at
2400 pixels. PDFs that require a password are not supported.

## Archive

VeneraX supports importing comics from archive files.

Currently, VeneraX supports the following archive formats:
- `.cbz`
- `.cb7`
- `.zip`
- `.7z`

Inside the archive, any of these layouts works:

- Images at the top level (one comic, no chapters).
- One subdirectory per chapter, each holding that chapter's images.
- One subdirectory per comic, when the top level has no images and no metadata
  file. Every subdirectory is then imported as its own comic.
- Archives nested inside the archive, so a folder of `.cbz` files zipped
  together imports every comic it contains.
- PDF volumes, each imported as a separate comic.

Image extensions are matched case-insensitively, and pages are sorted in
natural order (`2.jpg` before `10.jpg`), so archives that don't zero-pad page
numbers keep their reading order.

A wrapping directory is transparent: `archive.cbz/comic_name/1.jpg` is treated
the same as `archive.cbz/1.jpg`.

`cover.[ext]` is used as the cover when present. `details.json`,
`ComicInfo.xml` and `metadata.json` are read for title, author, tags and
description when present; otherwise the file or directory name becomes the
title.
