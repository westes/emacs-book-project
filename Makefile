EMACS ?= emacs

test:
	$(EMACS) -Q --batch -L . -L test -l test/book-project-test.el -f ert-run-tests-batch-and-exit

compile:
	$(EMACS) -Q --batch -L . -f batch-byte-compile book-project.el

.PHONY: test compile
