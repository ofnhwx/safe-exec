# frozen_string_literal: true

command "fd" do
  variant "search" do
    positional required: true, repeat: true, value: /\A[^-]/,
               description: "pattern, then optional target paths (no leading dash)"

    # search options
    allow "-H", "--hidden"
    allow "-I", "--no-ignore"
    allow "--no-ignore-vcs"
    allow "--no-require-git"
    allow "--no-ignore-parent"
    allow "-u", "--unrestricted"
    allow "-s", "--case-sensitive"
    allow "-i", "--ignore-case"
    allow "-g", "--glob"
    allow "--regex"
    allow "-F", "--fixed-strings"
    allow "--and PATTERN", repeat: true
    allow "-a", "--absolute-path"
    allow "-l", "--list-details"
    allow "-L", "--follow"
    allow "-p", "--full-path"
    allow "-0", "--print0"
    allow "-d", "--max-depth DEPTH"
    allow "--min-depth DEPTH"
    allow "--exact-depth DEPTH"
    allow "-E", "--exclude PATTERN", repeat: true
    allow "--prune"
    allow "-t", "--type TYPE", repeat: true
    allow "-e", "--extension EXT", repeat: true
    allow "-S", "--size SIZE"
    allow "--changed-within DATE"
    allow "--changed-before DATE"
    allow "-o", "--owner OWNER"
    allow "--format FMT"
    allow "--ignore-file PATH"
    allow "-c", "--color WHEN"
    allow "--hyperlink"
    allow "--ignore-contain NAME"
    allow "-j", "--threads NUM"
    allow "--max-results COUNT"
    allow "-1"
    allow "-q", "--quiet"
    allow "--show-errors"
    allow "-C", "--base-directory PATH"
    allow "--path-separator SEP"
    allow "--search-path PATH", repeat: true
    allow "--strip-cwd-prefix"
    allow "--one-file-system"

    # explicitly excluded: -x/--exec, -X/--exec-batch, --batch-size
  end
end
