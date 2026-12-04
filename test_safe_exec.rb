#!/usr/bin/env ruby
# frozen_string_literal: true

require "pty"
require "stringio"
require "tmpdir"
require_relative "lib/framework"
require_relative "lib/matchers"

module Kernel
  def exec(*args)
    throw :exec_called, args
  end
end

COMMANDS_DIR = File.join(__dir__, "commands")

TEST_FIXTURES = {}

def load_test_command(command_file)
  TEST_FIXTURES[command_file] ||
    SafeExec.load_command(File.join(COMMANDS_DIR, "#{command_file}.rb"))
end

TEST_FIXTURES["sub"] = SafeExec::Command.new("sub") do
  variant "alpha" do
    subcommand "alpha"
    allow "--flag", required: true
  end

  variant "nested do", description: <<~TEXT do
    does nested things
    second line
  TEXT
    subcommand "nested", "do"
    positional required: true, value: /\A\d+\z/
    allow "--json", required: true
  end

  variant "whoami" do
    subcommand "whoami"
  end

  variant "feed" do
    subcommand "feed"
    stdin required: true, description: <<~TEXT
      JSON array
      of edits
    TEXT
  end

  variant "pipe" do
    subcommand "pipe"
    stdin
  end

  variant "pass" do
    subcommand "pass"
    passthrough
  end
end

$pass = 0
$fail = 0

def assert_allow(label, command_file, args, shim: false)
  cmd = load_test_command(command_file)

  result = catch(:exec_called) do
    cmd.execute(args, shim: shim)
    nil
  end

  if result
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — expected allow, got deny"
  end
end

def assert_deny(label, command_file, args, shim: false)
  cmd = load_test_command(command_file)

  result = catch(:exec_called) do
    begin
      cmd.execute(args, shim: shim)
    rescue SystemExit
      nil
    end
    :denied
  end

  if result == :denied
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — expected deny, got allow (#{result})"
  end
end

def assert_dry_run(label, command_file, args, expected_exit:)
  cmd = load_test_command(command_file)

  exit_code = nil
  catch(:exec_called) do
    begin
      $stdout = StringIO.new
      $stderr = StringIO.new
      cmd.execute(args, dry_run: true)
    rescue SystemExit => e
      exit_code = e.status
    ensure
      $stdout = STDOUT
      $stderr = STDERR
    end
  end

  if exit_code == expected_exit
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — expected exit #{expected_exit}, got #{exit_code}"
  end
end

def assert_hook(label, command_file, args, expected_variant:)
  SafeExec.instance_variable_set(:@hooks, [])

  hook_called = nil
  SafeExec.on_command do |command_line, variant_label|
    hook_called = { command_line: command_line, variant_label: variant_label }
  end

  cmd = load_test_command(command_file)

  catch(:exec_called) do
    begin
      cmd.execute(args)
    rescue SystemExit
      nil
    end
  end

  if hook_called && hook_called[:variant_label] == expected_variant
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    actual = hook_called ? hook_called[:variant_label].inspect : "not called"
    puts "  FAIL: #{label} — expected variant #{expected_variant.inspect}, got #{actual}"
  end
ensure
  SafeExec.instance_variable_set(:@hooks, [])
end

def assert_no_hook_in_dry_run(label, command_file, args)
  SafeExec.instance_variable_set(:@hooks, [])

  hook_called = false
  SafeExec.on_command { |_, _| hook_called = true }

  cmd = load_test_command(command_file)

  catch(:exec_called) do
    begin
      cmd.execute(args, dry_run: true)
    rescue SystemExit
      nil
    end
  end

  if !hook_called
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — hook should not be called in dry-run"
  end
ensure
  SafeExec.instance_variable_set(:@hooks, [])
end

def assert_stdin(label, command_file, args, stdin:, expected:, shim: false)
  cmd = load_test_command(command_file)

  result = catch(:exec_called) do
    begin
      $stdin = stdin
      $stderr = StringIO.new
      cmd.execute(args, shim: shim)
    rescue SystemExit
      nil
    ensure
      $stdin = STDIN
      $stderr = STDERR
    end
    :denied
  end

  if result == expected
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — expected #{expected.inspect}, got #{result.inspect}"
  end
end

def assert_shim(label, shim, args, path:, expected_substrings:)
  output = IO.popen({ "PATH" => path }, [shim, *args], err: [:child, :out], in: File::NULL, &:read)

  missing = expected_substrings.reject { |s| output.include?(s) }
  if missing.empty?
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — missing #{missing.inspect} in output:\n#{output}"
  end
end

def assert_resolve(label, args, expected_file:, dirs: [COMMANDS_DIR])
  result = SafeExec.resolve_command(dirs, args)

  actual = result&.dig(:file)&.then { |f| f.delete_prefix("#{__dir__}/") }
  if actual == expected_file
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — expected #{expected_file.inspect}, got #{actual.inspect}"
  end
end

def assert_error_message(label, command_file, args, expected_substrings:)
  cmd = load_test_command(command_file)

  captured = nil
  catch(:exec_called) do
    begin
      $stderr = StringIO.new
      cmd.execute(args)
    rescue SystemExit
      nil
    ensure
      captured = $stderr.string
      $stderr = STDERR
    end
  end

  missing = expected_substrings.reject { |s| captured.include?(s) }
  if missing.empty?
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — missing #{missing.inspect} in stderr:\n#{captured}"
  end
end

def assert_load(label, file, expect_nil:)
  cmd = SafeExec.load_command(File.join(COMMANDS_DIR, file))
  ok = expect_nil ? cmd.nil? : !cmd.nil?

  if ok
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — expected #{expect_nil ? 'nil' : 'command'}"
  end
end

def assert_variant_help(label, command_file, variant_label, expected_substrings:)
  variant = load_test_command(command_file).variants.find { |v| v.label == variant_label }
  io = StringIO.new
  SafeExec::Help.show_variant(variant, io: io)

  missing = expected_substrings.reject { |s| io.string.include?(s) }
  if missing.empty?
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — missing #{missing.inspect} in help:\n#{io.string}"
  end
end

def assert_definition_error(label, &block)
  SafeExec::Command.new("broken", &block)
  $fail += 1
  puts "  FAIL: #{label} — expected ArgumentError"
rescue ArgumentError
  $pass += 1
  puts "  PASS: #{label}"
end

puts "gh api GET:"
assert_allow "basic GET",
  "gh_api", %w[/repos/owner/repo/pulls]
assert_allow "GET with --paginate",
  "gh_api", %w[--paginate /repos/owner/repo/pulls]
assert_allow "GET with --jq",
  "gh_api", %w[--jq .title /repos/owner/repo/pulls]
assert_allow "GET with --per-page",
  "gh_api", %w[--per-page 100 /repos/owner/repo/pulls]
assert_deny "GET with field (not allowed)",
  "gh_api", %w[/repos/owner/repo/pulls state=open]

puts "\ngh api deny:"
assert_deny "DELETE",
  "gh_api", %w[-X DELETE /repos/owner/repo/pulls/1]
assert_deny "-XDELETE (combined)",
  "gh_api", %w[-XDELETE /repos/owner/repo/pulls/1]
assert_deny "-X POST",
  "gh_api", %w[-X POST /repos/owner/repo/pulls]
assert_deny "--method POST",
  "gh_api", %w[--method POST /repos/owner/repo/releases]
assert_deny "unknown flag",
  "gh_api", %w[--hostname example.com /repos/owner/repo/pulls]
assert_deny "no endpoint",
  "gh_api", %w[--paginate]

puts "\ndry-run:"
assert_dry_run "allow exits 0",
  "gh_api", %w[/repos/owner/repo/pulls], expected_exit: 0
assert_dry_run "deny exits 1",
  "gh_api", %w[-X DELETE /repos/owner/repo/pulls/1], expected_exit: 1

puts "\nhooks:"
assert_hook "allow passes variant label",
  "gh_api", %w[/repos/owner/repo/pulls], expected_variant: "GET (read-only)"
assert_hook "deny passes nil",
  "gh_api", %w[-X DELETE /repos/owner/repo/pulls/1], expected_variant: nil

puts "\nhooks not called in dry-run:"
assert_no_hook_in_dry_run "allow dry-run skips hooks",
  "gh_api", %w[/repos/owner/repo/pulls]
assert_no_hook_in_dry_run "deny dry-run skips hooks",
  "gh_api", %w[-X DELETE /repos/owner/repo/pulls/1]

puts "\nresolve_command:"
assert_resolve "gh api resolves to gh_api.rb",
  %w[gh api /repos/owner/repo], expected_file: "commands/gh_api.rb"
assert_resolve "unknown returns nil",
  %w[unknown command], expected_file: nil
assert_resolve "token with a path does not resolve to a file outside",
  %w[../commands/fd pattern], expected_file: nil
Dir.mktmpdir("custom", __dir__) do |custom_dir|
  File.write(File.join(custom_dir, "gh_api.rb"), "")
  File.write(File.join(custom_dir, "mine.rb"), "")
  custom_name = File.basename(custom_dir)
  dirs = [custom_dir, COMMANDS_DIR]

  assert_resolve "custom overrides builtin",
    %w[gh api /repos/owner/repo], expected_file: "#{custom_name}/gh_api.rb", dirs: dirs
  assert_resolve "custom-only command resolves",
    %w[mine run], expected_file: "#{custom_name}/mine.rb", dirs: dirs
  assert_resolve "falls back to builtin",
    %w[fd pattern], expected_file: "commands/fd.rb", dirs: dirs
end

puts "\nload_command:"
assert_load "loads gh_api.rb", "gh_api.rb", expect_nil: false
assert_load "loads fd.rb", "fd.rb", expect_nil: false

puts "\nsubcommand match:"
assert_allow "single-token subcommand matches",
  "sub", %w[whoami]
assert_allow "single-token subcommand with option matches",
  "sub", %w[alpha --flag]
assert_allow "multi-token subcommand with positional + option matches",
  "sub", %w[nested do 123 --json]
assert_allow "option between data positionals OK after subcommand",
  "sub", %w[nested do --json 123]

puts "\nsubcommand strict ordering:"
assert_deny "option before subcommand is rejected",
  "sub", %w[--json nested do 123]
assert_deny "option between subcommand tokens is rejected",
  "sub", %w[nested --json do 123]
assert_deny "wrong subcommand order is rejected",
  "sub", %w[do nested 123 --json]

puts "\nsubcommand vs option-invalid error path:"
assert_error_message "subcommand matches → show help for that variant only",
  "sub", %w[nested do],
  expected_substrings: ["options invalid for variant", "Variant: nested do", "Subcommand: nested do"]
assert_error_message "variant description is shown in help",
  "sub", %w[nested do],
  expected_substrings: ["Variant: nested do\n    Description:\n      does nested things\n      second line\n    Subcommand: nested do"]
assert_error_message "no subcommand match → unmatch message",
  "sub", %w[frobnicate],
  expected_substrings: ["no matching variant", "run `safe-exec --help sub`"]
assert_error_message "option-first → unmatch message",
  "sub", %w[--flag alpha],
  expected_substrings: ["no matching variant", "run `safe-exec --help sub`"]

puts "\nstdin:"
pipe_reader, pipe_writer = IO.pipe
pipe_writer.close
dev_null = File.open(File::NULL)
dev_zero = File.open("/dev/zero")
regular_file = File.open(__FILE__)
pty_master, pty_slave = PTY.open

assert_stdin "required: pipe is allowed",
  "sub", %w[feed], stdin: pipe_reader, expected: ["sub", "feed"]
assert_stdin "required: file is allowed",
  "sub", %w[feed], stdin: regular_file, expected: ["sub", "feed"]
assert_stdin "required: /dev/null is denied",
  "sub", %w[feed], stdin: dev_null, expected: :denied
assert_stdin "required: terminal is denied",
  "sub", %w[feed], stdin: pty_slave, expected: :denied
assert_stdin "optional: pipe is allowed",
  "sub", %w[pipe], stdin: pipe_reader, expected: ["sub", "pipe"]
assert_stdin "optional: /dev/null is allowed",
  "sub", %w[pipe], stdin: dev_null, expected: ["sub", "pipe"]
assert_stdin "undefined: /dev/null is allowed",
  "sub", %w[whoami], stdin: dev_null, expected: ["sub", "whoami"]
assert_stdin "undefined: terminal is allowed",
  "sub", %w[whoami], stdin: pty_slave, expected: ["sub", "whoami"]
assert_stdin "undefined: pipe is denied",
  "sub", %w[whoami], stdin: pipe_reader, expected: :denied
assert_stdin "undefined: file is denied",
  "sub", %w[whoami], stdin: regular_file, expected: :denied
assert_stdin "undefined: other character device is denied",
  "sub", %w[whoami], stdin: dev_zero, expected: :denied

[pipe_reader, dev_null, dev_zero, regular_file, pty_master, pty_slave].each(&:close)
assert_error_message "stdin is shown in help",
  "sub", %w[feed extra],
  expected_substrings: ["    Stdin: required\n      JSON array\n      of edits\n"]

puts "\npassthrough:"
assert_allow "shim: any arguments are allowed",
  "sub", %w[pass --anything value], shim: true
assert_deny "direct: passthrough is ignored",
  "sub", %w[pass --anything value]
passthrough_reader, passthrough_writer = IO.pipe
passthrough_writer.close
assert_stdin "shim: stdin is not checked",
  "sub", %w[pass], stdin: passthrough_reader, expected: ["sub", "pass"], shim: true
passthrough_reader.close
assert_variant_help "help shows passthrough is shim only",
  "sub", "pass", expected_substrings: ["    Passthrough: shim only\n"]
assert_definition_error "passthrough with allow is rejected" do
  variant "broken" do
    passthrough
    allow "--flag"
  end
end
assert_definition_error "passthrough with positional is rejected" do
  variant "broken" do
    positional
    passthrough
  end
end
assert_definition_error "passthrough with stdin is rejected" do
  variant "broken" do
    passthrough
    stdin
  end
end

puts "\nOptionParser bypass:"
assert_deny "--help is denied (not auto-handled)",
  "fd", %w[--help]
assert_deny "-h is denied",
  "fd", %w[-h]
assert_deny "--version is denied",
  "fd", %w[--version]
assert_hook "--help triggers deny hook",
  "fd", %w[--help], expected_variant: nil
assert_deny "abbreviated long option is denied",
  "gh_api", %w[--pagi /repos/owner/repo/pulls]
assert_deny "ambiguous abbreviation is denied",
  "fd", %w[--no-i pattern]
assert_deny "needless argument is denied without crash",
  "fd", %w[--hidden=x pattern]

def assert_matcher(label, matcher, value, expected:)
  actual = matcher.call(value)

  if actual == expected
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — expected #{expected}, got #{actual}"
  end
end

puts "\nWITHIN_PROJECT matcher:"
assert_matcher "relative path inside project",
  SafeExec::Matchers::WITHIN_PROJECT, "lib/framework.rb", expected: true
assert_matcher "current directory itself",
  SafeExec::Matchers::WITHIN_PROJECT, ".", expected: true
assert_matcher "sibling directory sharing prefix is rejected",
  SafeExec::Matchers::WITHIN_PROJECT, "#{Dir.pwd}-evil/file", expected: false
assert_matcher "parent escape is rejected",
  SafeExec::Matchers::WITHIN_PROJECT, "../outside", expected: false

puts "\nshims:"
Dir.mktmpdir("shims", __dir__) do |shims_dir|
  Dir.mktmpdir("real", __dir__) do |real_dir|
    shim = File.join(shims_dir, "fd")
    File.symlink(File.join(__dir__, "safe-exec"), shim)
    # 本物の fd の代わりに、渡された PATH を出す
    real = File.join(real_dir, "fd")
    File.write(real, "#!/bin/sh\necho \"PATH=$PATH\"\n")
    File.chmod(0o755, real)
    ruby_dir = RbConfig::CONFIG["bindir"]
    path = [shims_dir, real_dir, ruby_dir].join(File::PATH_SEPARATOR)

    assert_shim "runs the real command with shims removed from PATH",
      shim, %w[pattern], path: path, expected_substrings: ["PATH=#{real_dir}#{File::PATH_SEPARATOR}#{ruby_dir}\n"]
    assert_shim "--help shows variants of the command",
      shim, %w[--help], path: path, expected_substrings: ["Variant: search"]
    assert_shim "--dry-run checks the command",
      shim, %w[--dry-run pattern], path: path, expected_substrings: ["would execute: fd pattern"]
    assert_shim "--help after arguments shows variants of the command",
      shim, %w[pattern --help], path: path, expected_substrings: ["Variant: search"]
    assert_shim "--dry-run after arguments checks the command",
      shim, %w[pattern --dry-run], path: path, expected_substrings: ["would execute: fd pattern"]
    assert_shim "--help wins over --dry-run",
      shim, %w[--dry-run pattern --help], path: path, expected_substrings: ["Variant: search"]
    assert_shim "direct call does not take --help after arguments",
      File.join(__dir__, "safe-exec"), %w[fd pattern --help], path: path, expected_substrings: ["safe-exec: DENY"]
    assert_shim "denies what the command does not allow",
      shim, %w[--exec rm], path: path, expected_substrings: ["safe-exec: DENY"]
  end
end

puts
puts "#{$pass} passed, #{$fail} failed"
exit($fail > 0 ? 1 : 0)
