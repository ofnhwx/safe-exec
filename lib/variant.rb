# frozen_string_literal: true

require "optparse"
require_relative "definitions"

module SafeExec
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
end
