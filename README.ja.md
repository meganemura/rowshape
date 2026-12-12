# rowshape

rowshape は、本番データベースのコピーと Rails のテストで作成する行を比較します。
親レコードの欠落や時刻の逆転といった特徴の組み合わせを行の「形」として記録します。
テストで再現できていない形を見つけて回帰テストを作ったり、新しい制約に違反する行数を調べたりできます。

- [本番データの形をテストに使う](docs/testing/README.ja.md)
- [値の分類とシェイプファイル](docs/formats/README.ja.md)
- [差分の判断と制約変更の検証](docs/changes/README.ja.md)
- [大規模なデータベースのスキャンとファイル管理](docs/scanning/README.ja.md)
- [Ruby API](docs/api/README.ja.md)

## インストール

development と test のグループに足してください。

```ruby
gem "rowshape", group: [:development, :test]
```

Ruby 3.3 以上で動き、実行時の依存はありません。
スキャンはアプリ自身の ActiveRecord を使います。
`require "rowshape/hegel"` には、テストのバンドルに `hegeltest` が要ります。

Steep のターゲットに `library "rowshape"` と書くと、本体の RBS を読み込めます。
`rowshape/hegel` を使うときは、さらに `library "hegeltest"` と `signature "path/to/rowshape/sig-hegel"` を加え、`path/to/rowshape` を `bundle info --path rowshape` の出力に置き換えてください。
hegeltest 0.5.8 では、これで `Rowshape::Hegel.rows` の戻り値の型が `Hegel::Generator[Rowshape::Hegel::Row]` になります。
0.1.1 のように `Generator` が型パラメーターを取らない版では、読み込むディレクトリの指定を `signature "path/to/rowshape/sig-hegel/generated", "path/to/rowshape/sig-hegel-legacy"` に替えてください。

スキャンと `Rowshape.plant` は、ActiveRecord 8.1 で SQLite、Postgres 16、MySQL 8.4、MariaDB 12.3 の上でテストしています。
同じ行からは、どのデータベースでも同じシェイプファイルができます（[docs/decisions/0005-the-same-shapes-on-every-database.md](docs/decisions/0005-the-same-shapes-on-every-database.md)）。

## 見つかるもの

アプリのルートでスキャンを 2 回走らせます。
1 回は本番のコピーに対して、もう 1 回は今のコードが埋めたデータベース(フィクスチャを入れたテスト用データベースや、seeds で作ったもの)に対してです。
そのあと、2 つのファイルを比べます。

```
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan Member Loan --out prod.json
DATABASE_URL=sqlite3:db/seeded.sqlite3 bundle exec rowshape scan Member Loan --out test.json
bundle exec rowshape gaps prod.json test.json
```

`gaps` は、本番のコピーにしかない特徴や特徴の組み合わせを表示します。
たとえば `member parent missing` は、貸し出しに対応する会員が見つからないことを示します。
テストごとにロールバックする場合は、[テスト実行中に行を記録します](docs/testing/README.ja.md)。

**共有前に確認してください。**
シェイプファイルには、コードで列挙した値や `--keys` で指定した JSON キーが含まれることがあります。
コミットする前に [`rowshape audit prod.json`](docs/formats/README.ja.md#ファイルに入れてよいもの) で内容を確認してください。

## エージェント向けのスキル

[skills/rowshape/SKILL.md](skills/rowshape/SKILL.md) は、アプリの中での一巡りをコーディングエージェントに案内するスキルです。
本番のコピーと、テストが作るデータをスキャンし、`gaps` を読み、1 行ずつ扱いを決め、その行を失敗するテストに書き込むか、データの直しとして報告します。
gem にスキルが入っているので、`bundle install` のあと、アプリのルートで、アプリが使う版のスキルへのリンクを作ってください。

```sh
mkdir -p .claude/skills
ln -s "$(bundle info --path rowshape)/skills/rowshape" .claude/skills/rowshape
```

`.claude/skills/` は、Claude Code がプロジェクトのスキルを読む場所です。
ほかのエージェントでは、そのエージェントがスキルを読む場所にリンクを置いてください。

## 限界

- ActiveRecord を通して読みます。
  モデルのないテーブルは、スキャンが作るモデルを通して読み(`--table`)、ルール、子の数、親は読みません。
  主キーのないテーブルは読みません。
- 分類は、その中の値については何も言いません。
  ある決まった値でだけ起きるバグには、別の特徴関数が要ります。
  `Rowshape::Features::_Function` がその継ぎ目です。
- 覆うのは特徴のペアすべてで、形全体すべてではありません。
  3 つの特徴がそろって初めて起きるバグには、`members.counts.keys` から引いてください。
- ほかの種類の列は `nil` か `set` だけで、最小の値は 0 です。
  0 がその型の値にならないところでは、テストが正しい型の値を入れてください。
- 子の数は、行が持つ子の数だけを伝え、子が何を持つかは伝えません。
  子レコードは、子テーブルの形を使って生成してください。
- 親について読むのは状態の列だけです。
  親のほかの列や、親の親は読みません。
- レコーダーが読むのは、テストが終わるときに残っている行です。
  テストが作って消した行や、変えて元に戻した行は記録しません。
- デフォルトスコープが隠す親は `hidden` です。
  ただし、その親に必須の `belongs_to` が出すエラーを、ルールは入れません。
  ほかの行を読むエラーをすべて入れないのと同じです。
  今のテナントのようにリクエストを読むデフォルトスコープは、リクエストのないスキャンのプロセスの中で読みます。
  そのスコープがすべての行を隠すなら、それを通る親はすべて `hidden` になります。
- `--from` と `--to` は、どのテーブルも同じキーで区切ります。
  そのため `--all` の部分の大きさは、テーブルのキーの分かれ方しだいでそろいません。
  `bench/billing/` の請求の代わりのデータベースでは、4 つの部分の最初が `line_items` 以外のすべてのテーブルと `line_items` の 4 分の 1 を読み、710 秒かかりました。
  ほかの部分はそれぞれ 245 秒でした。
  いちばん大きいテーブルはそれだけの範囲に分けてスキャンし、ほかのテーブルはもう 1 つの部分にしてください。

## ライセンス

MIT です。[LICENSE](LICENSE) を見てください。
