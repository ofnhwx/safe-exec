# safe-exec

AI エージェント向けのホワイトリスト方式コマンド実行フィルター。

Claude Code などの AI エージェントは、特定のコマンドの実行が制限されていることがあります。safe-exec はゲートウェイとして機能し、事前に定義されたホワイトリストのパターンに一致するコマンドのみを実行します。

## 仕組み

1. エージェントが `safe-exec <command> <subcommand> <args...>` を呼ぶ
2. safe-exec が `custom/` と `commands/` 内のコマンド定義ファイルを探す（最長一致）
3. 残りの引数を定義されたバリアントと照合する
4. バリアントに一致すれば本物のコマンドを `exec` で実行。一致しなければ拒否

## インストール

```sh
ln -s /path/to/safe-exec/safe-exec ~/.local/bin/safe-exec
```

### コマンド名で呼ぶ(shims)

`shims/` に safe-exec への symlink をコマンド名で張り、`shims/` を PATH の前の方に足すと、`safe-exec` を付けずにそのコマンド名で呼べます。

```sh
ln -s ../safe-exec /path/to/safe-exec/shims/head
export PATH="/path/to/safe-exec/shims:$PATH"
```

- `head -n 5` は `safe-exec head -n 5` と同じように検証されます
- `--help`、`--dry-run` は引数のどこにあっても safe-exec のものとして扱います。`gh api --help` は `safe-exec --help gh api` と、`head -n 5 --dry-run` は `safe-exec --dry-run head -n 5` と同じです。両方あるときは `--help` を使います
- 本物のコマンドを `exec` する前に、`shims/` を PATH から外します。本物のコマンドやその子プロセスが `shims/` に戻ってこないためです
- `shims/` は `.keep` 以外をリポジトリで管理しません

### Claude Code との連携

`~/.claude/settings.json` に追加:

```json
{
  "permissions": {
    "allow": [
      "Bash(safe-exec:*)"
    ]
  }
}
```

## コマンド定義 DSL

コマンド定義は `commands/` または `custom/` 内の Ruby ファイルです。各ファイルで1つのコマンドと、1つ以上のバリアントを定義します。

| ディレクトリ | 説明 |
|--------------|------|
| `commands/`  | ビルトインの定義。リポジトリで管理する |
| `custom/`    | 手元で足す定義。`.keep` 以外はリポジトリで管理しない。同じ名前のビルトインより優先される |

### 例: `commands/gh_api.rb`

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

### サブコマンド選択子の例（`commands/gh.rb`）

```ruby
command do
  variant "pr list" do
    subcommand "pr", "list"
    allow "--state STATE"
  end

  variant "pr create" do
    subcommand "pr", "create"
    allow "--title TITLE", required: true
    allow "--body BODY"
  end
end
```

### DSL リファレンス

#### `command(&block)`

コマンドを定義します。`exec` に渡されるのはユーザーが入力したトークン列そのもの（`-` で始まる引数か、`/` を含む引数の手前までの prefix）です。`safe-exec gh api ...` は `gh api` を、`safe-exec gh_api ...` は `gh_api` を実行します。`commands/gh_api.rb` はルール定義を置く場所に過ぎず、入力からファイルへのルーティングはトークンを `_` で結合して行われます。`commands/ghx.rb -> gh.rb` のような symlink を張れば、`safe-exec ghx ...` は `gh` のルールで検証しつつ本物の `ghx` バイナリを実行します。

#### `variant(label, description: nil, &block)`

許可する使用パターンを定義します。コマンドごとに複数のバリアントを定義でき、いずれかに一致すれば実行されます。

| パラメータ    | 説明 |
|--------------|------|
| `description` | `--help` 出力に表示される人間向けの説明 |

#### `subcommand(*tokens)`

バリアントのサブコマンド選択子を宣言します。指定したトークンは、args の先頭でこの順序通り、option より前に現れる必要があります。同じコマンド内の異なるバリアントは、別々のサブコマンドパスで識別されます。

マッチ規則:

- `safe-exec gh pr list --state open` は `subcommand "pr", "list"` にマッチ
- `safe-exec gh pr --state open list` は **マッチしない**（サブコマンドトークンの間に option）
- `safe-exec gh --state open pr list` は **マッチしない**（サブコマンドより前に option）
- `safe-exec gh list pr` は **マッチしない**（トークン順が違う）

`subcommand` を使わないバリアントは従来通りのホワイトリスト動作（args はそのまま `allow` / `positional` で検証）になります。

#### `allow(*flags, required: false, repeat: false, value: nil, description: nil)`

許可するオプションを定義します。

| パラメータ    | 説明 |
|--------------|------|
| `flags`       | OptionParser に渡すフラグ定義（例: `"-X", "--method METHOD"`） |
| `required`    | `true` の場合、このオプションが存在しなければバリアント不一致 |
| `repeat`      | `true` の場合、同じオプションの複数回指定を許可 |
| `value`       | オプションの値に対する検証条件（[マッチャー](#マッチャー) 参照） |
| `description` | `--help` 出力に表示される人間向けの説明 |

`allow` で定義されていないオプションは自動的に拒否されます（ホワイトリスト方式）。

#### `positional(required: false, repeat: false, value: nil, description: nil)`

許可する位置引数を定義します。

| パラメータ    | 説明 |
|--------------|------|
| `required`    | `true` の場合、引数が存在しなければ不一致 |
| `repeat`      | `true` の場合、残りの位置引数をすべて受け取る |
| `value`       | 引数の値に対する検証条件（[マッチャー](#マッチャー) 参照） |
| `description` | `--help` 出力に表示される人間向けの説明 |

定義でカバーされない位置引数は拒否されます。

#### `stdin(required: false, description: nil)`

標準入力を定義します。

| パラメータ    | 説明 |
|--------------|------|
| `required`    | `true` の場合、標準入力が端末か `/dev/null` なら拒否 |
| `description` | `--help` 出力に表示される人間向けの説明 |

safe-exec は標準入力を読まず、何につながっているかだけで判断します。

| 定義 | 端末、`/dev/null` | それ以外(パイプ、ファイル等) |
|------|-------------------|-------------------------------|
| `stdin` なし | 許可 | 拒否 |
| `stdin required: true` | 拒否 | 許可 |
| `stdin` | 許可 | 許可 |

中身が空かどうかは見ません。空のパイプも、`required: true` では許可され、`stdin` なしでは拒否されます。

#### `passthrough`

サブコマンドのあとの引数と標準入力を検証せずに通します。shim の名前で呼ばれたとき(`gh pr view ...`)だけ有効で、`safe-exec gh pr view ...` と直接呼んだときは、このバリアントはないものとして扱います。

shim の名前で呼ばれたときは、Claude Code のような呼び出し元が、`gh pr view` というコマンド名で実行の可否を判断できます。`safe-exec gh pr view ...` と直接呼ぶと、呼び出し元から見えるのは `safe-exec` なので、`gh pr view` としては判断されません。ここで検証せずに通すと、`safe-exec` を許可しただけで `passthrough` を書いたサブコマンドが何でも実行できてしまうため、直接呼んだときは `passthrough` を使いません。

```ruby
command do
  variant "pr view" do
    subcommand "pr", "view"
    passthrough
  end
end
```

`allow`、`positional`、`stdin` と同じバリアントには書けません。書くと定義の読み込みでエラーになります。

### マッチャー

`value` パラメータには以下の型を指定できます:

| 型       | 動作 |
|----------|------|
| `String` | 完全一致（`v.to_s == x`） |
| `Regexp` | パターンマッチ（`v.match?(x)`） |
| `Array`  | 包含チェック（`v.include?(x)`） |
| `Proc`   | カスタム検証（`proc.call(x)`） |
| `nil`    | 常にマッチ（デフォルト） |

### 組み込みマッチャー（`SafeExec::Matchers`）

```ruby
EXISTING_FILE   # ファイルが存在する
EXISTING_DIR    # ディレクトリが存在する
WITHIN_PROJECT  # パスがカレントディレクトリ配下
EXTENSION       # 拡張子チェック: EXTENSION.call(".rb", ".yml")
NOT_HIDDEN      # ドットファイルでない
```

## オプション

### `--dry-run`

実行せずにバリアントの一致を確認します。終了コード 0（許可）または 1（拒否）で結果を返します。

```sh
safe-exec --dry-run gh api /repos/owner/repo/pulls
# safe-exec: ALLOW — variant "GET (read-only)" matched
# safe-exec: would execute: gh api /repos/owner/repo/pulls
```

### `--help`

利用可能なコマンドの一覧、または特定コマンドのバリアント詳細を表示します。

```sh
safe-exec --help              # コマンド一覧
safe-exec --help gh api       # gh api のバリアント詳細
```

ラップ対象コマンドに `--help` / `-h` / `--version` が渡された場合は deny 経路に強制的に落ちます。OptionParser の組み込み auto-exit で allow リストをすり抜けられないようにするためです。

### エラー出力

バリアントが一致しないとき、safe-exec は2つのケースを区別します:

- いずれかのバリアントの subcommand は一致したが option/positional が一致しなかった場合、そのバリアント単体のヘルプを表示します
- それ以外の場合は短い `no matching variant` メッセージと `safe-exec --help <command>` への誘導を表示します

## フック

`safe-exec` と同じディレクトリに `hooks.rb` を配置すると、コマンド実行の直前にカスタム処理を実行できます。フックにはコマンドライン全体と、一致したバリアント名（拒否時は `nil`）が渡されます。

```ruby
# hooks.rb
SafeExec.on_command do |command_line, variant_label|
  File.open("safe-exec.log", "a") do |f|
    f.puts "#{Time.now} #{variant_label ? 'ALLOW' : 'DENY'} #{command_line.join(' ')}"
  end
end
```

`--dry-run` モードではフックは呼ばれません。フック内の例外はキャッチされ、警告として表示されますが、コマンド実行はブロックされません。

## ルーティング

safe-exec は引数を `_` で結合して `custom/` と `commands/` 内の `.rb` ファイルを探します。最長一致が優先され、同じ名前なら `custom/` が優先されます。

```
safe-exec gh api /repos/... -> commands/gh_api.rb（commands/gh.rb より優先）
```

`-` または `/` で始まる引数に達するとプレフィックスの探索を終了します。

解決された prefix トークン列は**そのまま** `exec` に渡されます。`safe-exec gh api /repos/...` は `gh api /repos/...` を実行し、`safe-exec gh_api /repos/...` は `gh_api /repos/...` を実行します（どちらの場合も検証には `commands/gh_api.rb` が使われます）。

`commands/ghx.rb -> gh.rb` のような symlink を張れば、`gh` のルールを再利用しつつ `ghx` バイナリを実行できます。

## テスト

```sh
ruby test_safe_exec.rb
```

## ライセンス

MIT
