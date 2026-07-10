# frozen_string_literal: true

module SafeExec::Matchers
  EXISTING_FILE = ->(v) { File.exist?(v) }
  EXISTING_DIR  = ->(v) { File.directory?(v) }

  WITHIN_PROJECT = ->(v) {
    base = Dir.pwd
    path = File.expand_path(v)
    begin
      path = File.realpath(path)
    rescue SystemCallError
      # 存在しないパスはシンボリックリンクを解決できないため展開結果のまま判定
    end
    path == base || path.start_with?(base + File::SEPARATOR)
  }

  EXTENSION = ->(*exts) {
    ->(v) { exts.include?(File.extname(v)) }
  }

  NOT_HIDDEN = ->(v) { !File.basename(v).start_with?(".") }
end
