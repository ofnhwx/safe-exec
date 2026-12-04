# frozen_string_literal: true

require_relative "command"

module SafeExec
  class << self
    attr_accessor :current_command

    def commands_dirs(dir)
      # 手元で足したカスタムの定義を、同じ名前のビルトインより先に使う
      [File.join(dir, "custom"), File.join(dir, "commands")]
    end

    def resolve_command(commands_dirs, args)
      tokens = args.dup
      prefix = []
      best = nil

      while tokens.first && !tokens.first.start_with?("-") && !tokens.first.start_with?("/")
        prefix << tokens.shift
        candidate = commands_dirs
          .map { |commands_dir| File.join(commands_dir, "#{prefix.join('_')}.rb") }
          .find { |file| File.exist?(file) }
        best = { file: candidate, args: tokens.dup, prefix: prefix.dup } if candidate
      end

      best
    end

    def no_input?(io)
      return true if io.tty?

      stat = io.stat
      stat.chardev? && stat.rdev == File.stat(File::NULL).rdev
    end

    def load_command(file, base_command = nil)
      self.current_command = nil
      load file
      return nil unless current_command

      current_command.base_command = base_command || File.basename(file, ".rb").split("_")
      current_command
    end

    def on_command(&block)
      hooks << block
    end

    def hooks
      @hooks ||= []
    end

    def run_hooks(command_line, variant_label)
      hooks.each do |hook|
        hook.call(command_line, variant_label)
      rescue => e
        warn "safe-exec: hook error: #{e.message}"
      end
    end
  end
end

def command(&block)
  SafeExec.current_command = SafeExec::Command.new(&block)
end
