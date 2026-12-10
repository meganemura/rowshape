# frozen_string_literal: true

# Prints what the database's driver hands the scan for each type of
# column, and the class the scan reads it as: one Markdown table row per
# column and row. It plants rows of every type through Rowshape.plant and
# reads them back through Source::ActiveRecord.each_batch, as a scan
# does, on the database the tests' switch names:
#
#   ROWSHAPE_DATABASE=postgres ROWSHAPE_DATABASE_URL=postgres://postgres@127.0.0.1:5432 \
#     bundle exec ruby bench/drivers.rb
#
# CI's Postgres and MySQL jobs run it after the tests, so their logs hold
# the table for a database a contributor may not have.
# docs/decisions/0005-the-same-shapes-on-every-database.md holds a run on
# each database.
require "active_record"
require "rowshape"
require_relative "../test/fixtures/library/library"

class Driver < ActiveRecord::Base
end

# Columns every database makes through the schema DSL, then the ones only
# one database has, which a copy of it can hold.
COLUMNS = [
  [:string, :string], [:text, :text], [:integer, :integer], [:bigint, :bigint], [:boolean, :boolean],
  [:datetime, :datetime], [:date, :date], [:time, :time], [:decimal, :decimal, {precision: 10, scale: 2}],
  [:float, :float], [:binary, :binary], [:json, :json]
].freeze
ONLY = {
  "postgres" => [[:jsonb, :jsonb], [:timestamptz, :timestamptz], [:integers, :integer, {array: true}], [:uuid, :uuid]]
}.freeze

bytes = ActiveModel::Type::Binary::Data.new("\x00\xFFa".b)
ROWS = {
  "set" => {
    "string" => "Aki ", "text" => "ハル", "integer" => 7, "bigint" => 2**40, "boolean" => true,
    "datetime" => "2026-11-02 10:00:00.5", "date" => "2026-11-02", "time" => "10:00:01", "decimal" => "1.50",
    "float" => 1.5, "binary" => bytes, "json" => %({"b": 1, "a": [true, null]}),
    "jsonb" => %({"b": 1, "a": [true, null]}), "timestamptz" => "2026-11-02T19:00:00+09:00", "integers" => "{1,2}",
    "uuid" => "00000000-0000-4000-8000-000000000001"
  },
  "least" => {"integer" => 0, "boolean" => false, "datetime" => "2026-11-02 10:00:00", "json" => %("ja"), "jsonb" => %("ja")},
  "zero date" => {"datetime" => "0000-00-00 00:00:00", "date" => "0000-00-00"},
  "zero month" => {"datetime" => "2026-00-10 00:00:00", "date" => "2026-00-10"},
  "word" => {"integer" => "x", "datetime" => "x"},
  "null" => {}
}.freeze

Library.connect(Library.database("drivers"))
columns = COLUMNS + ONLY.fetch(Library::DATABASE, [])
ActiveRecord::Schema.define do
  create_table :drivers, force: true do |t|
    columns.each { |name, type, options| t.column name, type, **(options || {}) }
  end
end
Driver.reset_column_information

ids = ROWS.to_h do |label, values|
  row = columns.to_h { [_1.first.to_s, nil] }.merge(values.slice(*columns.map { _1.first.to_s }))
  [label, Rowshape.plant(Driver, row).id]
rescue ActiveRecord::ActiveRecordError => e
  [label, "refused: #{e.class.name.delete_prefix("ActiveRecord::")}"]
end

table = Rowshape::Source::ActiveRecord.table(Driver)
read = {}
Rowshape::Source::ActiveRecord.each_batch(Driver, records: false) { |batch| batch.each { read[_1.read_attribute("id")] = _1.attributes_before_type_cast } }

# What ActiveRecord's own read of the row hands over, as a find reads it,
# beside what the scan reads: they differ where the source reads a
# column its own way.
def found(id)
  Driver.with_connection { _1.select_all(Driver.unscoped.where(id:).arel).to_a.first }
rescue => e
  e
end

def shown(value)
  text = value.nil? ? "nil" : "#{value.class} #{value.inspect.then { _1.size > 40 ? "#{_1[0, 37]}..." : _1 }}"
  text.gsub("|", "\|")
end

server = Driver.with_connection { "#{_1.adapter_name} #{_1.database_version}" }
puts "#{server}, ActiveRecord #{ActiveRecord.version}, Ruby #{RUBY_VERSION}"
puts
puts "| row | column | type | kind | a find reads | the scan reads | class |"
puts "| --- | --- | --- | --- | --- | --- | --- |"
ids.each do |label, id|
  if id.is_a?(String)
    puts "| #{label} | | | | #{id} | | |"
    next
  end
  raw = read.fetch(id)
  find = found(id)
  table.columns.each do |column|
    next unless label == "set" || label == "null" || ROWS.fetch(label).key?(column.name)

    sql = Driver.columns_hash.fetch(column.name).sql_type
    value = raw.fetch(column.name)
    by_find = find.is_a?(Exception) ? "raises #{find.class}" : shown(find.fetch(column.name))
    puts "| #{label} | #{column.name} | #{sql} | #{column.kind} | #{by_find} | #{shown(value)} | #{Rowshape::Kinds.classify(column, value)} |"
  end
end
