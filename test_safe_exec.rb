#!/usr/bin/env ruby
# frozen_string_literal: true

require "stringio"
require_relative "lib/framework"
require_relative "lib/matchers"

module Kernel
  def exec(*args)
    throw :exec_called, args
  end
end

COMMANDS_DIR = File.join(__dir__, "commands")

def load_test_command(command_file)
  SafeExec.load_command(File.join(COMMANDS_DIR, "#{command_file}.rb"))
end

$pass = 0
$fail = 0

def assert_allow(label, command_file, args)
  cmd = load_test_command(command_file)

  result = catch(:exec_called) do
    cmd.execute(args)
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

def assert_deny(label, command_file, args)
  cmd = load_test_command(command_file)

  result = catch(:exec_called) do
    begin
      cmd.execute(args)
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

def assert_resolve(label, args, expected_file:)
  result = SafeExec.resolve_command(COMMANDS_DIR, args)

  actual = result&.dig(:file)&.then { |f| File.basename(f) }
  if actual == expected_file
    $pass += 1
    puts "  PASS: #{label}"
  else
    $fail += 1
    puts "  FAIL: #{label} — expected #{expected_file.inspect}, got #{actual.inspect}"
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
  %w[gh api /repos/owner/repo], expected_file: "gh_api.rb"
assert_resolve "sonic resolves to sonic.rb",
  %w[sonic whoami], expected_file: "sonic.rb"
assert_resolve "unknown returns nil",
  %w[unknown command], expected_file: nil

puts "\nload_command:"
assert_load "loads gh_api.rb", "gh_api.rb", expect_nil: false
assert_load "loads sonic.rb", "sonic.rb", expect_nil: false

puts
puts "#{$pass} passed, #{$fail} failed"
exit($fail > 0 ? 1 : 0)
