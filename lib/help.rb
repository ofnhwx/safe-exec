# frozen_string_literal: true

module SafeExec
  module Help
    def self.run(dir, args)
      commands_dir = File.join(dir, "commands")

      if args.empty?
        show_list(commands_dir)
      else
        show_detail(commands_dir, args)
      end
    end

    def self.show_list(commands_dir)
      puts "safe-exec — whitelist-based command execution filter"
      puts
      puts "Usage: safe-exec [--help | --dry-run] COMMAND [ARGS...]"
      puts
      puts "Available commands:"

      Dir.glob(File.join(commands_dir, "*.rb")).sort.each do |file|
        cmd = SafeExec.load_command(file)
        next unless cmd

        name = cmd.base_command.join(" ")
        count = cmd.variants.length
        puts "  %-20s (%d variant%s)" % [name, count, count == 1 ? "" : "s"]
      end
    end

    def self.show_detail(commands_dir, args)
      best = SafeExec.resolve_command(commands_dir, args)
      abort "safe-exec: unknown command: #{args.join(' ')}" unless best

      cmd = SafeExec.load_command(best[:file], best[:prefix])
      abort "safe-exec: broken definition: #{best[:file]}" unless cmd

      show_command(cmd)
    end

    def self.show_command(cmd, io: $stdout)
      io.puts "Command: #{cmd.base_command.join(' ')}"
      cmd.variants.each { |v| show_variant(v, io: io) }
    end

    def self.show_variant(variant, io: $stdout)
      io.puts
      io.puts "  Variant: #{variant.label}"

      if variant.subcommand_tokens.any?
        io.puts "    Subcommand: #{variant.subcommand_tokens.join(' ')}"
      end

      if variant.option_defs.any?
        io.puts "    Options:"
        variant.option_defs.each do |opt|
          parts = ["      #{opt.flags.join(', ')}"]
          parts << " (required)" if opt.required
          parts << " (repeat)" if opt.repeat
          parts << " value=#{opt.raw_value.inspect}" if opt.raw_value
          parts << " — #{opt.description}" if opt.description
          io.puts parts.join
        end
      end

      if variant.positional_defs.any?
        io.puts "    Positionals:"
        variant.positional_defs.each_with_index do |pos, i|
          parts = ["      [#{i + 1}]"]
          parts << " required" if pos.required
          parts << " repeat" if pos.repeat
          parts << " value=#{pos.raw_value.inspect}" if pos.raw_value
          parts << " — #{pos.description}" if pos.description
          io.puts parts.join
        end
      end
    end
  end
end
