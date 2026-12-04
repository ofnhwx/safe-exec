# safe-exec

A lightweight whitelist-based command execution filter for AI agents.

AI agents like Claude Code are often restricted from running certain commands. safe-exec acts as a gateway: commands routed through it are only executed if they match a pre-defined whitelist of allowed patterns.

## How it works

1. The agent calls `safe-exec <command> <subcommand> <args...>`
2. safe-exec finds the matching command definition file in `custom/` and `commands/` (longest prefix match)
3. The remaining arguments are checked against the defined variants
4. If a variant matches, the real command is `exec`'d. Otherwise, execution is denied.

## Installation

```sh
ln -s /path/to/safe-exec/safe-exec ~/.local/bin/safe-exec
```

### Calling by command name (shims)

Put symlinks to safe-exec in `shims/`, named after the commands, and add `shims/` to the front of PATH. Then the commands can be called by name without `safe-exec`.

```sh
ln -s ../safe-exec /path/to/safe-exec/shims/head
export PATH="/path/to/safe-exec/shims:$PATH"
```

- `head -n 5` is checked the same way as `safe-exec head -n 5`
- `--help` and `--dry-run` are taken by safe-exec wherever they appear in the arguments. `gh api --help` is the same as `safe-exec --help gh api`, and `head -n 5 --dry-run` is the same as `safe-exec --dry-run head -n 5`. When both are given, `--help` is used
- Before `exec`ing the real command, safe-exec removes `shims/` from PATH, so that the real command and its child processes do not come back to `shims/`
- Only `.keep` in `shims/` is tracked in the repository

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

Command definitions are Ruby files in `commands/` or `custom/`. Each file defines a command with one or more variants.

| Directory   | Description |
|-------------|-------------|
| `commands/` | Built-in definitions, tracked in the repository |
| `custom/`   | Local definitions. Only `.keep` is tracked. Takes precedence over a built-in with the same name |

### Example: `commands/gh_api.rb`

```ruby
command do
  variant "GET (read-only)" do
    allow "--cache N"
    allow "-q", "--jq EXPR"
    allow "--paginate"
    allow "--per-page N"
    allow "--slurp"
    allow "--silent"
    allow "-t", "--template EXPR"

    positional required: true, value: %r{\A/}
  end
end
```

### Example with subcommand selectors (`commands/gh.rb`)

```ruby
command do
  variant "pr list" do
    subcommand "pr", "list"
    allow "--state STATE"
  end

  variant "pr create" do
    subcommand "pr", "create"
    allow "--title TITLE", required: true
    allow "--body BODY", required: true
  end
end
```

### DSL reference

#### `command(&block)`

Defines a command. The tokens the user typed (up to the first argument that starts with `-` or contains `/`) are what safe-exec passes to `exec` — `safe-exec gh api ...` runs `gh api`, `safe-exec gh_api ...` runs `gh_api`. The file `commands/gh_api.rb` is just where the rules live; routing from input to file happens by joining the tokens with `_`. A symlink like `commands/ghx.rb -> gh.rb` reuses gh's rules for `safe-exec ghx ...` while executing the real `ghx` binary.

#### `variant(label, description: nil, &block)`

Defines an allowed usage pattern. Multiple variants can be defined per command. If any variant matches, the command is executed.

| Parameter     | Description |
|---------------|-------------|
| `description` | Human-readable explanation shown in `--help` output |

#### `subcommand(*tokens)`

Declares a subcommand selector for this variant. The tokens must appear at the start of args, in this exact order, before any options. Different variants within the same command use distinct subcommand paths to disambiguate.

Matching rules:

- `safe-exec gh pr list --state open` matches `subcommand "pr", "list"`
- `safe-exec gh pr --state open list` does **not** match (option between subcommand tokens)
- `safe-exec gh --state open pr list` does **not** match (option before subcommand)
- `safe-exec gh list pr` does **not** match (tokens out of order)

Variants without `subcommand` behave like the classic whitelist (all args go straight to `allow`/`positional` checks).

#### `allow(*flags, required: false, repeat: false, value: nil, description: nil)`

Defines an allowed option.

| Parameter     | Description |
|---------------|-------------|
| `flags`       | Option flags passed to OptionParser (e.g. `"-X", "--method METHOD"`) |
| `required`    | If `true`, this option must be present for the variant to match |
| `repeat`      | If `true`, the option can be specified multiple times |
| `value`       | Validation for the option's value (see [Matchers](#matchers)) |
| `description` | Human-readable explanation shown in `--help` output |

Options not defined by `allow` are rejected automatically (whitelist).

#### `positional(required: false, repeat: false, value: nil, description: nil)`

Defines an allowed positional argument.

| Parameter     | Description |
|---------------|-------------|
| `required`    | If `true`, the argument must be present |
| `repeat`      | If `true`, consumes all remaining positional arguments |
| `value`       | Validation for the argument's value (see [Matchers](#matchers)) |
| `description` | Human-readable explanation shown in `--help` output |

Positional arguments not covered by definitions are rejected.

#### `stdin(required: false, description: nil)`

Defines the standard input.

| Parameter     | Description |
|---------------|-------------|
| `required`    | If `true`, stdin from a terminal or `/dev/null` is rejected |
| `description` | Human-readable explanation shown in `--help` output |

safe-exec never reads stdin. It decides only by what stdin is connected to.

| Definition | Terminal, `/dev/null` | Anything else (pipe, file, ...) |
|------------|-----------------------|---------------------------------|
| no `stdin` | allowed | denied |
| `stdin required: true` | denied | allowed |
| `stdin` | allowed | allowed |

Whether the content is empty is not checked. An empty pipe is allowed with `required: true` and denied without `stdin`.

#### `passthrough`

Lets the arguments after the subcommand and stdin through without checking them. It works only when called by a shim name (`gh pr view ...`). When called directly as `safe-exec gh pr view ...`, the variant is treated as if it did not exist.

When called by a shim name, a caller like Claude Code can decide whether to run it by the command name `gh pr view`. When called directly as `safe-exec gh pr view ...`, the caller only sees `safe-exec`, so it does not decide on `gh pr view`. Letting them through unchecked there would let anything in subcommands with `passthrough` run just because `safe-exec` is allowed, so `passthrough` is not used for direct calls.

```ruby
command do
  variant "pr view" do
    subcommand "pr", "view"
    passthrough
  end
end
```

It cannot be combined with `allow`, `positional` or `stdin` in the same variant. Doing so raises an error when the definition is loaded.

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

`--help`, `-h`, and `--version` are forced into the deny path when passed to a wrapped command, so they can't bypass the allow list via OptionParser's built-in auto-exit.

### Error output

When no variant matches, safe-exec distinguishes two cases:

- If some variant's subcommand matched but its options/positionals did not, the help block for that single variant is printed, so you can see exactly what's expected.
- Otherwise a short `no matching variant` message is printed with a pointer to `safe-exec --help <command>`.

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

safe-exec resolves command definition files by joining arguments with `_` and looking for a matching `.rb` file in `custom/` and `commands/`. Longest prefix match wins, and `custom/` wins over `commands/` for the same name.

```
safe-exec gh api /repos/... -> commands/gh_api.rb (preferred over commands/gh.rb)
```

Arguments starting with `-` or `/` stop the prefix search.

The resolved prefix tokens are passed to `exec` **verbatim**. `safe-exec gh api /repos/...` runs `gh api /repos/...`; `safe-exec gh_api /repos/...` runs `gh_api /repos/...` (both use `commands/gh_api.rb` for validation).

A symlink such as `commands/ghx.rb -> gh.rb` reuses the rules of `gh` but executes the `ghx` binary instead.

## Testing

```sh
ruby test_safe_exec.rb
```

## License

MIT
