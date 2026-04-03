# frozen_string_literal: true

require "optparse"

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
    attr_reader :flags, :required, :repeat, :matcher

    def initialize(*flags, required: false, repeat: false, value: nil)
      @flags = flags
      @required = required
      @repeat = repeat
      @matcher = Matcher.normalize(value)
    end

    def takes_arg?
      flags.last.match?(/\s[A-Z]+\z/)
    end
  end

  class PositionalDef
    attr_reader :required, :repeat, :matcher

    def initialize(required: false, repeat: false, value: nil)
      @required = required
      @repeat = repeat
      @matcher = Matcher.normalize(value)
    end
  end

  class Variant
    attr_reader :label

    def initialize(label, &block)
      @label = label
      @option_defs = []
      @positional_defs = []
      instance_eval(&block)
    end

    def allow(*flags, required: false, repeat: false, value: nil)
      @option_defs << OptionDef.new(*flags, required:, repeat:, value:)
    end

    def positional(required: false, repeat: false, value: nil)
      @positional_defs << PositionalDef.new(required:, repeat:, value:)
    end

    def match?(args)
      failed = false
      seen = []
      parser = OptionParser.new

      @option_defs.each do |opt|
        if opt.takes_arg?
          parser.on(*opt.flags) do |v|
            failed = true if !opt.repeat && seen.include?(opt)
            failed = true unless opt.matcher.call(v)
            seen << opt
          end
        else
          parser.on(*opt.flags) do
            failed = true if !opt.repeat && seen.include?(opt)
            seen << opt
          end
        end
      end

      rest = parser.parse(args)
      return false if failed
      return false if @option_defs.any? { |opt| opt.required && !seen.include?(opt) }

      match_positionals?(rest)
    rescue OptionParser::InvalidOption, OptionParser::MissingArgument
      false
    end

    private

    def match_positionals?(rest)
      idx = 0

      @positional_defs.each do |pos|
        if pos.repeat
          remaining = rest[idx..] || []
          return false if pos.required && remaining.empty?
          return false unless remaining.all? { |v| pos.matcher.call(v) }
          idx = rest.length
        else
          val = rest[idx]
          return false if pos.required && val.nil?
          if val
            return false unless pos.matcher.call(val)
            idx += 1
          end
        end
      end

      idx >= rest.length
    end
  end

  class Command
    attr_reader :base_command

    def initialize(*base_command, &block)
      @base_command = base_command
      @variants = []
      instance_eval(&block)
    end

    def variant(label, &block)
      @variants << Variant.new(label, &block)
    end

    def execute(args)
      if @variants.any? { |v| v.match?(args) }
        exec(*@base_command, *args)
      end

      warn "safe-exec: no matching variant for: #{@base_command.join(' ')} #{args.join(' ')}"
      exit 1
    end
  end

  class << self
    attr_accessor :current_command
  end
end

def command(*base_command, &block)
  SafeExec.current_command = SafeExec::Command.new(*base_command, &block)
end
