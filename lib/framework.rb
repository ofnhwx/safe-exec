# frozen_string_literal: true

require "optparse"
require_relative "help"

module SafeExec
  module Matcher
    def self.normalize(v)
      case v
      when Proc   then v
      when Regexp then ->(x) { v.match?(x) }
      when Array  then ->(x) { v.include?(x) }
      when nil    then ->(_) { true }
      else             ->(x) { v.to_s == x }
      end
    end
  end

  class OptionDef
    attr_reader :flags, :required, :repeat, :matcher, :raw_value, :description

    def initialize(*flags, required: false, repeat: false, value: nil, description: nil)
      @flags = flags
      @required = required
      @repeat = repeat
      @raw_value = value
      @matcher = Matcher.normalize(value)
      @description = description
    end

    def takes_arg?
      flags.last.match?(/\s[A-Z]+\z/)
    end
  end

  class PositionalDef
    attr_reader :required, :repeat, :matcher, :raw_value, :description

    def initialize(required: false, repeat: false, value: nil, description: nil)
      @required = required
      @repeat = repeat
      @raw_value = value
      @matcher = Matcher.normalize(value)
      @description = description
    end
  end

  class StdinDef
    attr_reader :required, :description

    def initialize(required: false, description: nil)
      @required = required
      @description = description
    end
  end

  class Variant
    attr_reader :label, :description, :option_defs, :positional_defs, :subcommand_tokens, :stdin_def

    def initialize(label, description: nil, &block)
      @label = label
      @description = description
      @option_defs = []
      @positional_defs = []
      @subcommand_tokens = []
      @stdin_def = nil
      @passthrough = false
      instance_eval(&block)

      if @passthrough && (@option_defs.any? || @positional_defs.any? || @stdin_def)
        raise ArgumentError, "variant #{label.inspect}: passthrough cannot be combined with allow, positional or stdin"
      end
    end

    def passthrough
      @passthrough = true
    end

    def passthrough?
      @passthrough
    end

    def stdin(required: false, description: nil)
      @stdin_def = StdinDef.new(required:, description:)
    end

    def stdin_required?
      @stdin_def&.required == true
    end

    def subcommand(*tokens)
      @subcommand_tokens.concat(tokens)
    end

    def allow(*flags, required: false, repeat: false, value: nil, description: nil)
      @option_defs << OptionDef.new(*flags, required:, repeat:, value:, description:)
    end

    def positional(required: false, repeat: false, value: nil, description: nil)
      @positional_defs << PositionalDef.new(required:, repeat:, value:, description:)
    end

    def subcommand_matched?(args)
      return true if @subcommand_tokens.empty?
      return false if args.length < @subcommand_tokens.length
      @subcommand_tokens.each_with_index.all? { |t, i| args[i] == t }
    end

    def match?(args)
      return false unless subcommand_matched?(args)
      return true if @passthrough

      data_args = args[@subcommand_tokens.length..]
      options_and_positionals_valid?(data_args)
    end

    private

    def options_and_positionals_valid?(args)
      seen = []
      valid = true
      parser = OptionParser.new
      parser.require_exact = true # 省略形(--pagi 等)を許可すると、実コマンド側で別オプションに解決される余地があるため禁止

      # OptionParser は定義していない -h、--help、--version も受け付けて exit 0 し、検証を抜けてしまうため、未定義のオプションとして拒否する
      %w[-h --help --version].each do |flag|
        parser.on(flag) { raise OptionParser::InvalidOption }
      end

      @option_defs.each do |opt|
        if opt.takes_arg?
          parser.on(*opt.flags) do |v|
            valid = false if !opt.repeat && seen.include?(opt)
            valid = false unless opt.matcher.call(v)
            seen << opt
          end
        else
          parser.on(*opt.flags) do
            valid = false if !opt.repeat && seen.include?(opt)
            seen << opt
          end
        end
      end

      rest = parser.parse(args.dup)
      return false unless valid
      return false if @option_defs.any? { |opt| opt.required && !seen.include?(opt) }

      positionals_match?(rest)
    rescue OptionParser::ParseError
      false
    end

    def positionals_match?(args)
      idx = 0

      @positional_defs.each do |pos|
        if pos.repeat
          remaining = args[idx..] || []
          return false if pos.required && remaining.empty?
          return false unless remaining.all? { |v| pos.matcher.call(v) }
          idx = args.length
        else
          val = args[idx]
          return false if pos.required && val.nil?
          if val
            return false unless pos.matcher.call(val)
            idx += 1
          end
        end
      end

      idx >= args.length
    end
  end

  class Command
    attr_accessor :base_command
    attr_reader :variants

    def initialize(*base_command, &block)
      @base_command = base_command
      @variants = []
      instance_eval(&block)
    end

    def variant(label, description: nil, &block)
      @variants << Variant.new(label, description:, &block)
    end

    def execute(args, dry_run: false, shim: false)
      variants = shim ? @variants : @variants.reject(&:passthrough?)
      matched = variants.find { |v| v.match?(args) }
      subcommand_matched = matched || variants.find { |v| v.subcommand_matched?(args) }
      command_line = [*@base_command, *args]

      stdin_error =
        if matched&.stdin_required? && SafeExec.no_input?($stdin)
          "stdin is required"
        elsif matched && !matched.passthrough? && !matched.stdin_def && !SafeExec.no_input?($stdin)
          "stdin is not allowed"
        end
      if stdin_error
        if !dry_run
          SafeExec.run_hooks(command_line, nil)
        end
        warn "safe-exec: DENY — #{stdin_error} for variant #{matched.label.inspect}"
        SafeExec::Help.show_variant(matched, io: $stderr)
        exit 1
      end

      if dry_run
        if matched
          puts "safe-exec: ALLOW — variant #{matched.label.inspect} matched"
          puts "safe-exec: would execute: #{command_line.join(' ')}"
          exit 0
        elsif subcommand_matched
          warn "safe-exec: DENY — options invalid for variant #{subcommand_matched.label.inspect}"
          SafeExec::Help.show_variant(subcommand_matched, io: $stderr)
          exit 1
        else
          warn "safe-exec: DENY — no matching variant for: #{command_line.join(' ')}"
          warn "  run `safe-exec --help #{@base_command.join(' ')}` to see available variants"
          exit 1
        end
      end

      if matched
        SafeExec.run_hooks(command_line, matched.label)
        exec(*command_line)
      end

      SafeExec.run_hooks(command_line, nil)

      if subcommand_matched
        warn "safe-exec: DENY — options invalid for variant #{subcommand_matched.label.inspect}"
        SafeExec::Help.show_variant(subcommand_matched, io: $stderr)
      else
        warn "safe-exec: DENY — no matching variant for: #{command_line.join(' ')}"
        warn "  run `safe-exec --help #{@base_command.join(' ')}` to see available variants"
      end
      exit 1
    end
  end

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
