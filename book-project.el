;;; book-project.el --- manuscript conventions: manifest, chapters, build  -*- lexical-binding: t; -*-

;; Author: Will Estes
;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: convenience, tools, text
;; URL: https://gitea.reground.org/will/emacs-book-project
;; SPDX-License-Identifier: GPL-3.0-or-later

;; Copyright (C) 2026 Will Estes

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;; A "book" is any directory tree containing a manifest (by default
;; chapters/manifest.txt, then manifest.txt).  The manifest format and
;; numbering rules are those of assemble-manuscript.
;;
;; Two separate pieces:
;;   - a project.el backend, so a book is automatically a project
;;     (C-x p w, C-x p q, C-x p b ... just work, no .project file needed);
;;   - `book-mode', a minor mode with commands under `book-command-prefix'
;;     (default C-c m), enabled automatically for files and directories
;;     inside a book.
;;
;;   f   find a chapter, listed in reading order
;;   n   next chapter                 p   previous chapter
;;   m   open the manifest
;;   o   in the manifest: open the file named on this line
;;   a   assemble the manuscript (the target named `book-assemble-target')
;;   b   build an output, e.g. the epub (a target from `book-targets')
;;   e   open a built output (C-u: the other way, in/outside Emacs)
;;   d   visit a directory of the book (`book-sections')
;;   w   word count of this chapter
;;   W   word count of the book (C-u: per chapter, in a buffer)
;;
;; Everything that is a convention is a user option in the `book' group, and
;; can be set per book from a .dir-locals.el.

(require 'project)
(require 'seq)
(require 'subr-x)
(require 'cl-lib)

(defgroup book nil
  "Tools for book-length writing projects."
  :group 'tools
  :prefix "book-")

;;;; Options: what a book looks like

(defcustom book-manifest-files '("chapters/manifest.txt" "manifest.txt")
  "Manifest paths relative to the book root, in order of preference.
A directory containing any of these is a book.  This is the order
assemble-manuscript itself uses."
  :type '(repeat string))

(defcustom book-source-extension "md"
  "Extension, without the dot, of chapter source files."
  :type 'string)

(defcustom book-title-regexp "^# +\\(.+?\\) *$"
  "Regexp whose first group is a chapter's title, searched from the top.
The default is a Markdown level-one heading."
  :type 'regexp)

(defcustom book-sections
  '(("book root" . "")
    ("chapters" . "chapters/")
    ("manuscript" . "manuscript/")
    ("front matter" . "manuscript/01_front_matter/")
    ("main matter" . "manuscript/02_main_matter/")
    ("back matter" . "manuscript/03_back_matter/")
    ("assets" . "manuscript/assets/"))
  "Directories offered by `book-visit-section': (LABEL . PATH-FROM-ROOT).
Entries whose directory doesn't exist are left out."
  :type '(alist :key-type string :value-type string))

;;;; Options: building and opening

(defcustom book-targets
  '(("assemble" :command "make assemble")
    ("epub" :command "make epub" :output "*.epub" :open emacs))
  "Things that can be built, as (NAME . PLIST).
PLIST keys:
  :command  shell command, run in the book root
  :output   glob, relative to the book root, for the file it produces
  :open     `emacs' or `external': how `book-open-output' opens it
            (default: `emacs' for .epub, otherwise `external')
Targets with :output are offered by `book-build' and `book-open-output'."
  :type '(alist :key-type string :value-type plist))

(defcustom book-assemble-target "assemble"
  "Name of the entry in `book-targets' that `book-assemble' runs."
  :type 'string)

(defcustom book-external-open-command "xdg-open"
  "Program used to open outputs outside Emacs."
  :type 'string)

;;;; Options: headings and speech

(defcustom book-heading-source 'assembler
  "Where chapter and part headings come from.
`assembler' asks assemble-manuscript for a dry run, so headings are exactly
what it will write; it falls back to the formats below if the tool is
missing or its output doesn't match the manifest.  `manifest' always uses
the formats below."
  :type '(choice (const assembler) (const manifest)))

(defcustom book-heading-formats
  '((chapter . "Chapter %d: %s")
    (labelled . "%s: %s")
    (part . "Part %d: %s")
    (part-untitled . "Part %d"))
  "How headings are written when parsing the manifest ourselves.
The defaults match assemble-manuscript.  `chapter' takes a number and a
title; `labelled' a label and a title; `part' a number and a title;
`part-untitled' a number."
  :type '(alist :key-type symbol :value-type string))

(defcustom book-part-separator ", "
  "Text between a chapter's part and its own heading, in announcements.
The part comes first so that a number in it is never heard as belonging
to the chapter."
  :type 'string)

(defcustom book-word-count-function #'book-word-count-plain
  "Function that counts words in the current buffer and returns a number.
`book-word-count-plain' counts everything; `book-word-count-prose' skips
front matter and heading lines."
  :type 'function)

(defcustom book-auto-longlines nil
  "Non-nil means turn on `longlines-mode' for chapter files in a book.
The wrap width is the buffer's `fill-column'."
  :type 'boolean)

;;;; Options: keys

(defvar book-mode-map (make-sparse-keymap)
  "Keymap for `book-mode'.")

(defconst book--commands
  '(("f" . book-find-chapter)
    ("n" . book-next-chapter)
    ("p" . book-previous-chapter)
    ("m" . book-open-manifest)
    ("o" . book-open-file-on-line)
    ("a" . book-assemble)
    ("b" . book-build)
    ("e" . book-open-output)
    ("d" . book-visit-section)
    ("w" . book-word-count-chapter)
    ("W" . book-word-count-book))
  "Keys, relative to `book-command-prefix', and their commands.")

(defvar book-command-prefix)

(defun book--install-keys ()
  "Rebuild `book-mode-map' from `book-command-prefix'."
  (let ((prefix (make-sparse-keymap)))
    (dolist (c book--commands)
      (define-key prefix (car c) (cdr c)))
    (setcdr book-mode-map nil)
    (define-key book-mode-map (kbd book-command-prefix) prefix)))

(defcustom book-command-prefix "C-c m"
  "Key sequence, in `kbd' syntax, under which the book commands live."
  :type 'string
  :set (lambda (symbol value)
         (set-default symbol value)
         (book--install-keys)))

;;;; Finding the book

(defun book--has-manifest-p (dir)
  (seq-some (lambda (m) (file-exists-p (expand-file-name m dir)))
            book-manifest-files))

(defun book-root (&optional dir)
  "Return the root directory of the book containing DIR, or nil."
  ;; Try the manifest names in order, so that "chapters/manifest.txt" wins
  ;; over a bare "manifest.txt" that happens to be inside chapters/.
  (let ((root (seq-some
               (lambda (m)
                 (locate-dominating-file
                  (or dir default-directory)
                  (lambda (d) (file-exists-p (expand-file-name m d)))))
               book-manifest-files)))
    (when root (file-name-as-directory (expand-file-name root)))))

;; A manifest may list a file that lives elsewhere, even in another book.
;; Such a buffer remembers which book it was reached from.
(defvar-local book--home nil
  "Root of the book this buffer was visited from, if not its own.")
(put 'book--home 'permanent-local t)

(defun book--require-root ()
  (or book--home
      (book-root)
      (user-error "Not inside a book (no %s found)"
                  (string-join book-manifest-files " or "))))

(defun book--manifest-path (root)
  "Return the manifest file of the book at ROOT."
  (let ((m (seq-find (lambda (f) (file-exists-p (expand-file-name f root)))
                     book-manifest-files)))
    (expand-file-name (or m (car book-manifest-files)) root)))

(defun book--source-dir (root)
  "Directory holding the chapter source files (the manifest's directory)."
  (file-name-directory (book--manifest-path root)))

;;;; project.el backend

(defun book-project-try (dir)
  "Project backend: DIR is a project if it is inside a book."
  (let ((root (book-root dir)))
    (when root (cons 'book root))))

(cl-defmethod project-root ((project (head book)))
  (cdr project))

;; Appended, so version control still wins when a book is also a git repo.
(add-hook 'project-find-functions #'book-project-try t)

;;;; Reading the manifest

(defun book--file-title (path)
  "Return the title of the chapter at PATH, or its base name."
  (or (when (file-readable-p path)
        (with-temp-buffer
          (insert-file-contents path nil 0 8192)
          (goto-char (point-min))
          (when (re-search-forward book-title-regexp nil t)
            ;; drop a trailing Pandoc attribute block, e.g. "{.recto}"
            (string-trim (replace-regexp-in-string
                          "[ \t]*{[^}]*}[ \t]*\\'" "" (match-string 1))))))
      (file-name-sans-extension (file-name-nondirectory path))))

(defun book--format-heading (kind &rest args)
  (apply #'format (alist-get kind book-heading-formats) args))

(defun book--parse-lines (mpath)
  "Parse the manifest at MPATH into raw entries and numbering settings.
Return (RAW CHAPTERS-NUMBERED PARTS-NUMBERED)."
  (let ((chapters-numbered t) (parts-numbered t) raw (n 0))
    (with-temp-buffer
      (insert-file-contents mpath)
      (dolist (line (split-string (buffer-string) "\n"))
        (cl-incf n)
        (let ((s (string-trim line)))
          (cond
           ((or (string-empty-p s) (string-prefix-p ";" s)) nil)
           ((string-prefix-p "@" s)
            (when (string-match "\\`@\\([a-z]+\\) *: *\\(numbered\\|unnumbered\\)\\'" s)
              (let ((k (match-string 1 s))
                    (v (equal (match-string 2 s) "numbered")))
                (cond ((equal k "chapters")
                       (setq chapters-numbered (and chapters-numbered v)))
                      ((equal k "parts")
                       (setq parts-numbered (and parts-numbered v)))))))
           ((string-prefix-p "#" s)
            (let* ((rest (string-trim (substring s 1)))
                   (unnumbered (string-prefix-p "=" rest)))
              (push (list :part t :numbered (not unnumbered)
                          :title (string-trim (if unnumbered (substring rest 1) rest))
                          :line n)
                    raw)))
           (t
            (let* ((eq-pos (string-search "=" s))
                   (file (string-trim (if eq-pos (substring s 0 eq-pos) s)))
                   (label (and eq-pos (string-trim (substring s (1+ eq-pos))))))
              (push (list :file file :unnumbered (and eq-pos t)
                          :label (and label (not (string-empty-p label)) label)
                          :line n)
                    raw)))))))
    (list (nreverse raw) chapters-numbered parts-numbered)))

(defun book--assembler-headings (root mpath)
  "Ask assemble-manuscript for its headings, using a dry run.
Return (PARTS . CHAPTERS), each a list of heading strings in order, or nil
if the tool is unavailable or fails.  A dry run changes nothing."
  (when (executable-find "assemble-manuscript")
    (with-temp-buffer
      (let ((default-directory root))
        (when (eq 0 (call-process "assemble-manuscript" nil t nil "-n" "-m" mpath))
          (goto-char (point-min))
          (let (parts chapters)
            (while (re-search-forward
                    "^\\(\\S-+\\)  # \\(.*?\\)\\(?: {[^}]*}\\)?$" nil t)
              (let ((file (match-string 1)) (heading (match-string 2)))
                (if (string-suffix-p "/00_part.md" file)
                    (push heading parts)
                  (push heading chapters))))
            (cons (nreverse parts) (nreverse chapters))))))))

(defun book--read-manifest (root)
  "Parse the manifest of the book at ROOT.
Return a list, in manifest order, of plists:
  (:type chapter :file F :path P :heading H :part PART-HEADING :line N)
  (:type part :heading H :line N)
Numbering follows assemble-manuscript: chapters are numbered across the
whole book; parts are numbered separately."
  (let* ((mpath (book--manifest-path root))
         (dir (file-name-directory mpath)))
    (unless (file-readable-p mpath)
      (user-error "No manifest at %s" mpath))
    (pcase-let* ((`(,raw ,chapters-numbered ,parts-numbered) (book--parse-lines mpath))
                 (part-no 0) (chap-no 0) (current-part nil) (items nil))
      (dolist (r raw)
        (if (plist-get r :part)
            (let* ((title (plist-get r :title))
                   (numbered (and (plist-get r :numbered) parts-numbered))
                   (heading
                    (progn
                      (when numbered (cl-incf part-no))
                      (cond ((and numbered (not (string-empty-p title)))
                             (book--format-heading 'part part-no title))
                            (numbered (book--format-heading 'part-untitled part-no))
                            ((not (string-empty-p title)) title)
                            (t "Part")))))
              (setq current-part heading)
              (push (list :type 'part :heading heading :line (plist-get r :line)) items))
          (let* ((file (plist-get r :file))
                 (path (expand-file-name file dir))
                 (title (book--file-title path))
                 (numbered (and (not (plist-get r :unnumbered)) chapters-numbered))
                 (label (plist-get r :label))
                 (heading (progn
                            (when numbered (cl-incf chap-no))
                            (cond (numbered (book--format-heading 'chapter chap-no title))
                                  (label (book--format-heading 'labelled label title))
                                  (t title)))))
            (push (list :type 'chapter :file file :path path :heading heading
                        :part current-part :line (plist-get r :line))
                  items))))
      (setq items (nreverse items))
      (if (eq book-heading-source 'assembler)
          (book--apply-assembler-headings items root mpath)
        items))))

(defun book--apply-assembler-headings (items root mpath)
  "Replace ITEMS' headings with the assembler's, if they line up."
  (let* ((theirs (book--assembler-headings root mpath))
         (parts (seq-filter (lambda (i) (eq (plist-get i :type) 'part)) items))
         (chapters (seq-filter (lambda (i) (eq (plist-get i :type) 'chapter)) items)))
    (if (and theirs
             (= (length (car theirs)) (length parts))
             (= (length (cdr theirs)) (length chapters)))
        (let ((ph (car theirs)) (ch (cdr theirs)) current-part)
          (mapcar
           (lambda (i)
             (if (eq (plist-get i :type) 'part)
                 (let ((h (pop ph)))
                   (setq current-part h)
                   (plist-put (copy-sequence i) :heading h))
               (let ((c (copy-sequence i)))
                 (setq c (plist-put c :heading (pop ch)))
                 (plist-put c :part current-part))))
           items))
      items)))

(defun book--chapters (root)
  (seq-filter (lambda (i) (eq (plist-get i :type) 'chapter))
              (book--read-manifest root)))

(defun book--display (chapter)
  "Return CHAPTER's heading, with its part first when it has one.
For example \"Part 2: Title, Chapter 11: Title\"."
  (let ((part (plist-get chapter :part)))
    (if part
        (concat part book-part-separator (plist-get chapter :heading))
      (plist-get chapter :heading))))

;;;; Navigation

;; Both are defined with the minor mode, below.
(defvar book-mode)

(defun book--visit (path root)
  "Visit PATH as part of the book at ROOT."
  (find-file path)
  (setq book--home (unless (equal (book-root) root) root))
  ;; An outside file need not be in any book of its own.
  (when (and book--home (not book-mode))
    (book-mode 1)))

;; Candidates start with the part, so match anywhere in the text: typing
;; "Chapter 11" finds the chapter without typing its part first.
(setf (alist-get 'book-chapter completion-category-defaults)
      '((styles substring basic)))

(defun book--ordered-table (candidates &optional category)
  "Completion table over CANDIDATES that keeps their order."
  (lambda (string pred action)
    (if (eq action 'metadata)
        `(metadata (category . ,(or category 'book-chapter))
                   (display-sort-function . identity)
                   (cycle-sort-function . identity))
      (complete-with-action action candidates string pred))))

;;;###autoload
(defun book-find-chapter ()
  "Visit a chapter, chosen from the manifest in reading order."
  (interactive)
  (let* ((root (book--require-root))
         (chapters (book--chapters root))
         (cands (mapcar (lambda (c) (cons (book--display c) c)) chapters))
         (choice (completing-read "Chapter: " (book--ordered-table cands) nil t)))
    (book--visit (plist-get (cdr (assoc choice cands)) :path) root)))

(defun book--current-index (chapters)
  (let ((here (and buffer-file-name (file-truename buffer-file-name))))
    (cl-position-if (lambda (c) (equal (file-truename (plist-get c :path)) here))
                    chapters)))

(defun book--step (delta)
  (let* ((root (book--require-root))
         (chapters (book--chapters root))
         (i (book--current-index chapters)))
    (unless i (user-error "This buffer is not a chapter listed in the manifest"))
    (let ((j (+ i delta)))
      (cond ((< j 0) (user-error "This is the first chapter"))
            ((>= j (length chapters)) (user-error "This is the last chapter"))
            (t (book--visit (plist-get (nth j chapters) :path) root)
               (message "%s" (book--display (nth j chapters))))))))

;;;###autoload
(defun book-next-chapter ()
  "Visit the next chapter in manifest order."
  (interactive)
  (book--step 1))

;;;###autoload
(defun book-previous-chapter ()
  "Visit the previous chapter in manifest order."
  (interactive)
  (book--step -1))

;;;###autoload
(defun book-open-manifest ()
  "Visit the manifest of the current book."
  (interactive)
  (find-file (book--manifest-path (book--require-root))))

;;;###autoload
(defun book-open-file-on-line ()
  "In the manifest, visit the chapter file named on the current line."
  (interactive)
  (let* ((root (book--require-root))
         (line (string-trim (buffer-substring-no-properties
                             (line-beginning-position) (line-end-position)))))
    (when (or (string-empty-p line)
              (string-match-p "\\`[;#@]" line))
      (user-error "No chapter file on this line"))
    (let* ((eq-pos (string-search "=" line))
           (file (string-trim (if eq-pos (substring line 0 eq-pos) line)))
           (path (expand-file-name file (book--source-dir root))))
      (unless (file-exists-p path)
        (user-error "No such file: %s" path))
      (book--visit path root))))

;;;###autoload
(defun book-visit-section ()
  "Open one of the book's directories (`book-sections') in Dired."
  (interactive)
  (let* ((root (book--require-root))
         (options (seq-filter
                   #'cdr
                   (mapcar (lambda (s)
                             (let ((dir (expand-file-name (cdr s) root)))
                               (when (file-directory-p dir) (cons (car s) dir))))
                           book-sections))))
    (unless options (user-error "None of the book's directories exist"))
    (let ((choice (completing-read "Visit: "
                                   (book--ordered-table options 'book-section)
                                   nil t)))
      (dired (cdr (assoc choice options))))))

;;;; Building and opening

(defun book--run (command root)
  (let ((default-directory root))
    (compile command)))

(defun book--target (name)
  (or (assoc name book-targets)
      (user-error "No build target named %s in `book-targets'" name)))

(defun book--output-targets ()
  (seq-filter (lambda (tg) (plist-get (cdr tg) :output)) book-targets))

(defun book--choose-target (targets prompt)
  (cond ((null targets) (user-error "No targets with an output in `book-targets'"))
        ((null (cdr targets)) (car targets))
        (t (assoc (completing-read prompt (mapcar #'car targets) nil t) targets))))

;;;###autoload
(defun book-assemble ()
  "Assemble the manuscript from the manifest."
  (interactive)
  (let ((root (book--require-root))
        (target (book--target book-assemble-target)))
    (book--run (plist-get (cdr target) :command) root)))

;;;###autoload
(defun book-build ()
  "Build an output (for example the epub), choosing a target if there are several."
  (interactive)
  (let* ((root (book--require-root))
         (target (book--choose-target (book--output-targets) "Build: ")))
    (book--run (plist-get (cdr target) :command) root)))

;;;###autoload
(defun book-open-output (&optional flip)
  "Open a built output.  With a prefix, open it the other way.
Each target's :open decides between Emacs and the external program."
  (interactive "P")
  (let* ((root (book--require-root))
         (target (book--choose-target (book--output-targets) "Open: "))
         (glob (plist-get (cdr target) :output))
         (files (file-expand-wildcards (expand-file-name glob root) t)))
    (unless files
      (user-error "Nothing built yet for %s; build it with the build command" (car target)))
    (let* ((file (if (cdr files) (completing-read "File: " files nil t) (car files)))
           (how (or (plist-get (cdr target) :open)
                    (if (string-suffix-p ".epub" file) 'emacs 'external)))
           (how (if flip (if (eq how 'emacs) 'external 'emacs) how)))
      (if (eq how 'emacs)
          (find-file file)
        (call-process book-external-open-command nil 0 nil file)))))

;;;; Word counts

(defun book-word-count-plain ()
  "Count every word in the buffer."
  (count-words (point-min) (point-max)))

(defun book-word-count-prose ()
  "Count words in the buffer, skipping YAML front matter and heading lines."
  (let ((text (buffer-substring-no-properties (point-min) (point-max))))
    (with-temp-buffer
      (insert text)
      (goto-char (point-min))
      (when (looking-at "---[ \t]*$")
        (forward-line 1)
        (if (re-search-forward "^\\(---\\|\\.\\.\\.\\)[ \t]*$" nil t)
            (delete-region (point-min) (min (point-max) (1+ (point))))
          (goto-char (point-min))))
      (goto-char (point-min))
      (while (re-search-forward "^#+ .*$" nil t)
        (replace-match ""))
      (count-words (point-min) (point-max)))))

(defun book--commas (n)
  (let ((s (number-to-string n)))
    (while (string-match "\\`\\([0-9]+\\)\\([0-9]\\{3\\}\\)" s)
      (setq s (replace-match "\\1,\\2" nil nil s)))
    s))

(defun book--file-words (path)
  (with-temp-buffer
    (insert-file-contents path)
    (funcall book-word-count-function)))

;;;###autoload
(defun book-word-count-chapter ()
  "Say how many words are in the current chapter."
  (interactive)
  (message "%s words in this chapter"
           (book--commas (save-restriction
                           (widen)
                           (funcall book-word-count-function)))))

;;;###autoload
(defun book-word-count-book (&optional per-chapter)
  "Say how many words are in the book.  With a prefix, list each chapter."
  (interactive "P")
  (let* ((root (book--require-root))
         (chapters (book--chapters root))
         (counts (mapcar (lambda (c)
                           (cons c (if (file-readable-p (plist-get c :path))
                                       (book--file-words (plist-get c :path))
                                     0)))
                         chapters))
         (total (apply #'+ (mapcar #'cdr counts))))
    (if per-chapter
        (with-current-buffer (get-buffer-create "*Book word count*")
          (let ((inhibit-read-only t))
            (erase-buffer)
            (dolist (c counts)
              (insert (format "%s: %s words\n"
                              (plist-get (car c) :heading) (book--commas (cdr c)))))
            (insert (format "Total: %s words in %d chapters\n"
                            (book--commas total) (length counts)))
            (goto-char (point-min)))
          (special-mode)
          (pop-to-buffer (current-buffer)))
      (message "%s words in %d chapters" (book--commas total) (length counts)))))

;;;; The minor mode

(defun book--chapter-file-p (file)
  (let ((root (book-root (file-name-directory file))))
    (and root
         (string-prefix-p (book--source-dir root) (expand-file-name file))
         (not (equal (expand-file-name file) (book--manifest-path root))))))

(declare-function longlines-mode "longlines" (&optional arg))

(defun book--maybe-longlines ()
  (when (and book-auto-longlines
             buffer-file-name
             (string-suffix-p (concat "." book-source-extension) buffer-file-name)
             (book--chapter-file-p buffer-file-name))
    (require 'longlines)
    (longlines-mode 1)))

;;;###autoload
(define-minor-mode book-mode
  "Commands for working inside a book (a directory with a manifest)."
  :lighter " Book"
  :keymap book-mode-map
  (when book-mode
    (book--maybe-longlines)))

(defun book-mode-maybe ()
  "Turn on `book-mode' when the current buffer is inside a book."
  (when (and (not (minibufferp))
             (not book-mode)
             (book-root))
    (book-mode 1)))

(add-hook 'find-file-hook #'book-mode-maybe)
(add-hook 'dired-mode-hook #'book-mode-maybe)

(provide 'book-project)
;;; book-project.el ends here
