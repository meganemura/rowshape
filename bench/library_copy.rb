# frozen_string_literal: true

require "active_record"
require "digest"
require "fileutils"
require "json"
require "sqlite3"
require_relative "../test/fixtures/library/library"

# Writes a library database of many rows, the size of a real copy, for the
# scan benchmark. The rows are the kinds today's code makes, and about 1 in
# 100 is one an older version left. A seed makes the same database on every
# machine, so the shape file of one scan can be compared byte for byte with
# another's. It writes through the SQLite driver, not the models: through
# the models the 800,000 rows of the default copy took minutes to write.
#
# One member in CLOSED is closed, and one in DISCARDED is discarded too,
# by its id, so a loan knows its member's state without a query: today's
# code closes a member only when no loan of theirs is out.
module LibraryCopy
  LEGACY = 0.01
  # Times are spread over five years before the library's first day, as
  # ActiveRecord writes them to SQLite.
  START = Time.utc(2021, 1, 1)
  SPAN = 5 * 365 * 86_400
  DAY = 86_400
  CLOSED = 20
  DISCARDED = 40
  ASCII = %w[Aki Sora Mei Ken Yui Ren Rio Kai Noa Emi Hana Taro].freeze
  JA = %w[ハル りん さくら 太郎 ゆう アオイ 美咲 健太].freeze
  TITLES = ["Dune", "The Road", "Kafka", "Emma", "Beloved", "Ulysses", "砂の女", "雪国", "こころ", "1984", "2001", "Fahrenheit 451", "Catch-22", "One Hundred Years"].freeze

  # The path of the database for these counts and seed, written first if
  # it is not there. A partly written file never takes the final name, so
  # a fill that was stopped is written again. The name holds a digest of
  # the library's schema, so a copy written for another schema is never
  # read: the models of today's library cannot read it.
  def self.path(dir, members:, loans:, seed:)
    path = File.join(dir, "library-#{schema}-#{members}-#{loans}-#{seed}.sqlite3")
    return path if File.exist?(path)

    FileUtils.mkdir_p(dir)
    partial = "#{path}.partial"
    FileUtils.rm_f(partial)
    fill(partial, members:, loans:, seed:)
    File.rename(partial, path)
    path
  end

  # The first 8 hex digits of the SHA-256 of the library's tables, as an
  # empty SQLite database in memory declares them.
  def self.schema
    @schema ||= begin
      ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
      Library.create_schema
      tables = ActiveRecord::Base.connection.select_values("SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name")
      ActiveRecord::Base.remove_connection
      Digest::SHA256.hexdigest(tables.join("\n"))[0, 8]
    end
  end

  def self.fill(path, members:, loans:, seed:)
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: path)
    Library.create_schema
    db = ActiveRecord::Base.connection.raw_connection
    rng = Random.new(seed)
    db.transaction do
      insert(db, "members", %w[name plan status fines_cents preferences created_at updated_at deleted_at], members) { member(rng, _1 + 1) }
      insert(db, "loans", %w[member_id title renewals lost borrowed_at returned_at created_at updated_at], loans) { loan(rng, members) }
    end
    ActiveRecord::Base.remove_connection
  end

  def self.insert(db, table, columns, count)
    statement = db.prepare("INSERT INTO #{table} (#{columns.join(", ")}) VALUES (#{(["?"] * columns.size).join(", ")})")
    count.times { statement.execute(yield(_1)) }
  ensure
    statement&.close
  end

  def self.member(rng, id)
    created = instant(rng)
    updated = rng.rand < 0.6 ? created : created + rng.rand(1..90) * DAY
    deleted = nil
    # Discarding a member saves the row, so its updated_at is the time it
    # was discarded.
    deleted = updated += rng.rand(1..30) * DAY if (id % DISCARDED).zero?
    status = closed?(id) ? "closed" : "active"
    row = [name(rng), %w[basic plus].sample(random: rng), status, fines(rng), preferences(rng), created, updated, deleted]
    legacy_member(row, rng) if rng.rand < LEGACY
    row.map { at(_1) }
  end

  def self.closed?(id) = (id % CLOSED).zero?

  def self.name(rng)
    case rng.rand(20)
    when 0 then ASCII.sample(random: rng)[0]
    when 1..3 then "#{ASCII.sample(random: rng)} #{rng.rand(1..99)}"
    when 4..8 then JA.sample(random: rng)
    when 9 then "#{JA.sample(random: rng)} #{ASCII.sample(random: rng)}"
    else ASCII.sample(random: rng) + ASCII.sample(random: rng).downcase
    end
  end

  def self.fines(rng)
    case rng.rand(20)
    when 0..13 then 0
    when 14 then 5000
    else rng.rand(1..4999)
    end
  end

  def self.preferences(rng)
    case rng.rand(5)
    when 0, 1 then nil
    when 2, 3 then JSON.generate({"newsletter" => rng.rand < 0.5})
    else JSON.generate({"language" => %w[ja en].sample(random: rng), "newsletter" => rng.rand < 0.5})
    end
  end

  # One change an older version could have made: the kinds Library.legacy!
  # makes, and a few more.
  def self.legacy_member(row, rng)
    case rng.rand(8)
    when 0 then row[0] = "#{row[0]} "
    when 1 then row[0] = ""
    when 2 then row[0] = "n" * rng.rand(21..30)
    when 3 then row[1] = "gold"
    when 4 then row[3] = rng.rand(5001..9000)
    when 5 then row[3] = -rng.rand(1..100)
    when 6 then row[2] = "frozen"
    else row[4] = JSON.generate("ja")
    end
  end

  def self.loan(rng, members)
    member = rng.rand(1..members)
    borrowed = instant(rng)
    lost = rng.rand < 0.03
    returned = !lost && (closed?(member) || rng.rand < 0.7) ? borrowed + rng.rand(1..60) * DAY + rng.rand(DAY) : nil
    updated = returned || (rng.rand < 0.3 ? borrowed + rng.rand(1..30) * DAY : borrowed)
    renewals = [0, 0, 0, 1, 1, 2, 3].sample(random: rng)
    row = [member, TITLES.sample(random: rng), renewals, lost ? 1 : 0, borrowed, returned, borrowed, updated]
    legacy_loan(row, rng, members) if rng.rand < LEGACY
    row.map { at(_1) }
  end

  def self.legacy_loan(row, rng, members)
    case rng.rand(9)
    when 0 then row[2] = -1
    when 1 then row[2] = rng.rand(4..9)
    when 2 then row[3], row[5] = 1, row[4] + 3 * DAY
    when 3 then row[5] = row[4] - 3 * DAY
    when 4 then row[1] = "t" * rng.rand(41..60)
    when 5 then row[1] = " #{row[1]}"
    # Lent to a closed member, and not returned.
    when 6 then row[0], row[3], row[5] = CLOSED * rng.rand(1..[members / CLOSED, 1].max), 0, nil
    # Its member was deleted.
    when 7 then row[0] = members + rng.rand(1..1000)
    else row[4] = "0000-00-00 00:00:00"
    end
  end

  def self.instant(rng) = START + rng.rand(SPAN) + rng.rand(1_000_000) / 1_000_000r

  # A time as ActiveRecord writes it to SQLite.
  def self.at(value) = value.is_a?(Time) ? value.utc.strftime("%Y-%m-%d %H:%M:%S.%6N") : value
end
