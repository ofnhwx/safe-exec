#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "lib/framework"
require_relative "lib/matchers"

# exec を上書きして実行を抑制
module Kernel
  def exec(*args)
    throw :exec_called, args
  end
end

$pass = 0
$fail = 0

def assert_allow(label, command_file, args)
  SafeExec.current_command = nil
  load File.join(__dir__, "commands", "#{command_file}.rb")
  cmd = SafeExec.current_command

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
  SafeExec.current_command = nil
  load File.join(__dir__, "commands", "#{command_file}.rb")
  cmd = SafeExec.current_command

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
assert_deny "--method POST (unknown endpoint)",
  "gh_api", %w[--method POST /repos/owner/repo/releases]
assert_deny "unknown flag",
  "gh_api", %w[--hostname example.com /repos/owner/repo/pulls]
assert_deny "no endpoint",
  "gh_api", %w[--paginate]

puts "\ngh api POST pulls:"
assert_allow "POST to pulls",
  "gh_api", %w[-X POST /repos/owner/repo/pulls]
assert_deny "POST to issues (wrong endpoint)",
  "gh_api", %w[-X POST /repos/owner/repo/issues]
assert_deny "PUT to pulls",
  "gh_api", %w[-X PUT /repos/owner/repo/pulls]
assert_deny "POST with -f (not allowed)",
  "gh_api", %w[-X POST -f title=test /repos/owner/repo/pulls]
assert_deny "GET with duplicate --jq (no repeat)",
  "gh_api", %w[--jq .title --jq .body /repos/owner/repo/pulls]

puts
puts "#{$pass} passed, #{$fail} failed"
exit($fail > 0 ? 1 : 0)
