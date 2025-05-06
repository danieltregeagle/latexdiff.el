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

(defcustom latexdiff-flatten t
  "Whether to use the --flatten option for latexdiff.
This is especially important if you have dependencies in subfolders
or use \\subfile, \\include, or similar commands."
  :type 'boolean
  :group 'latexdiff)

(defcustom latexdiff-use-import-package nil
  "Whether to add import package in the generated diff.
The import package helps with relative file paths in LaTeX.
This inserts '\\usepackage{import}' at the start of the diff file.
Only useful when not using --flatten."
  :type 'boolean
  :group 'latexdiff)

(defcustom latexdiff-use-direct-git-checkout (eq system-type 'windows-nt)
  "Whether to extract old revisions directly instead of using git archive.
This avoids issues with tar on Windows.
Default is t on Windows systems, nil otherwise."
  :type 'boolean
  :group 'latexdiff)

(defcustom latexdiff-additional-preamble ""
  "Additional LaTeX code to add to the preamble of the diff file.
Can be used to add \\graphicspath or other commands to help with dependencies."
  :type 'string
  :group 'latexdiff)

(defun latexdiff--find-executable (executable-name)
  "Find path for EXECUTABLE-NAME, trying multiple common locations."
  (cond
   ;; Try PATH first
   ((executable-find executable-name))

   ;; Common MiKTeX installation paths on Windows
   ((and (eq system-type 'windows-nt)
         (let ((miktex-paths
                (list
                 ;; Standard Program Files location
                 (expand-file-name (concat (getenv "PROGRAMFILES")
                                          "\\MiKTeX\\miktex\\bin\\x64\\"
                                          executable-name))
                 ;; User AppData location
                 (expand-file-name (concat (getenv "LOCALAPPDATA")
                                          "\\Programs\\MiKTeX\\miktex\\bin\\x64\\"
                                          executable-name)))))
           (seq-find #'file-executable-p miktex-paths))))

   ;; Default fallback
   (t executable-name)))

(defcustom latexdiff-command
  (latexdiff--find-executable
   (if (eq system-type 'windows-nt)
       "latexdiff.exe"
     "latexdiff"))
  "Full path to the \\=`latexdiff\\=` executable.
On Windows, include the \\=`.exe\\=` extension."
  :type 'string
  :group 'latexdiff)

(defcustom latexdiff-vc-command
  (latexdiff--find-executable
   (if (eq system-type 'windows-nt)
       "latexdiff-vc.exe"
     "latexdiff-vc"))
  "Full path to the \\=`latexdiff-vc\\=` executable.
On Windows, include the \\=`.exe\\=` extension."
  :type 'string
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

(defun latexdiff--check-if-installed ()
  "Check if latexdiff is installed."
  (unless (if (file-name-directory latexdiff-command)
              (file-executable-p latexdiff-command)
            (executable-find latexdiff-command))
    (error "\\=`latexdiff\\=` is not installed, please install it"))
  (unless (if (file-name-directory latexdiff-vc-command)
              (file-executable-p latexdiff-vc-command)
            (executable-find latexdiff-vc-command))
    (error "\\=`latexdiff-vc\\=` is not installed, please install it")))

(defun latexdiff--check-if-file-produced (diff-file)
  "Check if DIFF-FILE has been produced."
  (and (file-exists-p diff-file)
       (not (eq (nth 7 (file-attributes diff-file)) 0))))

(defun latexdiff--display-pdf (filename)
  "Display the pdf FILENAME according to `latexdiff-pdf-viewer'."
  (if (string= latexdiff-pdf-viewer "Emacs")
      (find-file filename)
    (start-process "latexdiff-pdf-viewer" nil latexdiff-pdf-viewer filename)))

(defun latexdiff--post-process-tex-file (tex-file)
  "Apply post-processing to TEX-FILE to fix dependency issues."
  (when (file-exists-p tex-file)
    (with-temp-buffer
      (insert-file-contents tex-file)
      ;; Add import package if requested
      (when latexdiff-use-import-package
        (goto-char (point-min))
        (when (re-search-forward "\\\\documentclass" nil t)
          (forward-line 1)
          (insert "\\usepackage{import}\n")))

      ;; Add any custom preamble if provided
      (when (and latexdiff-additional-preamble
                 (not (string= latexdiff-additional-preamble "")))
        (goto-char (point-min))
        (when (re-search-forward "\\\\begin{document}" nil t)
          (beginning-of-line)
          (insert latexdiff-additional-preamble "\n")))

      ;; Write the modified file
      (write-region (point-min) (point-max) tex-file))))

(defun latexdiff--latexdiff-sentinel (proc _msg)
  "Sentinel for latexdiff executions.

PROC is the process to watch and _MSG the message to
display when the process ends"
  (let* ((diff-file (process-get proc 'diff-file))
         (file1 (process-get proc 'file1))
         (file2 (process-get proc 'file2))
         (filename1 (file-name-base file1))
         (filename2 (file-name-base file2)))
    (when (get-buffer " *latexdiff*")
      (with-current-buffer " *latexdiff*"
        (write-region (point-min) (point-max) (concat diff-file ".tex")))
      (kill-buffer " *latexdiff*"))

    ;; Apply post-processing to the generated tex file
    (latexdiff--post-process-tex-file (concat diff-file ".tex"))

    ;; Display the TeX file if asked
    (when latexdiff-auto-display
      (message "[%s] Displaying TeX diff with %s" filename1 filename2)
      (find-file (concat diff-file ".tex"))))
  (setq latexdiff-runningp nil))

(defun latexdiff--path-join (&rest parts)
  "Join path PARTS with appropriate directory separator for the current system."
  (let ((separator (if (eq system-type 'windows-nt) "\\" "/")))
    (mapconcat #'identity
               (seq-filter (lambda (x) (not (or (null x) (string= x ""))))
                          parts)
               separator)))

(defun latexdiff--prepare-output-directory (file1 &optional dir)
  "Prepare the output directory for diff files based on FILE1.
If DIR is provided, use that instead of the default behavior.
If `latexdiff-output-directory' is set, use that instead.
Returns the full path to the output directory."
  (let* ((output-dir (cond
                      ;; If explicit dir is provided, use it
                      (dir (expand-file-name dir))
                      ;; If custom output directory is set, use it
                      (latexdiff-output-directory
                       (if (string= latexdiff-output-directory ".")
                           (file-name-directory (expand-file-name file1))
                         (expand-file-name latexdiff-output-directory)))
                      ;; Default: make a subdirectory relative to file1
                      (t (latexdiff--path-join (file-name-directory (expand-file-name file1))
                                              "latexdiff-output")))))
    ;; Create the directory if it doesn't exist
    (unless (file-exists-p output-dir)
      (mkdir output-dir t))
    output-dir))

(defun latexdiff--compile-diff (file1 file2 &optional dir)
  "Use latexdiff to compile the diff between FILE1 and FILE2.

DIR is the path where the diff should be generated, default to the directory
of FILE1 if nil.

Just generate a tex file, you still have to compile it to get a pdf diff."
  (let* ((file1 (expand-file-name file1))
         (file2 (expand-file-name file2))
         (filename1 (file-name-base file1))
         (filename2 (file-name-base file2))
         (diff-dir (latexdiff--prepare-output-directory file1 dir))
         (diff-file (latexdiff--path-join diff-dir
                                         (format "%s-%s-diff"
                                                filename1
                                                filename2)))
         (default-directory diff-dir)
         (latexdiff-options (if latexdiff-flatten
                               (append latexdiff-args '("--flatten"))
                             latexdiff-args))
         (process nil))
    (latexdiff--check-if-installed)
    (setq latexdiff-runningp t)
    (message "[%s] Generating latex diff with %s" filename1 filename2)
    (message "Using options: %s" latexdiff-options)
    (setq process (apply #'start-process "latexdiff" " *latexdiff*"
                         latexdiff-command (append latexdiff-options (list file1 file2))))
    (process-put process 'diff-file diff-file)
    (process-put process 'file1 file1)
    (process-put process 'file2 file2)
    (process-send-string process "X\n")
    (set-process-sentinel process 'latexdiff--latexdiff-sentinel)
    diff-file))

(defun latexdiff--vc-latexdiff-sentinel (proc _msg)
  "Sentinel for latexdiff executions.

PROC is the process to watch and _MSG the message to
display when the process ends."
  (let ((diff-dir (process-get proc 'diff-dir))
        (file (process-get proc 'file))
        (REV1 (process-get proc 'rev1))
        (REV2 (process-get proc 'rev2)))
    ;; Remove additional files created by latexdiff-vc
    (let ((file-to-del
           (directory-files default-directory t
                            (format "%s-\\(old\\|new\\)tmp-[0-9]+.tex" file))))
      (seq-do 'delete-file file-to-del))

    ;; Post-process the generated tex file
    (latexdiff--post-process-tex-file (latexdiff--path-join diff-dir (format "%s.tex" file)))

    ;; Check if PDF file has been produced
    (if (not (latexdiff--check-if-file-produced
              (latexdiff--path-join diff-dir (format "%s.pdf" file))))
        (progn
          (with-current-buffer (get-buffer-create "*latexdiff-log*")
            (erase-buffer)
            (when (get-buffer " *latexdiff*")
              (insert-buffer-substring " *latexdiff*")))
          (message "[%s] PDF file has not been produced, check `%s' buffer for more information"
                   file "*latexdiff-log*"))
      (when latexdiff-auto-display
        (message "[%s] Displaying PDF diff between %s and %s" file REV1 REV2)
        (latexdiff--display-pdf
         (latexdiff--path-join diff-dir (format "%s.pdf" file)))))
    (when (get-buffer " *latexdiff*")
      (kill-buffer " *latexdiff*"))
    (setq latexdiff-runningp nil)))

(defun latexdiff--prepare-vc-output-directory (default-dir rev1 rev2)
  "Prepare an output directory for version-controlled diffs.
DEFAULT-DIR is the starting directory.
REV1 and REV2 are the revisions being compared."
  (let ((output-dir (cond
                     ;; If custom output directory is set, use it
                     (latexdiff-output-directory
                      (if (string= latexdiff-output-directory ".")
                          default-dir
                        (expand-file-name latexdiff-output-directory)))
                     ;; Default: make a subdirectory with revision info
                     (t (latexdiff--path-join default-dir
                                              (format "latexdiff-%s-%s" rev1 rev2))))))
    ;; Create the directory if it doesn't exist
    (unless (file-exists-p output-dir)
      (mkdir output-dir t))
    output-dir))

(defun latexdiff--git-extract-old-revision (rev file output-file)
  "Extract content of FILE at REV from git repository and save to OUTPUT-FILE.
Return t if successful, nil otherwise."
  (let* ((absolute-file (expand-file-name file))
         (relative-path (file-relative-name absolute-file (vc-git-root absolute-file)))
         ;; Try different file extensions if needed
         (possible-paths (list
                          relative-path
                          ;; Try with .tex extension if original is not .tex
                          (unless (string-match-p "\\.tex$" relative-path)
                            (concat (file-name-sans-extension relative-path) ".tex"))
                          ;; Try without extension if it has one
                          (file-name-sans-extension relative-path)))
         (success nil))

    ;; Try all possible paths
    (dolist (path (delq nil possible-paths))
      (unless success
        (let ((git-command (format "git show %s:\"%s\"" rev path)))
          (message "Trying to extract with: %s" git-command)
          (with-temp-buffer
            (when (= (call-process-shell-command git-command nil t) 0)
              (write-region (point-min) (point-max) output-file)
              (setq success t))))))

    ;; If none of the above worked, try a direct search in the repo
    (unless success
      (let ((file-basename (file-name-nondirectory (file-name-sans-extension file))))
        (message "Trying to locate file by searching repository...")
        (with-temp-buffer
          (when (= (call-process-shell-command
                    (format "git ls-tree -r --name-only %s | grep -i \"%s\""
                            rev file-basename) nil t) 0)
            (let ((found-path (string-trim (buffer-string))))
              (when (not (string= found-path ""))
                (message "Found possible match: %s" found-path)
                (with-temp-buffer
                  (when (= (call-process-shell-command
                            (format "git show %s:\"%s\"" rev found-path) nil t) 0)
                    (write-region (point-min) (point-max) output-file)
                    (setq success t)))))))))

    ;; Report result
    (if success
        (progn
          (message "Successfully extracted revision %s of %s" rev file)
          t)
      (message "Error: Failed to extract revision %s of %s" rev file)
      nil)))

(defun latexdiff--direct-vc-compile-diff (rev1 rev2)
  "Use direct git checkout to compile diff between REV1 and REV2.
This is a Windows-friendly alternative to latexdiff-vc."
  (let* ((buffer-file (buffer-file-name))
         (file (file-name-base buffer-file))
         (diff-dir (latexdiff--prepare-vc-output-directory default-directory rev1 rev2))
         (old-file (latexdiff--path-join diff-dir (format "%s-%s.tex" file rev1)))
         (new-file (latexdiff--path-join diff-dir (format "%s-%s.tex" file rev2)))
         (diff-file (latexdiff--path-join diff-dir (format "%s" file)))
         (latexdiff-options (if latexdiff-flatten
                               (append latexdiff-args '("--flatten"))
                             latexdiff-args))
         process)

    (message "Using direct git checkout method for Windows compatibility")

    (if (string= rev1 "current")
        ;; Handle current working copy
        (copy-file buffer-file new-file t)
      ;; Extract old revision
      (unless (latexdiff--git-extract-old-revision rev1 buffer-file old-file)
        (error "Failed to extract revision %s" rev1)))

    (if (string= rev2 "current")
        ;; Handle current working copy
        (copy-file buffer-file new-file t)
      ;; Extract new revision
      (unless (latexdiff--git-extract-old-revision rev2 buffer-file new-file)
        (error "Failed to extract revision %s" rev2)))

    (setq latexdiff-runningp t)
    (message "[%s] Generating latex diff between %s and %s" file rev1 rev2)
    (message "Using options: %s" latexdiff-options)

    ;; Run latexdiff directly instead of latexdiff-vc
    (setq process (apply #'start-process "latexdiff" " *latexdiff*"
                         latexdiff-command
                         (append latexdiff-options (list old-file new-file))))

    (process-put process 'diff-dir diff-dir)
    (process-put process 'file file)
    (process-put process 'rev1 rev1)
    (process-put process 'rev2 rev2)

    ;; Set up sentinel and write to file
    (set-process-sentinel
     process
     (lambda (proc _msg)
       (when (get-buffer " *latexdiff*")
         (with-current-buffer " *latexdiff*"
           (write-region (point-min) (point-max) (concat diff-file ".tex")))
         (kill-buffer " *latexdiff*"))

       ;; Post-process the generated tex file
       (latexdiff--post-process-tex-file (concat diff-file ".tex"))

       ;; Run pdflatex
       (let ((default-directory diff-dir))
         (message "Running pdflatex on %s.tex" file)
         (call-process "pdflatex" nil nil nil
                       "-interaction=nonstopmode"
                       (concat file ".tex"))

         ;; Check if PDF generated and show
         (if (not (latexdiff--check-if-file-produced (concat file ".pdf")))
             (message "[%s] PDF file has not been produced. Try running pdflatex manually." file)
           (when latexdiff-auto-display
             (message "[%s] Displaying PDF diff between %s and %s" file rev1 rev2)
             (latexdiff--display-pdf (concat diff-file ".pdf")))))
       (setq latexdiff-runningp nil)))

    diff-dir))

(defun latexdiff--vc-compile-diff (rev1 rev2)
  "Use latexdiff to compile a pdf file of the difference between REV1 and REV2."
  (if latexdiff-use-direct-git-checkout
      ;; Use our direct git checkout method
      (latexdiff--direct-vc-compile-diff rev1 rev2)
    ;; Use regular latexdiff-vc command
    (let* ((buffer-file (buffer-file-name))
           (file (file-name-base buffer-file))
           (diff-dir (latexdiff--prepare-vc-output-directory default-directory rev1 rev2))
           (latexdiff-vc-options (if latexdiff-flatten
                                     (append latexdiff-vc-args '("--flatten"))
                                   latexdiff-vc-args))
           (process nil))
      (latexdiff--check-if-installed)
      (setq latexdiff-runningp t)
      (message "[%s] Generating latex diff between %s and %s" file rev1 rev2)
      (message "Using options: %s" latexdiff-vc-options)
      (setq process (apply #'start-process "latexdiff" " *latexdiff*"
                           latexdiff-vc-command "--pdf" "--force" "--dir" "--git"
                           (append latexdiff-vc-options (list "-r" rev1 "-r" rev2 (concat file ".tex")))))
      (process-put process 'diff-dir diff-dir)
      (process-put process 'file file)
      (process-put process 'rev1 rev1)
      (process-put process 'rev2 rev2)
      (process-send-string process "X\n")
      (set-process-sentinel process 'latexdiff--vc-latexdiff-sentinel)
      diff-dir)))

(defun latexdiff--vc-compile-diff-with-current (rev)
  "Use latexdiff to compile a pdf file.
Compare the difference between the current state and REV."
  (latexdiff--vc-compile-diff rev "current"))

(defun latexdiff--get-commits-infos ()
  "Return a list with all commits informations."
  (let ((infos nil))
    (with-temp-buffer
      (vc-git-command t nil nil
                      "log" "--all" "--format=%h---%cr---%cn---%s---%d"
                      "--abbrev-commit" "--date=short")
      (goto-char (point-min))
      (while (re-search-forward "^.+$" nil t)
        (push (split-string (match-string 0) "---") infos)))
    infos))

(defun latexdiff--get-commits-description ()
  "Return a nice list of string descripting the current repo commits.

Used to show nice commit description during commit selection."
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
  "Return a list of alist (HASH . COMMITS-DESCRIPTION) for each commit."
  (let ((descr (latexdiff--get-commits-description))
        (hash (latexdiff--get-commits-hashes))
        (list ()))
    (while (not (equal (length descr) 0))
      (setq list (cons (cons (pop descr) (pop hash)) list)))
    (reverse list)))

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

;; User function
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
         (commit (completing-read "Choose a commit: " commits nil t))
         (commit-hash (cdr (assoc commit commits))))
    (latexdiff--vc-compile-diff-with-current commit-hash)))

;;;###autoload
(defun latexdiff-vc-range ()
  "Compile the pdf difference between two choosen commits."
  (interactive)
  (let* ((commits (latexdiff--get-commit-hash-alist))
         (commit1 (completing-read "Base commit: " commits nil t))
         (commit1-hash (cdr (assoc commit1 commits)))
         (commit2 (completing-read "Revised commit: " commits nil t))
         (commit2-hash (cdr (assoc commit2 commits))))
    (latexdiff--vc-compile-diff commit1-hash commit2-hash)))


(provide 'latexdiff)
;;; latexdiff.el ends here
