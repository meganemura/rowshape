# frozen_string_literal: true

require "active_support/testing/time_helpers"

# An invented library app: members and their loans. Library.today! makes
# rows the way today's code does, through the models. Library.legacy!
# then leaves rows an older version could have written, each one a kind
# of row the models refuse or never make today.

class Member < ActiveRecord::Base
  has_many :loans
  enum :plan, {basic: "basic", plus: "plus"}, validate: true
  enum :status, {active: "active", closed: "closed"}, validate: true
  # MariaDB keeps a JSON column as text with a check, and an app there
  # declares the attribute json; elsewhere the column is json already.
  attribute :preferences, ActiveRecord::Type::Json.new
  validates :name, presence: true, length: {maximum: 20}
  validates :fines_cents, numericality: {only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 5000}
  # The error's type is its message, which holds the name.
  validate { errors.add(:name, "#{name} is reserved") if RESERVED.include?(name) }
  normalizes :name, with: ->(name) { name.strip }

  RESERVED = %w[admin].freeze

  def days_borrowed = loans.filter_map(&:days_out).sum

  # Today a member is closed only when no loan of theirs is out, and a
  # closed member borrows nothing.
  def close!
    raise ActiveRecord::RecordNotSaved.new("a loan is out", self) if loans.any?(&:out?)

    update!(status: "closed")
  end

  # Today a member is never deleted, so their loans keep a member: the
  # row stays, with the time it was discarded.
  def discard! = update!(deleted_at: Time.current)
end

class Loan < ActiveRecord::Base
  belongs_to :member
  attribute :borrowed_at, default: -> { Time.current }
  validates :title, presence: true, length: {maximum: 40}
  validates :renewals, numericality: {only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 3}

  def out? = returned_at.nil? && !lost

  def return! = update!(returned_at: Time.current)

  # Today a lost loan is never returned.
  def lose! = update!(lost: true)

  # The days a returned loan was out. Today a loan is returned after it
  # was borrowed, so this is never below zero.
  def days_out = returned_at && (returned_at - borrowed_at) / 86_400
end

module Library
  extend ActiveSupport::Testing::TimeHelpers

  # Each step of today! runs on a day of its own, with the clock stopped,
  # so the order of two times in a row is the same on every run.
  FIRST_DAY = Time.utc(2026, 11, 2, 10)

  # The database the tests and the app run on, from ROWSHAPE_DATABASE:
  # sqlite (the default), postgres, or mysql. This is the one place that
  # reads it. A server is ROWSHAPE_DATABASE_URL, such as
  # postgres://postgres@127.0.0.1:5432 or mysql2://root@127.0.0.1:3306,
  # with no database in its path, because the tests make their own
  # databases on it. Without it, the driver's defaults apply.
  #
  # MySQL's sql_mode is the server's default, with STRICT_ALL_TABLES and
  # NO_AUTO_VALUE_ON_ZERO as ActiveRecord adds them, so text in an integer
  # column is refused as Postgres refuses it and a grouped count must
  # pass ONLY_FULL_GROUP_BY. It leaves out NO_ZERO_IN_DATE and
  # NO_ZERO_DATE, as servers before 5.7 did, so the tests can make the
  # zero dates that a copy of such a server holds.
  MYSQL_MODE = %w[
    ONLY_FULL_GROUP_BY STRICT_TRANS_TABLES ERROR_FOR_DIVISION_BY_ZERO NO_ENGINE_SUBSTITUTION
    STRICT_ALL_TABLES NO_AUTO_VALUE_ON_ZERO
  ].join(",").freeze
  DATABASES = {
    "sqlite" => {adapter: "sqlite3"},
    "postgres" => {adapter: "postgresql", server: "postgres"},
    "mysql" => {adapter: "mysql2", server: nil, variables: {sql_mode: MYSQL_MODE}}
  }.freeze
  DATABASE = ENV.fetch("ROWSHAPE_DATABASE", "sqlite")
  SETTINGS = DATABASES.fetch(DATABASE) { raise ArgumentError, "ROWSHAPE_DATABASE is #{DATABASE}; it takes #{DATABASES.keys.join(", ")}" }

  # Rows an older version could have left that not every database holds,
  # each as one column's stored text, with the databases that hold it and
  # the class a scan reads the column as there. Every other database
  # refuses the row with its own error. legacy! leaves only rows that
  # every database holds, so a copy gives the same shape file on each.
  SOME_DATABASES = {
    "a word in an integer column" => {model: "Member", column: "fines_cents", value: "x", klass: "not integer", on: %w[sqlite]},
    "a word in a time column" => {model: "Loan", column: "returned_at", value: "x", klass: "not time", on: %w[sqlite]},
    "an unknown time zone" => {model: "Loan", column: "returned_at", value: "2026-12-02 10:00:00 UNKNOWN", klass: "not time", on: %w[sqlite]},
    "the zero date" => {model: "Loan", column: "returned_at", value: "0000-00-00 00:00:00", klass: "not time", on: %w[sqlite mysql]},
    "a date with a zero month" => {model: "Loan", column: "returned_at", value: "2026-00-10 00:00:00", klass: "not time", on: %w[sqlite mysql]}
  }.freeze

  # Column types that only some databases have, each with the kind the
  # scan gives the column, a stored value, and the class the scan reads
  # it as, on the databases that have the type.
  SOME_TYPES = {
    "jsonb, whose keys Postgres reorders" => {type: :jsonb, kind: :json, value: %({"b": 1, "a": 2}), klass: "object 2+", on: %w[postgres]},
    "a time with its zone" => {type: :timestamptz, kind: :time, value: "2026-11-02T19:00:00+09:00", klass: "set", on: %w[postgres]},
    "an array of integers" => {type: :integer, options: {array: true}, kind: :other, value: "{1,2}", klass: "set", on: %w[postgres]}
  }.freeze

  # The database a test names by +role+: on SQLite a file in +dir+, or
  # one in memory without a dir; on a server, a database of its own.
  def self.database(role, dir: nil)
    return "rowshape_#{role}" if SETTINGS.key?(:server)

    dir ? File.join(dir, "#{role}.sqlite3") : ":memory:"
  end

  # The settings establish_connection takes for +database+, a name that
  # database gave.
  def self.config(database)
    url = ENV["ROWSHAPE_DATABASE_URL"] if SETTINGS.key?(:server)
    {**SETTINGS.except(:server), url:, database:}.compact
  end

  # Connects to +database+, made first where a server lacks it, and gives
  # it the library's tables, empty. A server keeps its databases from one
  # test to the next, so the tables are made again each time, and their
  # ids start at 1.
  def self.connect(database)
    ActiveRecord::Base.establish_connection(config(database))
    begin
      ActiveRecord::Base.with_connection(&:verify!)
    rescue ActiveRecord::NoDatabaseError
      ActiveRecord::Base.establish_connection(config(SETTINGS.fetch(:server)))
      ActiveRecord::Base.with_connection { _1.create_database(database) }
      ActiveRecord::Base.establish_connection(config(database))
    end
    create_schema
  end

  def self.create_schema
    ActiveRecord::Schema.verbose = false
    ActiveRecord::Schema.define do
      create_table :members, force: true do |t|
        t.string :name, null: false
        t.string :plan, null: false, default: "basic"
        t.string :status, null: false, default: "active"
        t.integer :fines_cents, null: false, default: 0
        t.json :preferences
        t.timestamps
        t.datetime :deleted_at
      end
      create_table :loans, force: true do |t|
        t.references :member, null: false
        t.string :title, null: false
        t.integer :renewals, null: false, default: 0
        t.boolean :lost, null: false, default: false
        t.datetime :borrowed_at, null: false
        t.datetime :returned_at
        t.timestamps
      end
    end
  end

  def self.on(day, &) = travel_to(FIRST_DAY + day * 86_400, &)

  def self.today!
    aki, haru, sora, k = on(0) do
      members = [
        Member.create!(name: "Aki", plan: "basic", preferences: {"newsletter" => true}),
        Member.create!(name: "ハル", plan: "plus", fines_cents: 120, preferences: {"language" => "ja", "newsletter" => false}),
        Member.create!(name: "Sora 2", plan: "basic", fines_cents: 5000),
        Member.create!(name: "k", plan: "basic", fines_cents: 1, preferences: {"newsletter" => false})
      ]
      Member.create!(name: "Mei", plan: "basic", fines_cents: 300)
      Member.create!(name: "りん", plan: "plus")
      members
    end
    loans = on(1) do
      [
        aki.loans.create!(title: "Dune"),
        aki.loans.create!(title: "砂の女", renewals: 3),
        haru.loans.create!(title: "1984", renewals: 1),
        sora.loans.create!(title: "The Road", renewals: 2),
        k.loans.create!(title: "Kafka")
      ]
    end
    on(15) do
      loans.values_at(0, 3).each(&:return!)
      loans.values_at(2, 4).each(&:lose!)
      sora.close!
    end
    on(16) { sora.discard! }
  end

  # update_columns skips validations but still runs normalizes, so the
  # padded name goes in through SQL, quoted by the connection. MySQL reads
  # name || ' ' as an or, not as a concatenation.
  def self.legacy!
    Member.where(name: "Aki").update_all(["name = ?", "Aki "])
    Member.find_by!(name: "ハル").update_columns(name: "")
    Member.find_by!(name: "Sora 2").update_columns(fines_cents: 9000)
    Member.find_by!(name: "k").update_columns(name: "n" * 25)
    Member.where(name: "Mei").update_all(plan: "gold")
    # An older version kept only the language, as a bare JSON string.
    Member.find_by!(name: "りん").update_columns(preferences: "ja")
    Loan.find_by!(title: "砂の女").update_columns(renewals: -1)
    Loan.find_by!(title: "Dune").update_columns(lost: true)
    Loan.find_by!(title: "The Road").then { |road| road.update_columns(returned_at: road.borrowed_at - 3 * 86_400) }
    on(17) do
      # An older version lent to a closed member, and deleted a member
      # with the loans they had out.
      Member.find_by!(name: "Sora 2").loans.create!(title: "Brave New World", renewals: 1)
      Member.create!(name: "Ren").tap { _1.loans.create!(title: "こころ", renewals: 3) }.delete
    end
  end
end
