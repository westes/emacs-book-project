# emacs-book-project

Emacs commands for writing a book as a folder of Markdown chapters ordered by
a manifest file. It is the Emacs side of
[assemble-manuscript](../assemble-manuscript): same manifest format, same
numbering rules, same headings.

It is written to be driven by ear. Every command announces something short and
useful, chapters are listed in reading order, and a chapter's part is spoken
first ("Part 2, Chapter 6: Six Blocks") so a number is never heard as belonging
to the wrong thing.

## What a book is

Any directory tree containing `chapters/manifest.txt` (or `manifest.txt`).
Nothing else is required: no project file, no marker. Because of that, a book is
automatically a `project.el` project, so `C-x p p`, `C-x p f`, `C-x p b`,
`C-x p k` and the rest work in it with no setup.

## Pieces from elsewhere

A manifest line can be a path to a file in another folder or another book. When
you reach that file with these commands, its buffer stays with the book you came
from, so next, previous, assemble and build act on that book. Opened on its own,
it belongs to its own book.

## Commands

All under `C-c m` by default (`book-command-prefix`):

- `f` find a chapter, listed in reading order; type any part of its heading
- `n` / `p` next / previous chapter
- `m` open the manifest
- `o` in the manifest, open the file named on this line
- `a` assemble the manuscript (`make assemble`)
- `b` build an output, such as the epub (`make epub`)
- `e` open a built output; epubs open in Emacs (via `nov`), others with
  `xdg-open`; `C-u` does the opposite
- `d` visit one of the book's directories
- `w` word count of this chapter
- `W` word count of the whole book; `C-u W` gives one line per chapter

`book-mode` turns itself on for files and directories inside a book.

## Install

Needs Emacs 29.1 or later. From a checkout:

```elisp
(use-package book-project
  :ensure nil
  :load-path "~/opt/reground/src/emacs-book-project"
  :demand t
  :custom (book-auto-longlines t))   ; optional; see below
```

Or straight from Gitea, which also lets `package-vc-upgrade` track it:

```elisp
(use-package book-project
  :vc (:url "https://gitea.reground.org/will/emacs-book-project")
  :demand t)
```

## Options

Everything is in the `book` customize group and can be set per book from a
`.dir-locals.el`. The ones you are most likely to want:

- `book-command-prefix` (`C-c m`): where the commands live
- `book-manifest-files`: manifest names to look for, in order
- `book-source-extension` (`md`)
- `book-heading-source`: `assembler` (default) asks `assemble-manuscript -n`
  for its headings so they are exactly what it will write, falling back to our
  own parser; `manifest` always uses our parser
- `book-part-separator` (`", "`): what is spoken between part and chapter
- `book-assemble-target`, `book-targets`: the `make` targets for `a` and `b`
- `book-word-count-function`: `book-word-count-plain` counts everything,
  `book-word-count-prose` skips front matter and heading lines
- `book-auto-longlines` (nil): turn on `longlines-mode` in chapter files, so
  paragraphs are one long line on disk and wrapped at `fill-column` on screen

## Tests

```sh
make test
```

The tests build small throwaway books. One of them compares our headings with
`assemble-manuscript`'s dry run and is skipped if that tool is not installed.

## Why this exists

It is a worked example of what Emacs is good for: one readable file of about
six hundred lines, specific to one way of working, that adds navigation,
building and counting to a folder of text, with no dependencies beyond Emacs
itself.

## License

GNU General Public License, version 3 or later. See `LICENSE`.
