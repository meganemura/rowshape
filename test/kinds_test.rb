# frozen_string_literal: true

require "test_helper"
require "rowshape/hegel"

class KindsTest < Minitest::Test
  def test_the_smallest_value_of_a_class_falls_back_into_it
    Hegel.test(test_cases: 500) do |tc|
      column = Draw.column(tc)
      klass = Rowshape::Kinds.classify(column, Draw.raw(tc, column))
      smallest = Rowshape::Kinds.smallest(column, klass)
      assert_equal klass, Rowshape::Kinds.classify(column, smallest), "#{column.inspect} smallest #{smallest.inspect}"
    end
  end

  def test_every_value_hegel_draws_for_a_class_falls_back_into_it
    Hegel.test(test_cases: 500) do |tc|
      column = Draw.column(tc)
      klass = Rowshape::Kinds.classify(column, Draw.raw(tc, column))
      value = tc.draw(Rowshape::Hegel.value(column, klass))
      assert_equal klass, Rowshape::Kinds.classify(column, value), "#{column.inspect} drew #{value.inspect}"
    end
  end

  # The class alone decides which choices a value makes, and with which
  # bounds, so a shrink that changes one choice leaves every later choice
  # in its place.
  def test_the_choices_a_value_makes_depend_on_its_class_alone
    Hegel.test(test_cases: 500) do |tc|
      column = Draw.column(tc)
      klass = Rowshape::Kinds.classify(column, Draw.raw(tc, column))
      least = Calls.new(Rowshape::Kinds::Least)
      Rowshape::Kinds.build(column, klass, least)
      drawn = tc.draw(Hegel::Generators.composite { |source| Calls.new(Rowshape::Hegel::Draws.new(source)).tap { Rowshape::Kinds.build(column, klass, _1) } })
      assert_equal least.calls, drawn.calls, "#{column.inspect} #{klass}"
    end
  end

  def test_string_classes
    name = column("name", :string, max_length: 40)
    assert_equal(
      ["empty", "len 1 [ascii]", "len 2+ [digit ja]", "len 2+ [ascii digit space]", "len >40 [ja]", "len 2+ [ja] pad", "len 1 [] pad", "len 2+ [ascii other]", "not utf-8"],
      ["", "a", "0あ", "Sora 2", "と" * 55, "あ ", " ", "a\0é", "\xFF"].map { Rowshape::Kinds.classify(name, _1) }
    )
  end

  def test_smallest_strings
    name = column("name", :string, max_length: 40)
    assert_equal(
      ["", "a", "0あ", "a 0", "あ" * 41, "あ ", " ", "aé"],
      ["empty", "len 1 [ascii]", "len 2+ [digit ja]", "len 2+ [ascii digit space]", "len >40 [ja]", "len 2+ [ja] pad", "len 1 [] pad", "len 2+ [ascii other]"]
        .map { Rowshape::Kinds.smallest(name, _1) }
    )
  end

  def test_integer_classes_and_their_smallest_values
    bounded = column("desks", :integer, min: 1, max: 20)
    open = column("version", :integer)
    assert_equal ["<min", "min", "in", "max", ">max", "nil", "not integer"], [-3, 1, 7, 20, 21, nil, "x"].map { Rowshape::Kinds.classify(bounded, _1) }
    assert_equal [0, 1, 2, 20, 21, nil, "x"], ["<min", "min", "in", "max", ">max", "nil", "not integer"].map { Rowshape::Kinds.smallest(bounded, _1) }
    assert_equal ["neg", "0", "1", "2+"], [-5, 0, 1, 9].map { Rowshape::Kinds.classify(open, _1) }
    assert_equal [-1, 0, 1, 2], ["neg", "0", "1", "2+"].map { Rowshape::Kinds.smallest(open, _1) }
  end

  def test_a_value_is_a_class_only_where_the_code_lists_it
    status = column("status", :string, listed: %w[open closed])
    assert_equal ["=open", "not listed", "nil"], ["open", "moved", nil].map { Rowshape::Kinds.classify(status, _1) }
    assert_equal "a", Rowshape::Kinds.smallest(status, "not listed")
    assert_equal "ax", Rowshape::Kinds.smallest(column("grade", :string, listed: %w[a b]), "not listed")
  end

  # An integer enum's class is the integer the database holds.
  def test_an_integer_the_code_lists_is_a_class_too
    state = column("state", :integer, listed: %w[0 1])
    assert_equal ["=0", "=1", "not listed", "not listed", "not integer", "nil"], [0, "1", 2, -7, "x", nil].map { Rowshape::Kinds.classify(state, _1) }
    assert_equal [0, 1, 2, "x"], ["=0", "=1", "not listed", "not integer"].map { Rowshape::Kinds.smallest(state, _1) }
  end

  def test_the_other_kinds
    assert_equal ["set", 1], [Rowshape::Kinds.classify(column("member_id", :reference), 812), Rowshape::Kinds.smallest(column("member_id", :reference), "set")]
    assert_equal Time.utc(2000, 1, 1), Rowshape::Kinds.smallest(column("opened_at", :time), "set")
    assert_equal ["true", "false", "true", "false"], [true, 0, "t", "f"].map { Rowshape::Kinds.classify(column("lost", :boolean), _1) }
    assert_equal ["set", 0], [Rowshape::Kinds.classify(column("price", :other), 1.5), Rowshape::Kinds.smallest(column("price", :other), "set")]
  end

  def test_a_date_is_midnight_utc_and_a_datetime_keeps_its_instant
    date = Rowshape::Kinds::Moment.at(Date.new(2026, 12, 2))
    assert_predicate date, :utc?
    assert_equal Time.utc(2026, 12, 2), date

    stamp = Time.iso8601("2026-12-02T00:03:04.123456789+09:00").to_datetime
    assert_equal Time.iso8601("2026-12-01T15:03:04.123456789Z"), Rowshape::Kinds::Moment.at(stamp)

    Hegel.test(test_cases: 100) do |tc|
      offset = tc.draw(integers(min_value: -720, max_value: 840)) * 60
      nanos = tc.draw(integers(min_value: 0, max_value: 999_999_999))
      instant = Time.utc(2026, 12, 2) + Rational(nanos, 1_000_000_000)
      assert_equal instant, Rowshape::Kinds::Moment.at(instant.getlocal(offset).to_datetime)
    end
  end

  def test_a_stored_value_that_reads_as_no_time_has_a_class_of_its_own
    opened = column("opened_at", :time)
    assert_equal(
      ["set", "set", "set", "set", "set", "not time", "not time", "not time", "not time"],
      ["2026-12-10 14:45:01.123456", "2026-12-10T14:45:01+09:00", "12:34:56", Time.utc(2026, 12, 10), Date.new(2026, 12, 10), "x", "", "0000-00-00 00:00:00", 7]
        .map { Rowshape::Kinds.classify(opened, _1) }
    )
    assert_equal "x", Rowshape::Kinds.smallest(opened, "not time")
  end

def test_json_classes_say_the_type_and_a_size_band_never_a_key_or_a_value
  data = column("preferences", :json)
  assert_equal(
    ["null", "bool", "number", "string", "array 0", "array 1", "array 2+", "object 0", "object 1", "object 2+", "object 1", "not json", "not json"],
    ["null", "true", "1.5", '"ja"', "[]", "[{}]", "[1,2,3]", "{}", '{"email@example.com":1}', '{"a":1,"b":2}', {"a" => [1]}, "ja", ""].map { Rowshape::Kinds.classify(data, _1) }
  )
end

# The smallest JSON of each class. A string and null stay JSON text: a
# bare Ruby string in a row is JSON text, and nil is no value at all.
def test_smallest_json
  data = column("preferences", :json)
  assert_equal(
    ["null", false, 0, '""', [], [nil], [nil, nil], {}, {"a" => nil}, {"a" => nil, "b" => nil}, "x"],
    ["null", "bool", "number", "string", "array 0", "array 1", "array 2+", "object 0", "object 1", "object 2+", "not json"].map { Rowshape::Kinds.smallest(data, _1) }
  )
end

  # Keys only where the scan was told to keep them: sorted, each with its
  # value's type, quoted when it does not read as a name, and no more than
  # twelve.
  def test_an_object_of_a_column_whose_keys_are_kept_is_its_keys
    data = column("preferences", :json, keys: true)
    many = JSON.generate((1..13).to_h { ["k#{_1}", _1] })
    assert_equal(
      ["object {language:string, newsletter:bool}", "object {}", 'object {"a b":array, "x:y":null}', "object 13+ keys", "array 1"],
      ['{"newsletter":true,"language":"ja"}', "{}", '{"x:y":null,"a b":[]}', many, "[{}]"].map { Rowshape::Kinds.classify(data, _1) }
    )
    assert_equal({"language" => "", "newsletter" => false}, Rowshape::Kinds.smallest(data, "object {language:string, newsletter:bool}"))
    assert_equal({"a b" => [], "x:y" => nil}, Rowshape::Kinds.smallest(data, 'object {"a b":array, "x:y":null}'))
    assert_equal [*"a".."m"], Rowshape::Kinds.smallest(data, "object 13+ keys").keys
  end

  # A time as ActiveRecord writes it is read by its positions, and gives
  # the instant Date._parse gives for the same text with a zero offset,
  # which takes the general path: every part to Time.utc, which rolls the
  # 30th of February over and refuses a 13th month.
  def test_a_time_as_active_record_writes_it_reads_as_any_other_text_does
    Hegel.test(test_cases: 1000) do |tc|
      parts = [tc.draw(integers(min_value: 0, max_value: 9999)), *Array.new(5) { tc.draw(one_of(integers(min_value: 0, max_value: 99), integers(min_value: 0, max_value: 61))) }]
      fraction = tc.draw(arrays(integers(min_value: 0, max_value: 9), max_size: 9)).join
      text = format("%04d-%02d-%02d %02d:%02d:%02d", *parts) + (fraction.empty? ? "" : ".#{fraction}")
      assert_match Rowshape::Kinds::Moment::PLAIN, text
      # In a list, because Minitest refuses to compare nil with assert_equal.
      assert_equal [Rowshape::Kinds::Moment.at("#{text}+00:00")], [Rowshape::Kinds::Moment.at(text)], text
    end
  end

  # The kinds of a string are those of its characters, each the first kind
  # whose characters it is one of, and other when it is none.
  def test_a_string_holds_the_kinds_of_its_characters
    Hegel.test(test_cases: 1000) do |tc|
      text = Draw.string(tc).dup.force_encoding(Encoding::UTF_8)
      next unless text.valid_encoding? && !text.strip.empty?

      kinds = text.strip.each_char.map { |char| Rowshape::Kinds::Text::CHARACTERS.find { |_, pattern| char.match?(pattern) }&.first || "other" }.uniq.sort
      assert_equal "[#{kinds.join(" ")}]", Rowshape::Kinds.classify(column("name", :string), text)[/\[.*\]/], text.inspect
    end
  end

  def test_a_class_the_column_cannot_hold_names_the_column
    error = assert_raises(Rowshape::Error) { Rowshape::Kinds.smallest(column("desks", :integer), "<min") }
    assert_equal "desks has no bound for <min", error.message
  end
end
