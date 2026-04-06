# safe-exec

A lightweight whitelist-based command execution filter for AI agents.

AI agents like Claude Code are often restricted from running certain commands. safe-exec acts as a gateway: commands routed through it are only executed if they match a pre-defined whitelist of allowed patterns.

## How it works

1. The agent calls `safe-exec <command> <subcommand> <args...>`
2. safe-exec finds the matching command definition file in `commands/` (longest prefix match)
3. The remaining arguments are checked against the defined variants
4. If a variant matches, the real command is `exec`'d. Otherwise, execution is denied.

## Installation

```sh
ln -s /path/to/safe-exec/safe-exec ~/.local/bin/safe-exec
```

### Claude Code integration

Add to `~/.claude/settings.json`:

```json
{
  "permissions": {
    "allow": [
      "Bash(safe-exec:*)"
    ]
  }
}
```

## Command definition DSL

Command definitions are Ruby files in `commands/`. Each file defines a command with one or more variants.

### Example: `commands/gh_api.rb`

```ruby
command "gh", "api" do
  variant "GET (read-only)" do
    allow "--cache N"
    allow "--jq EXPR"
    allow "--paginate"
    allow "--per-page N"
    allow "--slurp"
    allow "-q", "--silent"
    allow "-t", "--template EXPR"

    positional required: true, value: %r{\A/}
  end
end
```

### DSL reference

#### `command(*base_command, &block)`

Defines a command. `base_command` is the actual command to `exec`.

#### `variant(label, &block)`

Defines an allowed usage pattern. Multiple variants can be defined per command. If any variant matches, the command is executed.

#### `allow(*flags, required: false, repeat: false, value: nil)`

Defines an allowed option.

| Parameter  | Description |
|------------|-------------|
| `flags`    | Option flags passed to OptionParser (e.g. `"-X", "--method METHOD"`) |
| `required` | If `true`, this option must be present for the variant to match |
| `repeat`   | If `true`, the option can be specified multiple times |
| `value`    | Validation for the option's value (see [Matchers](#matchers)) |

Options not defined by `allow` are rejected automatically (whitelist).

#### `positional(required: false, repeat: false, value: nil)`

Defines an allowed positional argument.

| Parameter  | Description |
|------------|-------------|
| `required` | If `true`, the argument must be present |
| `repeat`   | If `true`, consumes all remaining positional arguments |
| `value`    | Validation for the argument's value (see [Matchers](#matchers)) |

Positional arguments not covered by definitions are rejected.

### Matchers

The `value` parameter accepts several types:

| Type     | Behavior |
|----------|----------|
| `String` | Exact match (`v.to_s == x`) |
| `Regexp` | Pattern match (`v.match?(x)`) |
| `Array`  | Inclusion check (`v.include?(x)`) |
| `Proc`   | Custom validation (`proc.call(x)`) |
| `nil`    | Always matches (default) |

### Built-in matchers (`SafeExec::Matchers`)

```ruby
EXISTING_FILE   # File exists
EXISTING_DIR    # Directory exists
WITHIN_PROJECT  # Path is under the current working directory
EXTENSION       # File extension check: EXTENSION.call(".rb", ".yml")
NOT_HIDDEN      # Not a dotfile
```

## Options

### `--dry-run`

Check variant matching without executing. Exits with 0 (allow) or 1 (deny).

```sh
safe-exec --dry-run gh api /repos/owner/repo/pulls
# safe-exec: ALLOW — variant "GET (read-only)" matched
# safe-exec: would execute: gh api /repos/owner/repo/pulls
```

### `--help`

Show available commands or variant details for a specific command.

```sh
safe-exec --help              # list all commands
safe-exec --help gh api       # show variants for gh api
```

## Hooks

Place a `hooks.rb` in the same directory as `safe-exec` to run custom code before every command execution. The hook receives the full command line and the matched variant label (`nil` if denied).

```ruby
# hooks.rb
SafeExec.on_command do |command_line, variant_label|
  File.open("safe-exec.log", "a") do |f|
    f.puts "#{Time.now} #{variant_label ? 'ALLOW' : 'DENY'} #{command_line.join(' ')}"
  end
end
```

Hooks are not called in `--dry-run` mode. Exceptions in hooks are caught and logged as warnings without blocking command execution.

## Routing

safe-exec resolves command definition files by joining arguments with `_` and looking for a matching `.rb` file in `commands/`. Longest prefix match wins.

```
safe-exec gh api /repos/... -> commands/gh_api.rb (preferred over commands/gh.rb)
```

Arguments starting with `-` or `/` stop the prefix search.

## Testing

```sh
ruby test_safe_exec.rb
```

## License

MIT
