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

      cmd = SafeExec.load_command(best[:file])
      abort "safe-exec: broken definition: #{best[:file]}" unless cmd

      puts "Command: #{cmd.base_command.join(' ')}"

      cmd.variants.each do |v|
        puts
        puts "  Variant: #{v.label}"

        if v.option_defs.any?
          puts "    Options:"
          v.option_defs.each do |opt|
            parts = ["      #{opt.flags.join(', ')}"]
            parts << " (required)" if opt.required
            parts << " (repeat)" if opt.repeat
            parts << " value=#{opt.raw_value.inspect}" if opt.raw_value
            puts parts.join
          end
        end

        if v.positional_defs.any?
          puts "    Positionals:"
          v.positional_defs.each_with_index do |pos, i|
            parts = ["      [#{i + 1}]"]
            parts << " required" if pos.required
            parts << " repeat" if pos.repeat
            parts << " value=#{pos.raw_value.inspect}" if pos.raw_value
            puts parts.join
          end
        end
      end
    end
  end
end
