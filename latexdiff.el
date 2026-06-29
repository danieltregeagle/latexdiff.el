;;; latexdiff.el --- LaTeX diff integration  -*- lexical-binding: t; -*-

;; Copyright (C) 2016-2017 Launay Gaby

;; Author: Launay Gaby <gaby.launay@tutanota.com>
;; Maintainer: Launay Gaby <gaby.launay@tutanota.com>
;; Package-Requires: ((emacs "25.1"))
;; Version: 0.1.0
;; Keywords: tex, vc, tools, git
;; URL: http://github.com/galaunay/latexdiff.el

;; This file is NOT part of GNU Emacs.

;;; License:

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation; either version 3, or (at your option)
;; any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with GNU Emacs; see the file COPYING.  If not, write to the
;; Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
;; Boston, MA 02110-1301, USA.

;;; Commentary:

;; Latexdiff.el is a backend for
;; [Latexdiff](https://github.com/ftilmann/latexdiff).

;; latexdiff requires Emacs-25.1 or later.

;; Configuration:

;; latexdiff faces and behaviour can be customized through the customization
;; panel :
;; `(customize-group 'latexdiff)`
;; Latexdiff.el does not define default keybindings, so you may want to add
;; some using `define-key`.

;; Basic usage

;; File to file diff:
;; - `latexdiff` will ask for two tex files and generates a tex diff between
;;   them (that you will need to compile).
;; Version diff (git repo only):
;; - `latexdiff-vc` will ask for a previous commit
;;   number and make a pdf diff between this version and the current one.
;; - `latexdiff-vc-range` will ask for two
;;   commits number and make a pdf diff between those two versions.

;;; Code:

(require 'seq)
(require 'vc-git)

;; Faces and variables
;;;;;;;;;;;;;;;;;;;;;;;;

(defconst latexdiff--windows-p (eq system-type 'windows-nt)
  "Non-nil when running on Windows.")

(defvar-local latexdiff-runningp nil
  "t when a latexdiff process is running for the current buffer")

(defcustom latexdiff-args
  '()
  "Arguments passed to \\=`latexdiff\\=`.

You may want to add \\=`--flatten\\=` if you have project with
multiple files."
  :type 'string
  :group 'latexdiff)

(defcustom latexdiff-vc-args
  '()
  "Arguments passed to \\=`latexdiff-vc\\=`.

\\=`--force\\=` \\=`--dir\\=` and \\=`--pdf\\=` are used whatever you set here to ensure the
smooth operation of latexdiff.el.

You may want to add \\=`--flatten\\=` if you have project with
multiple files."
  :type 'string
  :group 'latexdiff)

(defcustom latexdiff-auto-display t
  "If set to \\=`t\\=`, generated diff pdf and tex files are automatically displayed.
Display occurs after generation."
  :type 'boolean
  :group 'latexdiff)

(defcustom latexdiff-pdf-viewer "Emacs"
  "Command use to view PDF diffs.

If set to \\=`Emacs\\=` (default), open the PDF within Emacs."
  :type 'string
  :group 'latexdiff)

(defcustom latexdiff-output-directory nil
  "Directory to store the generated diff files.
If nil, a subdirectory relative to the main file will be created.
If set to a path, all diff files will be saved there.
Use \".\" to save in the same directory as the original files."
  :type '(choice (const :tag "Create subdirectory" nil)
                 (directory :tag "Specific directory"))
  :group 'latexdiff)

(defcustom latexdiff-flatten nil
  "Whether to use the --flatten option for latexdiff.
This is especially important if you have dependencies in subfolders
or use \\subfile, \\include, or similar commands.
Requires that all referenced files (including .bbl) are accessible."
  :type 'boolean
  :group 'latexdiff)

(defcustom latexdiff-use-import-package nil
  "Whether to add import package in the generated diff.
The import package helps with relative file paths in LaTeX.
This inserts '\\usepackage{import}' at the start of the diff file.
Only useful when not using --flatten."
  :type 'boolean
  :group 'latexdiff)

(defcustom latexdiff-additional-preamble ""
  "Additional LaTeX code to add to the preamble of the diff file.
Can be used to add \\graphicspath or other commands to help with dependencies."
  :type 'string
  :group 'latexdiff)

(defcustom latexdiff-command nil
  "Full path to the \\=`latexdiff\\=` executable.
If nil, auto-detected at first use."
  :type '(choice (const :tag "Auto-detect" nil)
                 (string :tag "Path"))
  :group 'latexdiff)

(defcustom latexdiff-vc-command nil
  "Full path to the \\=`latexdiff-vc\\=` executable.
If nil, auto-detected at first use."
  :type '(choice (const :tag "Auto-detect" nil)
                 (string :tag "Path"))
  :group 'latexdiff)

(defcustom latexdiff-perl-path nil
  "Explicit path to a perl interpreter that has Algorithm::Diff.
If nil, auto-detected (prefers Strawberry Perl on Windows)."
  :type '(choice (const :tag "Auto-detect" nil)
                 (file :tag "Perl path"))
  :group 'latexdiff)

(defcustom latexdiff-script-path nil
  "Path to the actual latexdiff perl script (not .exe wrapper).
If nil, auto-detected from MiKTeX scripts directory."
  :type '(choice (const :tag "Auto-detect" nil)
                 (file :tag "Script path"))
  :group 'latexdiff)

(defcustom latexdiff-latex-command nil
  "Path to pdflatex executable.
If nil, auto-detected via `executable-find'."
  :type '(choice (const :tag "Auto-detect" nil)
                 (file :tag "pdflatex path"))
  :group 'latexdiff)

(defcustom latexdiff-latex-extra-passes 1
  "Number of extra pdflatex passes beyond the initial two draft passes.
Total passes = 2 (draft) + this value.
Default 1 gives 3 total passes."
  :type 'integer
  :group 'latexdiff)

(defface latexdiff-ref-labels-face
  '((t (:inherit font-lock-builtin-face)))
  "Face for the ref-labels"
  :group 'latexdiff)

(defface latexdiff-date-face
  '((t (:inherit font-lock-variable-name-face)))
  "Face for the date"
  :group 'latexdiff)

(defface latexdiff-author-face
  '((t (:inherit font-lock-keyword-face)))
  "Face for the author"
  :group 'latexdiff)

(defface latexdiff-message-face
  '((t (:inherit default)))
  "Face for the message"
  :group 'latexdiff)

(defgroup latexdiff nil
  "latexdiff integration in Emacs."
  :prefix "latexdiff-"
  :group 'tex
  :link `(url-link :tag "latexdiff homepage" "https://github.com/galaunay/latexdiff.el"))

;; Internal functions
;;;;;;;;;;;;;;;;;;;;;;

(defun latexdiff--find-executable (executable-name)
  "Find path for EXECUTABLE-NAME, trying multiple common locations."
  (cond
   ((executable-find executable-name))
   ((and latexdiff--windows-p
         (let ((miktex-paths
                (list
                 (expand-file-name (concat (getenv "PROGRAMFILES")
                                           "/MiKTeX/miktex/bin/x64/"
                                           executable-name))
                 (expand-file-name (concat (getenv "LOCALAPPDATA")
                                           "/Programs/MiKTeX/miktex/bin/x64/"
                                           executable-name)))))
           (seq-find #'file-executable-p miktex-paths))))
   (t executable-name)))

(defun latexdiff--resolve-perl ()
  "Find a perl interpreter that has Algorithm::Diff installed.
Returns the path to a working perl, or signals an error."
  (let ((candidates
         (delq nil
               (list
                latexdiff-perl-path
                (when latexdiff--windows-p "C:/Strawberry/perl/bin/perl.exe")
                (executable-find "perl")))))
    (or (seq-find
         (lambda (perl)
           (and (file-executable-p perl)
                (= 0 (call-process perl nil nil nil
                                   "-e" "use Algorithm::Diff"))))
         candidates)
        (error "No perl with Algorithm::Diff found. Install Strawberry Perl or set `latexdiff-perl-path'"))))

(defun latexdiff--find-miktex-script (script-name)
  "Locate the actual perl SCRIPT-NAME under MiKTeX's scripts directory."
  (let ((candidates
         (list
          (when (getenv "LOCALAPPDATA")
            (expand-file-name
             (concat (getenv "LOCALAPPDATA")
                     "/Programs/MiKTeX/scripts/latexdiff/" script-name)))
          (when (getenv "PROGRAMFILES")
            (expand-file-name
             (concat (getenv "PROGRAMFILES")
                     "/MiKTeX/scripts/latexdiff/" script-name))))))
    (seq-find #'file-exists-p (delq nil candidates))))

(defun latexdiff--resolve-command ()
  "Return a command list for invoking latexdiff.
On Windows, returns (perl script-path) to bypass .exe wrapper.
On Unix, returns (executable-path)."
  (cond
   ;; User explicitly set both perl and script
   ((and latexdiff-perl-path latexdiff-script-path)
    (list latexdiff-perl-path latexdiff-script-path))
   ;; Windows auto-detect
   (latexdiff--windows-p
    (let ((perl (latexdiff--resolve-perl))
          (script (or latexdiff-script-path
                      (latexdiff--find-miktex-script "latexdiff"))))
      (unless script
        (error "Cannot find latexdiff perl script. Set `latexdiff-script-path'"))
      (list perl script)))
   ;; Unix
   (t
    (let ((cmd (or latexdiff-command
                   (latexdiff--find-executable "latexdiff"))))
      (list cmd)))))

(defun latexdiff--resolve-vc-command ()
  "Return a command list for invoking latexdiff-vc.
On Windows, returns (perl script-path) to bypass .exe wrapper.
On Unix, returns (executable-path)."
  (cond
   ((and latexdiff-perl-path latexdiff-script-path)
    (list latexdiff-perl-path
          (concat (file-name-sans-extension latexdiff-script-path) "-vc")))
   (latexdiff--windows-p
    (let ((perl (latexdiff--resolve-perl))
          (script (or (when latexdiff-script-path
                        (concat (file-name-sans-extension latexdiff-script-path) "-vc"))
                      (latexdiff--find-miktex-script "latexdiff-vc"))))
      (unless script
        (error "Cannot find latexdiff-vc perl script. Set `latexdiff-script-path'"))
      (list perl script)))
   (t
    (let ((cmd (or latexdiff-vc-command
                   (latexdiff--find-executable "latexdiff-vc"))))
      (list cmd)))))

(defun latexdiff--resolve-latex-command ()
  "Return the path to pdflatex."
  (or latexdiff-latex-command
      (executable-find "pdflatex")
      (latexdiff--find-executable
       (if latexdiff--windows-p "pdflatex.exe" "pdflatex"))))

(defun latexdiff--check-if-installed ()
  "Check if latexdiff is available."
  (condition-case err
      (latexdiff--resolve-command)
    (error (error "latexdiff is not available: %s" (error-message-string err)))))

(defun latexdiff--check-if-file-produced (diff-file)
  "Check if DIFF-FILE has been produced."
  (and (file-exists-p diff-file)
       (not (eq (nth 7 (file-attributes diff-file)) 0))))

(defun latexdiff--display-pdf (filename)
  "Display the pdf FILENAME according to `latexdiff-pdf-viewer'."
  (if (string= latexdiff-pdf-viewer "Emacs")
      (find-file filename)
    (start-process "latexdiff-pdf-viewer" nil latexdiff-pdf-viewer filename)))

(defun latexdiff--join-path (dir file)
  "Join DIR and FILE into a path using forward slashes."
  (concat (file-name-as-directory dir) file))

(defun latexdiff--copy-bbl-file (tex-file source-dir)
  "Copy .bbl file from SOURCE-DIR to match TEX-FILE's basename.
pdflatex expects the .bbl to share the .tex file's name.  The original
.bbl is found by scanning \\bibliography or \\addbibresource in TEX-FILE
for the document name, falling back to any .bbl in SOURCE-DIR."
  (when (and source-dir (file-directory-p source-dir))
    (let* ((diff-dir (file-name-directory tex-file))
           (diff-base (file-name-sans-extension (file-name-nondirectory tex-file)))
           (target-bbl (expand-file-name (concat diff-base ".bbl") diff-dir))
           ;; Find all .bbl files in the source directory
           (bbl-files (directory-files source-dir t "\\.bbl\\'")))
      (when (and bbl-files (not (file-exists-p target-bbl)))
        ;; Use the first .bbl found (typically there's only one)
        (copy-file (car bbl-files) target-bbl t)
        (message "Copied %s → %s" (file-name-nondirectory (car bbl-files))
                 (file-name-nondirectory target-bbl))))))

(defun latexdiff--fix-comment-environments ()
  "Repair `comment'-package environments broken by latexdiff markup.
When an entire comment-package environment (e.g. from
\\includecomment{mainbody}) is added or deleted, latexdiff prefixes its
\\begin{ENV}/\\end{ENV} with markup such as \\DIFaddbegin on the SAME
line.  The comment package scans line-by-line and only recognizes
\\end{ENV} at the start of a line, so the prefixed \\end is missed and the
scanner runs to end-of-file (\"Runaway argument? File ended while
scanning use of \\next\").  Isolate every comment-environment delimiter
onto its own line, breaking before it (so \\end{ENV} starts the line) and
after it (so trailing \\DIF... markers are not swallowed by the scanner).
Operates on the current buffer; call inside the post-process temp buffer.
Idempotent: already-isolated delimiters are left untouched."
  (let ((names '("comment")))
    ;; Collect comment-environment names declared anywhere (covers
    ;; \includecomment/\excludecomment/\specialcomment/\generalcomment/
    ;; \processcomment, including conditional \ifbool{..}{...}{...} forms).
    (goto-char (point-min))
    (while (re-search-forward
            (concat "\\\\\\(?:include\\|exclude\\|special\\|general\\|process\\)"
                    "comment{\\([^}]+\\)}")
            nil t)
      (let ((n (match-string 1)))
        (unless (member n names) (push n names))))
    (dolist (name names)
      (dolist (delim '("begin" "end"))
        (goto-char (point-min))
        (let ((re (concat "\\\\" delim "{" (regexp-quote name) "}")))
          (while (re-search-forward re nil t)
            ;; Markers track the delimiter across our insertions.
            (let ((before (copy-marker (match-beginning 0)))
                  (after (copy-marker (match-end 0) t)))
              ;; Break AFTER the delimiter if non-whitespace follows on the
              ;; line (so e.g. a trailing \DIFaddend survives).
              (goto-char after)
              (when (looking-at "[ \t]*[^ \t\n]")
                (skip-chars-forward " \t")
                (insert "\n"))
              ;; Break BEFORE the delimiter if non-whitespace precedes it,
              ;; deleting any intervening spaces so \end{ENV} is flush at
              ;; the line start (the comment scanner rejects a leading
              ;; space before \end{ENV}).
              (goto-char before)
              (let ((p (point)))
                (skip-chars-backward " \t")
                (unless (bolp)
                  (delete-region (point) p)
                  (insert "\n")))
              (goto-char after)
              (set-marker before nil)
              (set-marker after nil))))))))

(defun latexdiff--post-process-tex-file (tex-file &optional source-dir)
  "Apply post-processing to TEX-FILE to fix dependency issues.
SOURCE-DIR, if non-nil, is the directory of the original .tex file.
Two redirects are injected so the diff compiles in a different
directory: a \\graphicspath (so pdflatex finds images) and a LaTeX
kernel \\input@path entry (so \\input, \\include, \\usepackage,
\\documentclass, \\subfile, \\lstinputlisting find their targets in
the source dir).  The .bbl file is also copied so the bibliography
renders correctly.  Comment-package environments whose delimiters
latexdiff left sharing a line with \\DIF... markup are also repaired
\(see `latexdiff--fix-comment-environments').

Known limitations (not handled here): spaces in SOURCE-DIR
\(e.g. C:/My Papers/) still break \\input@path/\\graphicspath
lookups — use the import package or an 8.3 path.  With
biblatex+biber the copied .bbl is not standalone (it needs the .bcf
plus a biber run), so the bbl-copy approach fully works only for
bibtex/natbib."
  (when (file-exists-p tex-file)
    ;; Copy .bbl file into diff directory with the diff's basename
    (latexdiff--copy-bbl-file tex-file source-dir)

    (with-temp-buffer
      (insert-file-contents tex-file)
      ;; Add import package if requested
      (when latexdiff-use-import-package
        (goto-char (point-min))
        (when (re-search-forward "\\\\documentclass" nil t)
          (forward-line 1)
          (insert "\\usepackage{import}\n")))

      ;; Redirect dependency lookups (images via \graphicspath, and
      ;; \input/\include/\usepackage/\documentclass/\subfile via the
      ;; kernel \input@path) back to the source dir.  pdflatex/kpathsea
      ;; want forward slashes on Windows, so normalize backslashes here
      ;; (mirrors `latexdiff--git-extract-revision').
      (when source-dir
        (let ((dir-for-latex (replace-regexp-in-string
                              "\\\\" "/"
                              (file-name-as-directory
                               (expand-file-name source-dir)))))
          ;; Inject \input@path redirect before \documentclass (so a
          ;; local .cls is also found).  \makeatletter is required: @
          ;; has catcode "other" before \documentclass.  Idempotent via
          ;; the sentinel comment.
          (goto-char (point-min))
          (unless (search-forward
                   "% >>> latexdiff.el dependency-root" nil t)
            (goto-char (point-min))
            (when (re-search-forward "\\\\documentclass" nil t)
              (beginning-of-line)
              (insert
               (format
                (concat
                 "%% >>> latexdiff.el dependency-root (auto-injected)\n"
                 "\\makeatletter\n"
                 "\\@ifundefined{input@path}"
                 "{\\def\\input@path{{%s}}}"
                 "{\\edef\\input@path{{%s}\\input@path}}\n"
                 "\\makeatother\n")
                dir-for-latex dir-for-latex))))
          ;; \graphicspath requires graphicx; add it if absent (graphicx
          ;; won't fall back to \input@path, so both redirects are needed)
          (unless (progn (goto-char (point-min))
                         (re-search-forward
                          "\\\\usepackage\\(?:\\[[^]]*\\]\\)?{graphicx}" nil t))
            (goto-char (point-min))
            (when (re-search-forward "\\\\documentclass" nil t)
              (forward-line 1)
              (insert "\\usepackage{graphicx}\n")))
          ;; Inject \graphicspath, idempotent via the trailing sentinel
          ;; comment (so regenerating onto already-processed text does
          ;; not stack duplicate \graphicspath lines).
          (goto-char (point-min))
          (unless (search-forward "% latexdiff.el graphicspath" nil t)
            (goto-char (point-min))
            (when (re-search-forward "\\\\begin{document}" nil t)
              (beginning-of-line)
              (insert (format "\\graphicspath{{%s}} %% latexdiff.el graphicspath\n"
                              dir-for-latex))))))

      ;; Add any custom preamble if provided
      (when (and latexdiff-additional-preamble
                 (not (string= latexdiff-additional-preamble "")))
        (goto-char (point-min))
        (when (re-search-forward "\\\\begin{document}" nil t)
          (beginning-of-line)
          (insert latexdiff-additional-preamble "\n")))

      ;; Repair comment-package environments whose \begin/\end latexdiff
      ;; left sharing a line with \DIF... markers (else the comment
      ;; scanner runs away to EOF).
      (latexdiff--fix-comment-environments)

      ;; Write the modified file
      (write-region (point-min) (point-max) tex-file))))

(defun latexdiff--overwrite-filter (proc string)
  "Process filter for PROC that auto-answers overwrite prompts in STRING."
  (when (buffer-live-p (process-buffer proc))
    (with-current-buffer (process-buffer proc)
      (goto-char (point-max))
      (insert string)))
  (when (string-match-p "\\(overwrite\\|replace\\|exist\\).*\\?" string)
    (process-send-string proc "y\n")))

(defun latexdiff--show-error-buffer (source-buffer)
  "Copy contents of SOURCE-BUFFER to *latexdiff-log* for inspection."
  (when (and source-buffer (buffer-live-p source-buffer))
    (with-current-buffer (get-buffer-create "*latexdiff-log*")
      (erase-buffer)
      (insert-buffer-substring source-buffer))))

(defun latexdiff--cleanup-files (&rest files)
  "Delete FILES that exist, ignoring errors."
  (dolist (f files)
    (when (and f (file-exists-p f))
      (ignore-errors (delete-file f)))))

;; File-to-file diff
;;;;;;;;;;;;;;;;;;;;;;

(defun latexdiff--latexdiff-sentinel (proc _msg)
  "Sentinel for latexdiff file-to-file executions.
PROC is the process to watch."
  (let* ((diff-file (process-get proc 'diff-file))
         (file1 (process-get proc 'file1))
         (file2 (process-get proc 'file2))
         (source-dir (process-get proc 'source-dir))
         (filename1 (file-name-base file1))
         (filename2 (file-name-base file2)))
    (when (get-buffer " *latexdiff*")
      (with-current-buffer " *latexdiff*"
        (write-region (point-min) (point-max) (concat diff-file ".tex")))
      (kill-buffer " *latexdiff*"))

    ;; Apply post-processing (inject \graphicspath back to source dir)
    (latexdiff--post-process-tex-file (concat diff-file ".tex") source-dir)

    ;; Display the TeX file if asked
    (when latexdiff-auto-display
      (message "[%s] Displaying TeX diff with %s" filename1 filename2)
      (find-file (concat diff-file ".tex"))))
  (setq latexdiff-runningp nil))

(defun latexdiff--prepare-output-directory (file1 &optional dir)
  "Prepare the output directory for diff files based on FILE1.
If DIR is provided, use that instead of the default behavior.
If `latexdiff-output-directory' is set, use that instead.
Returns the full path to the output directory."
  (let* ((output-dir (cond
                      (dir (expand-file-name dir))
                      (latexdiff-output-directory
                       (if (string= latexdiff-output-directory ".")
                           (file-name-directory (expand-file-name file1))
                         (expand-file-name latexdiff-output-directory)))
                      (t (latexdiff--join-path
                          (file-name-directory (expand-file-name file1))
                          "latexdiff/latexdiff-output")))))
    (unless (file-exists-p output-dir)
      (mkdir output-dir t))
    output-dir))

(defun latexdiff--compile-diff (file1 file2 &optional dir)
  "Use latexdiff to compile the diff between FILE1 and FILE2.
DIR is the path where the diff should be generated.
Generates a tex file; you still have to compile it to get a pdf diff."
  (let* ((file1 (expand-file-name file1))
         (file2 (expand-file-name file2))
         (filename1 (file-name-base file1))
         (filename2 (file-name-base file2))
         (diff-dir (latexdiff--prepare-output-directory file1 dir))
         (diff-file (latexdiff--join-path diff-dir
                                          (format "%s-%s-diff"
                                                  filename1
                                                  filename2)))
         (default-directory diff-dir)
         (latexdiff-options (if latexdiff-flatten
                                (append latexdiff-args '("--flatten"))
                              latexdiff-args))
         (cmd (latexdiff--resolve-command))
         (process nil))
    (latexdiff--check-if-installed)
    (setq latexdiff-runningp t)
    (message "[%s] Generating latex diff with %s" filename1 filename2)
    (setq process (apply #'start-process "latexdiff" " *latexdiff*"
                         (append cmd latexdiff-options (list file1 file2))))
    (set-process-filter process #'latexdiff--overwrite-filter)
    (process-put process 'diff-file diff-file)
    (process-put process 'file1 file1)
    (process-put process 'file2 file2)
    (process-put process 'source-dir (file-name-directory file2))
    (set-process-sentinel process #'latexdiff--latexdiff-sentinel)
    diff-file))

;; Git file extraction
;;;;;;;;;;;;;;;;;;;;;;

(defun latexdiff--git-extract-revision (rev file output-file)
  "Extract FILE at git revision REV and write to OUTPUT-FILE.
Uses `call-process' directly (no shell) for Windows safety.
Returns t on success, nil on failure."
  (condition-case err
      (let* ((root (vc-git-root file)))
        (unless root
          (error "Not in a git repository: %s" file))
        (let* ((relative (file-relative-name (expand-file-name file) root))
               ;; Git always wants forward slashes
               (git-path (replace-regexp-in-string "\\\\" "/" relative))
               (git-ref (format "%s:%s" rev git-path))
               (default-directory root))
          (with-temp-buffer
            (set-buffer-multibyte nil)
            (let ((coding-system-for-read 'raw-text-unix)
                  (coding-system-for-write 'raw-text-unix)
                  (exit-code (call-process
                              vc-git-program nil t nil
                              "show" git-ref)))
              (if (= exit-code 0)
                  (progn
                    (write-region (point-min) (point-max) output-file nil 'silent)
                    t)
                (message "git show %s failed (exit %d)" git-ref exit-code)
                nil)))))
    (error
     (message "Failed to extract %s at %s: %s" file rev (error-message-string err))
     nil)))

;; VC compile diff (direct method, Windows-safe)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defun latexdiff--prepare-vc-output-directory (default-dir rev1 rev2)
  "Prepare an output directory for version-controlled diffs.
DEFAULT-DIR is the starting directory.
REV1 and REV2 are the revisions being compared."
  (let ((output-dir (cond
                     (latexdiff-output-directory
                      (if (string= latexdiff-output-directory ".")
                          default-dir
                        (expand-file-name latexdiff-output-directory)))
                     (t (latexdiff--join-path
                         default-dir
                         (format "latexdiff/latexdiff-%s-%s" rev1 rev2))))))
    (unless (file-exists-p output-dir)
      (mkdir output-dir t))
    output-dir))

(defun latexdiff--run-pdflatex-pass (tex-file pass total-passes diff-dir
                                               file rev1 rev2
                                               old-file new-file)
  "Run pdflatex PASS of TOTAL-PASSES on TEX-FILE in DIFF-DIR.
FILE, REV1, REV2 are for messages.  OLD-FILE and NEW-FILE are temp
files to clean up after the final pass."
  (let* ((pdflatex (latexdiff--resolve-latex-command))
         (draft-p (< pass total-passes))
         (args (if draft-p
                   (list "-interaction=nonstopmode" "-draftmode" tex-file)
                 (list "-interaction=nonstopmode" tex-file)))
         (proc (apply #'start-process
                      (format "pdflatex-pass-%d" pass)
                      " *latexdiff-pdflatex*"
                      pdflatex args)))
    (message "[%s] pdflatex pass %d/%d%s"
             file pass total-passes (if draft-p " (draft)" ""))
    (process-put proc 'tex-file tex-file)
    (process-put proc 'pass pass)
    (process-put proc 'total-passes total-passes)
    (process-put proc 'diff-dir diff-dir)
    (process-put proc 'file file)
    (process-put proc 'rev1 rev1)
    (process-put proc 'rev2 rev2)
    (process-put proc 'old-file old-file)
    (process-put proc 'new-file new-file)
    (set-process-sentinel proc #'latexdiff--pdflatex-sentinel)))

(defun latexdiff--pdflatex-sentinel (proc _msg)
  "Sentinel for pdflatex passes.  Chains next pass or finalizes."
  (let ((pass (process-get proc 'pass))
        (total-passes (process-get proc 'total-passes))
        (tex-file (process-get proc 'tex-file))
        (diff-dir (process-get proc 'diff-dir))
        (file (process-get proc 'file))
        (rev1 (process-get proc 'rev1))
        (rev2 (process-get proc 'rev2))
        (old-file (process-get proc 'old-file))
        (new-file (process-get proc 'new-file)))
    (when (get-buffer " *latexdiff-pdflatex*")
      (kill-buffer " *latexdiff-pdflatex*"))
    (if (< pass total-passes)
        ;; Chain next pass
        (let ((default-directory diff-dir))
          (latexdiff--run-pdflatex-pass tex-file (1+ pass) total-passes
                                        diff-dir file rev1 rev2
                                        old-file new-file))
      ;; Final pass done - check result
      (let ((pdf-file (concat (file-name-sans-extension tex-file) ".pdf")))
        (latexdiff--cleanup-files old-file new-file)
        (if (not (latexdiff--check-if-file-produced pdf-file))
            (progn
              (latexdiff--show-error-buffer (get-buffer " *latexdiff*"))
              (message "[%s] PDF not produced. Check *latexdiff-log* buffer." file))
          (when latexdiff-auto-display
            (message "[%s] Displaying PDF diff between %s and %s" file rev1 rev2)
            (latexdiff--display-pdf pdf-file)))
        (when (get-buffer " *latexdiff*")
          (kill-buffer " *latexdiff*"))
        (setq latexdiff-runningp nil)))))

(defun latexdiff--direct-vc-sentinel (proc _msg)
  "Sentinel for the latexdiff process in direct VC mode.
Writes .tex output, post-processes, then starts pdflatex chain."
  (let* ((diff-dir (process-get proc 'diff-dir))
         (file (process-get proc 'file))
         (rev1 (process-get proc 'rev1))
         (rev2 (process-get proc 'rev2))
         (old-file (process-get proc 'old-file))
         (new-file (process-get proc 'new-file))
         (source-dir (process-get proc 'source-dir))
         (tex-file (latexdiff--join-path diff-dir (format "%s.tex" file)))
         (exit-code (process-exit-status proc)))
    (if (/= exit-code 0)
        (progn
          (latexdiff--show-error-buffer (process-buffer proc))
          (latexdiff--cleanup-files old-file new-file)
          (message "[%s] latexdiff failed (exit %d). Check *latexdiff-log*." file exit-code)
          (setq latexdiff-runningp nil))
      ;; Write latexdiff output to .tex file
      (when (buffer-live-p (process-buffer proc))
        (with-current-buffer (process-buffer proc)
          (write-region (point-min) (point-max) tex-file nil 'silent)))

      ;; Post-process (inject \graphicspath back to source dir)
      (latexdiff--post-process-tex-file tex-file source-dir)

      ;; Start pdflatex chain
      (let ((default-directory diff-dir)
            (total-passes (+ 2 latexdiff-latex-extra-passes)))
        (latexdiff--run-pdflatex-pass
         (format "%s.tex" file) 1 total-passes
         diff-dir file rev1 rev2
         old-file new-file)))))

(defun latexdiff--direct-vc-compile-diff (rev1 rev2)
  "Compile diff between REV1 and REV2 using direct git extraction.
Bypasses latexdiff-vc script entirely for Windows compatibility."
  (let* ((buffer-file (buffer-file-name))
         (file (file-name-base buffer-file))
         (diff-dir (latexdiff--prepare-vc-output-directory
                    default-directory rev1 rev2))
         (old-file (latexdiff--join-path diff-dir
                                         (format "%s-old-%s.tex" file rev1)))
         (new-file (latexdiff--join-path diff-dir
                                         (format "%s-new-%s.tex" file rev2)))
         (latexdiff-options (if latexdiff-flatten
                                (append latexdiff-args '("--flatten"))
                              latexdiff-args))
         (cmd (latexdiff--resolve-command)))

    ;; Extract or copy old revision
    (if (string= rev1 "current")
        (copy-file buffer-file old-file t)
      (unless (latexdiff--git-extract-revision rev1 buffer-file old-file)
        (error "Failed to extract revision %s" rev1)))

    ;; Extract or copy new revision
    (if (string= rev2 "current")
        (copy-file buffer-file new-file t)
      (unless (latexdiff--git-extract-revision rev2 buffer-file new-file)
        (latexdiff--cleanup-files old-file)
        (error "Failed to extract revision %s" rev2)))

    (setq latexdiff-runningp t)
    (message "[%s] Generating latex diff between %s and %s" file rev1 rev2)

    ;; Run latexdiff asynchronously
    (let ((process (apply #'start-process "latexdiff" " *latexdiff*"
                          (append cmd latexdiff-options
                                  (list old-file new-file)))))
      (set-process-filter process #'latexdiff--overwrite-filter)
      (process-put process 'diff-dir diff-dir)
      (process-put process 'file file)
      (process-put process 'rev1 rev1)
      (process-put process 'rev2 rev2)
      (process-put process 'old-file old-file)
      (process-put process 'new-file new-file)
      (process-put process 'source-dir (file-name-directory buffer-file))
      (set-process-sentinel process #'latexdiff--direct-vc-sentinel))
    diff-dir))

;; VC compile diff (Unix script method)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defun latexdiff--vc-latexdiff-sentinel (proc _msg)
  "Sentinel for latexdiff-vc script executions.
PROC is the process to watch."
  (let ((diff-dir (process-get proc 'diff-dir))
        (file (process-get proc 'file))
        (REV1 (process-get proc 'rev1))
        (REV2 (process-get proc 'rev2))
        (source-dir (process-get proc 'source-dir)))
    ;; Remove additional files created by latexdiff-vc
    (let ((file-to-del
           (directory-files default-directory t
                            (format "%s-\\(old\\|new\\)tmp-[0-9]+.tex" file))))
      (seq-do 'delete-file file-to-del))

    ;; Post-process the generated tex file
    (latexdiff--post-process-tex-file
     (latexdiff--join-path diff-dir (format "%s.tex" file))
     source-dir)

    ;; Check if PDF file has been produced
    (if (not (latexdiff--check-if-file-produced
              (latexdiff--join-path diff-dir (format "%s.pdf" file))))
        (progn
          (latexdiff--show-error-buffer (get-buffer " *latexdiff*"))
          (message "[%s] PDF file has not been produced, check `%s' buffer for more information"
                   file "*latexdiff-log*"))
      (when latexdiff-auto-display
        (message "[%s] Displaying PDF diff between %s and %s" file REV1 REV2)
        (latexdiff--display-pdf
         (latexdiff--join-path diff-dir (format "%s.pdf" file)))))
    (when (get-buffer " *latexdiff*")
      (kill-buffer " *latexdiff*"))
    (setq latexdiff-runningp nil)))

(defun latexdiff--vc-compile-diff-via-script (rev1 rev2)
  "Use the latexdiff-vc script to compile diff between REV1 and REV2.
This works on Unix where latexdiff-vc's internal tar piping is available."
  (let* ((buffer-file (buffer-file-name))
         (file (file-name-base buffer-file))
         (diff-dir (latexdiff--prepare-vc-output-directory
                    default-directory rev1 rev2))
         (latexdiff-vc-options (if latexdiff-flatten
                                   (append latexdiff-vc-args '("--flatten"))
                                 latexdiff-vc-args))
         (cmd (latexdiff--resolve-vc-command))
         (process nil))
    (setq latexdiff-runningp t)
    (message "[%s] Generating latex diff between %s and %s (via script)" file rev1 rev2)
    (setq process (apply #'start-process "latexdiff" " *latexdiff*"
                         (append cmd
                                 (list "--pdf" "--force" "--dir" "--git")
                                 latexdiff-vc-options
                                 (list "-r" rev1 "-r" rev2 (concat file ".tex")))))
    (set-process-filter process #'latexdiff--overwrite-filter)
    (process-put process 'diff-dir diff-dir)
    (process-put process 'file file)
    (process-put process 'rev1 rev1)
    (process-put process 'rev2 rev2)
    (process-put process 'source-dir (file-name-directory buffer-file))
    (set-process-sentinel process #'latexdiff--vc-latexdiff-sentinel)
    diff-dir))

;; VC dispatch
;;;;;;;;;;;;;;;

(defun latexdiff--vc-compile-diff (rev1 rev2)
  "Compile diff between REV1 and REV2.
On Windows, always uses direct method.
On Unix, tries latexdiff-vc script first, falls back to direct."
  (if latexdiff--windows-p
      (latexdiff--direct-vc-compile-diff rev1 rev2)
    (condition-case nil
        (latexdiff--vc-compile-diff-via-script rev1 rev2)
      (error (latexdiff--direct-vc-compile-diff rev1 rev2)))))

(defun latexdiff--vc-compile-diff-with-current (rev)
  "Compile diff between REV and current working copy."
  (latexdiff--vc-compile-diff rev "current"))

;; Commit info functions
;;;;;;;;;;;;;;;;;;;;;;;;;

(defun latexdiff--get-commits-infos ()
  "Return a list with all commits informations."
  (let ((infos nil))
    (with-temp-buffer
      (vc-git-command t nil nil
                      "log" "--format=%h---%cr---%cn---%s---%d"
                      "--abbrev-commit" "--date=short")
      (goto-char (point-min))
      (while (re-search-forward "^.+$" nil t)
        (push (split-string (match-string 0) "---") infos)))
    infos))

(defun latexdiff--get-commits-description ()
  "Return a nice list of string descripting the current repo commits."
  (let ((descriptions ())
        (infos (latexdiff--get-commits-infos))
        (col-lengths (list (cons 'l1 0) (cons 'l2 0) (cons 'l3 0) (cons 'l4 0))))
    ;; Get col-lengths
    (dolist (tmp-desc infos)
      (let ((desc-copy (copy-sequence tmp-desc)))
        (pop desc-copy)
        (when (> (length (nth 0 desc-copy)) (cdr (assoc 'l1 col-lengths)))
          (setf (cdr (assoc 'l1 col-lengths)) (length (nth 0 desc-copy))))
        (when (> (length (nth 1 desc-copy)) (cdr (assoc 'l2 col-lengths)))
          (setf (cdr (assoc 'l2 col-lengths)) (length (nth 1 desc-copy))))
        (when (> (length (nth 2 desc-copy)) (cdr (assoc 'l3 col-lengths)))
          (setf (cdr (assoc 'l3 col-lengths)) (length (nth 2 desc-copy))))
        (when (> (length (nth 3 desc-copy)) (cdr (assoc 'l4 col-lengths)))
          (setf (cdr (assoc 'l4 col-lengths)) (length (nth 3 desc-copy))))))
    ;; Get infos
    (dolist (tmp-desc infos)
      (let ((desc-copy (copy-sequence tmp-desc)))
        (pop desc-copy)
        (push (mapconcat (lambda (obj) obj)
                         (list
                          (propertize (format
                                       (format "%%-%ds "
                                               (cdr (assoc 'l2 col-lengths)))
                                       (nth 1 desc-copy))
                                      'face 'latexdiff-author-face)
                          (propertize (format
                                       (format "%%-%ds "
                                               (cdr (assoc 'l1 col-lengths)))
                                       (nth 0 desc-copy))
                                      'face 'latexdiff-date-face)
                          (propertize (format "%s"
                                              (nth 3 desc-copy))
                                      'face 'latexdiff-ref-labels-face)
                          (propertize (format "%s"
                                              (nth 2 desc-copy))
                                      'face 'latexdiff-message-face))
                         " ")
              descriptions)))
    descriptions))

(defun latexdiff--get-commits-hashes ()
  "Return the list of commits hashes."
  (let ((hashes ())
        (infos (latexdiff--get-commits-infos)))
    (dolist (desc infos)
      (push (pop desc) hashes))
    hashes))

(defun latexdiff--get-commit-hash-alist ()
  "Return a list of alist (DESCRIPTION . HASH) for each commit.
Newest commits first (matching git log order)."
  (let ((descr (latexdiff--get-commits-description))
        (hash (latexdiff--get-commits-hashes))
        (list ()))
    (while (not (equal (length descr) 0))
      (setq list (cons (cons (pop descr) (pop hash)) list)))
    (reverse list)))

(defun latexdiff--completing-read-commit (prompt commits)
  "Read a commit from COMMITS alist using PROMPT.
Preserves chronological order by suppressing completion sorting."
  (let* ((candidates (mapcar #'car commits))
         (table (lambda (string pred action)
                  (if (eq action 'metadata)
                      `(metadata (display-sort-function . ,#'identity)
                                 (cycle-sort-function . ,#'identity))
                    (complete-with-action action candidates string pred))))
         (choice (completing-read prompt table nil t)))
    (cdr (assoc choice commits))))

;; User customization for preamble helper
(defun latexdiff-add-graphics-path (path)
  "Add a graphics path to the latexdiff-additional-preamble.
PATH should be a directory path relative to the main tex file."
  (interactive "DGraphics path: ")
  (let ((graphics-cmd (format "\\graphicspath{{%s/}}\n" path)))
    (if (string= latexdiff-additional-preamble "")
        (setq latexdiff-additional-preamble graphics-cmd)
      (setq latexdiff-additional-preamble
            (concat latexdiff-additional-preamble graphics-cmd)))))

;; User functions
;;;;;;;;;;;;;;;;;;

;;;###autoload
(defun latexdiff ()
  "Ask for two tex files and make the difference between them."
  (interactive)
  (let ((file1 (expand-file-name (read-file-name "Base file: "
                                                 nil nil t nil)))
        (file2 (expand-file-name (read-file-name "Revised file: "
                                                 nil nil t nil))))
    (latexdiff--compile-diff file1 file2)))

;;;###autoload
(defun latexdiff-vc ()
  "Compile the pdf difference between commit and current version."
  (interactive)
  (let* ((commits (latexdiff--get-commit-hash-alist))
         (commit-hash (latexdiff--completing-read-commit
                       "Choose a commit: " commits)))
    (latexdiff--vc-compile-diff-with-current commit-hash)))

;;;###autoload
(defun latexdiff-vc-range ()
  "Compile the pdf difference between two choosen commits."
  (interactive)
  (let* ((commits (latexdiff--get-commit-hash-alist))
         (commit1-hash (latexdiff--completing-read-commit
                        "Base commit: " commits))
         (commit2-hash (latexdiff--completing-read-commit
                        "Revised commit: " commits)))
    (latexdiff--vc-compile-diff commit1-hash commit2-hash)))


(provide 'latexdiff)
;;; latexdiff.el ends here
