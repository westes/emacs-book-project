;;; book-project-test.el --- tests for book-project  -*- lexical-binding: t; -*-

(require 'ert)
(require 'book-project)

(defmacro book-test-with-book (manifest &rest body)
  "Run BODY with `root' bound to a temporary book using MANIFEST text."
  (declare (indent 1))
  `(let* ((root (file-name-as-directory (make-temp-file "book-test" t)))
          (book-heading-source 'manifest))
     (unwind-protect
         (progn
           (make-directory (expand-file-name "chapters" root))
           (with-temp-file (expand-file-name "chapters/manifest.txt" root)
             (insert ,manifest))
           (dolist (f '("a" "b" "c"))
             (with-temp-file (expand-file-name (concat "chapters/" f ".md") root)
               (insert (format "# Title %s {.recto}\n\nOne two three.\n" f))))
           ,@body)
       (delete-directory root t))))

(ert-deftest book-project-detects-root ()
  (book-test-with-book "a.md\n"
    (should (equal (book-root (expand-file-name "chapters/" root)) root))))

(ert-deftest book-project-numbers-chapters-across-parts ()
  (book-test-with-book "# One\na.md\n# Two\nb.md\nc.md\n"
    (should (equal (mapcar (lambda (c) (plist-get c :heading)) (book--chapters root))
                   '("Chapter 1: Title a" "Chapter 2: Title b" "Chapter 3: Title c")))
    (should (equal (plist-get (nth 2 (book--chapters root)) :part) "Part 2: Two"))))

(ert-deftest book-project-labels-and-unnumbered ()
  (book-test-with-book "a.md = Prologue\n#= Interlude\nb.md =\nc.md\n"
    (should (equal (mapcar (lambda (c) (plist-get c :heading)) (book--chapters root))
                   '("Prologue: Title a" "Title b" "Chapter 1: Title c")))))

(ert-deftest book-project-unnumbered-directives ()
  (book-test-with-book "@chapters: unnumbered\n@parts: unnumbered\n# Two\na.md\n"
    (let ((c (car (book--chapters root))))
      (should (equal (plist-get c :heading) "Title a"))
      (should (equal (plist-get c :part) "Two")))))

(ert-deftest book-project-announces-part-first ()
  (book-test-with-book "# Two\na.md\n"
    (should (equal (book--display (car (book--chapters root)))
                   "Part 1: Two, Chapter 1: Title a"))))

(ert-deftest book-project-matches-assembler ()
  "When assemble-manuscript is installed, its headings equal ours."
  (skip-unless (executable-find "assemble-manuscript"))
  (book-test-with-book "# One\na.md\n#= Two\nb.md = Label\nc.md\n"
    (let ((ours (mapcar (lambda (c) (plist-get c :heading)) (book--chapters root)))
          (book-heading-source 'assembler))
      (should (equal (mapcar (lambda (c) (plist-get c :heading)) (book--chapters root))
                     ours)))))

(ert-deftest book-project-word-count ()
  (with-temp-buffer
    (insert "# Title\n\nOne two three.\n")
    (should (= (book-word-count-plain) 4))))

(ert-deftest book-project-outside-piece-stays-in-the-book-it-came-from ()
  (book-test-with-book "a.md\n"
    (let ((other root))
      (book-test-with-book (format "%schapters/a.md\nb.md\n" other)
        (unwind-protect
            (save-window-excursion
              (book--visit (expand-file-name "chapters/b.md" root) root)
              (should-not book--home)
              (book-previous-chapter)
              (should (equal buffer-file-name
                             (expand-file-name "chapters/a.md" other)))
              (should (equal (book--require-root) root))
              (book-next-chapter)
              (should (equal buffer-file-name
                             (expand-file-name "chapters/b.md" root)))
              ;; reached from its own book, the piece belongs to it again
              (book--visit (expand-file-name "chapters/a.md" other) other)
              (should (equal (book--require-root) other)))
          (dolist (b (buffer-list))
            (when (buffer-file-name b) (kill-buffer b))))))))

(provide 'book-project-test)
;;; book-project-test.el ends here
