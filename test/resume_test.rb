# frozen_string_literal: true

require "test_helper"
require "active_record"
require "tmpdir"
require_relative "fixtures/library/catalog"

# A scan that stops and goes on from the place it kept.
class ResumeTest < Minitest::Test
  include Hegel::Syntax::Methods

  # What stops a scan in these tests, as a kill or a lost connection would.
  class Stop < StandardError; end

  MODELS = [Member, Loan, Item, Card, Hold].freeze

  def setup
    Library.connect(Library.database("test"))
    Catalog.create_schema
    Library.today!
    Catalog.today!
    Library.legacy!
    Catalog.legacy!
  end

  # A scan stopped after any batch, any number of times, and run again on
  # the same place, writes the file of one scan that never stopped, and
  # reads again no more than the batch it stopped in: a table of a number
  # key, of several classes, of a text key, and of a key of two columns,
  # whole, in a range, or sampled, each with its parents.
  def test_a_scan_stopped_anywhere_goes_on_to_the_file_of_one_scan
    Dir.mktmpdir("rowshape") do |dir|
      Hegel.test(test_cases: 30) do |tc|
        batch = tc.draw(integers(min_value: 1, max_value: 3))
        settings = {batch:, sample: tc.draw(sampled_from([nil, 2])), from: tc.draw(sampled_from([nil, 3]))}
        stops = tc.draw(arrays(integers(min_value: 1, max_value: 30), max_size: 3))
        once = {}
        whole = Rowshape.scan(MODELS, **settings, progress: ->(table, read) { once[table] = read })
        path = File.join(dir, "prod.json.checkpoint")
        FileUtils.rm_rf(path)
        reread = stopped = 0
        loop do
          calls, firsts, lasts = 0, {}, {}
          stop = stops.shift
          progress = lambda do |table, read|
            firsts[table] ||= read
            lasts[table] = read
            raise Stop if stop && (calls += 1) == stop
          end
          begin
            file = Rowshape.scan(MODELS, **settings, progress:, checkpoint: Rowshape::Checkpoint.new(path, every: 0.0))
          rescue Stop
            stopped += 1
            reread += lasts.sum { |table, read| read - firsts.fetch(table) }
            next
          end
          reread += lasts.sum { |table, read| read - firsts.fetch(table) }
          assert_equal whole.to_json, file.to_json
          break
        end
        assert_operator reread, :<=, once.values.sum + stopped * batch
      end
    end
  end

  # A place a scan of other features, columns, parents, or rows kept is
  # refused by what differs.
  def test_a_place_another_scan_kept_is_refused
    Dir.mktmpdir("rowshape") do |dir|
      path = File.join(dir, "prod.json.checkpoint")
      Rowshape.scan([Member], checkpoint: Rowshape::Checkpoint.new(path))
      error = assert_raises(Rowshape::Error) { Rowshape.scan([Member], rule: false, checkpoint: Rowshape::Checkpoint.new(path)) }
      assert_equal "#{path}/members.json is the place of a scan of other features; delete #{path} to scan again", error.message
      error = assert_raises(Rowshape::Error) { Rowshape.scan([Member], from: 3, checkpoint: Rowshape::Checkpoint.new(path)) }
      assert_equal "#{path}/members.json is the place of a scan of other from; delete #{path} to scan again", error.message
      # A scan begun to hide its counts and resumed without the switch
      # would write the counts the person chose to hide.
      error = assert_raises(Rowshape::Error) { Rowshape.scan([Member], counts: :hidden, checkpoint: Rowshape::Checkpoint.new(path)) }
      assert_equal "#{path}/members.json is the place of a scan of other counts; delete #{path} to scan again", error.message
      Rowshape.scan([Loan], checkpoint: Rowshape::Checkpoint.new(path))
      [{parents: false}, {parent_columns: ["loans.member.deleted_at"]}].each do |other|
        error = assert_raises(Rowshape::Error) { Rowshape.scan([Loan], **other, checkpoint: Rowshape::Checkpoint.new(path)) }
        assert_equal "#{path}/loans.json is the place of a scan of other parents; delete #{path} to scan again", error.message
      end
      # The place of a scan run before the code listed a closed member: the
      # features are the same, and the classes of member.status are not.
      kept = File.join(path, "loans.json")
      File.write(kept, File.read(kept).sub(%("listed":["active","closed"]), %("listed":["active"])))
      error = assert_raises(Rowshape::Error) { Rowshape.scan([Loan], checkpoint: Rowshape::Checkpoint.new(path)) }
      assert_equal "#{path}/loans.json is the place of a scan of other parents; delete #{path} to scan again", error.message
    end
  end

  # A place is kept at most once in every seconds for each table, and
  # always when the table is done.
  def test_a_place_is_kept_at_most_once_in_every_seconds
    Dir.mktmpdir("rowshape") do |dir|
      times = [0.0, 0.5, 1.0, 1.2, 1.3]
      checkpoint = Rowshape::Checkpoint.new(File.join(dir, "c"), every: 1.0, clock: -> { times.shift || raise("the clock ran out") })
      scan = {"features" => ["name"]}
      kept = [1, 2, 3, 4].map do |read|
        checkpoint.keep("members", scan, Rowshape::Checkpoint::Place.new(last: [read], read:, done: false, counts: {}, written: nil, constraints: nil))
        checkpoint.place("members", scan).read
      end
      checkpoint.keep("members", scan, Rowshape::Checkpoint::Place.new(last: nil, read: 5, done: true, counts: {["a"] => 5}, written: nil, constraints: nil))
      assert_equal [[1, 1, 3, 3], 5, {["a"] => 5}], [kept, checkpoint.place("members", scan).read, checkpoint.place("members", scan).counts]
    end
  end

  # Each table's place is a file of its own, named so that no two names
  # share one.
  def test_each_table_has_a_file_of_its_own
    Dir.mktmpdir("rowshape") do |dir|
      checkpoint = Rowshape::Checkpoint.new(File.join(dir, "c"))
      names = ["a b", "a%20b", "public.loans", "本"]
      names.each_with_index { |name, read| checkpoint.keep(name, {}, Rowshape::Checkpoint::Place.new(last: [name], read:, done: true, counts: {}, written: nil, constraints: nil)) }
      assert_equal [0, 1, 2, 3], names.map { checkpoint.place(_1, {}).read }
      assert_equal %w[a%20b.json a%2520b.json public.loans.json %E6%9C%AC.json].sort, Dir.children(File.join(dir, "c")).sort
    end
  end
end
