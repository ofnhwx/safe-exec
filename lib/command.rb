# frozen_string_literal: true

require_relative "variant"
require_relative "help"

module SafeExec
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
end
