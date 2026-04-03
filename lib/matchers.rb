# frozen_string_literal: true

module SafeExec::Matchers
  EXISTING_FILE = ->(v) { File.exist?(v) }
  EXISTING_DIR  = ->(v) { File.directory?(v) }

  WITHIN_PROJECT = ->(v) {
    File.expand_path(v).start_with?(Dir.pwd)
  }

  EXTENSION = ->(*exts) {
    ->(v) { exts.include?(File.extname(v)) }
  }

  NOT_HIDDEN = ->(v) { !File.basename(v).start_with?(".") }
end
