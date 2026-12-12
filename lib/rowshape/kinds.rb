# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # The classes a column's value falls into, one entry per column kind. Each
  # entry owns both directions: classify reads a stored value into a class,
  # and build makes a value of a class from a stream of choices. The smallest
  # value of a class is build with every choice at its least, and the
  # hegeltest generator is build with every choice drawn, so a value from
  # either falls back into its class by the code that defined the class.
  #
  # Each entry also says which classes its column admits: the closed set
  # classify can give, written beside it, so a file that holds any other
  # text in a class is refused when it is read (Grammar). And it says
  # which of its classes mean the same values where two versions of the
  # code declare the column of one kind differently (Comparison): a class
  # that names a bound means another range where the bound moved.
  module Kinds
    # @rbs!
    #   interface _Choices
    #     def integer: (Integer low, Integer high) -> Integer
    #     def pick: [T] (Array[T] list) -> T
    #   end
    #
    #   interface _Entry
    #     def classify: (Column column, untyped raw) -> String
    #     def admits?: (Column column, String klass) -> bool
    #     def comparable?: (Column ours, Column theirs, String klass) -> bool
    #     def build: (Column column, String klass, _Choices choose) -> untyped
    #   end

    NIL = "nil" #: String
    SET = "set" #: String

    # The open end of a band stops at the range of a 4-byte integer, the
    # smallest integer column ActiveRecord makes, so a drawn value fits the
    # column it is drawn for.
    LOW = -2**31 #: Integer
    HIGH = 2**31 - 1 #: Integer

    # The choice a shrink ends at: the integer nearest zero, the first of a
    # list. Hegel shrinks its draws toward the same choices.
    module Least
      # @rbs low: Integer
      # @rbs high: Integer
      # @rbs return: Integer
      def self.integer(low, high) = 0.clamp(low, high)

      #: [T] (Array[T] list) -> T
      def self.pick(list) = list.fetch(0)
    end

    # A value that means nothing outside the database: the id of another row.
    module Reference
      # @rbs column: Column
      # @rbs raw: untyped
      # @rbs return: String
      def self.classify(column, raw) = SET

      # @rbs column: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.admits?(column, klass) = klass == SET

      # @rbs ours: Column
      # @rbs theirs: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.comparable?(ours, theirs, klass) = true

      # @rbs column: Column
      # @rbs klass: String
      # @rbs choose: _Choices
      # @rbs return: Integer
      def self.build(column, klass, choose) = choose.integer(1, HIGH)
    end

    # A date or a time: whether it is there, and whether it reads as a time.
    module Moment
      EPOCH = ::Time.utc(2000, 1, 1) #: ::Time
      # SQLite stores any value in a datetime column, and an import can
      # leave one that no reader takes for a time: a word, an empty
      # string, MySQL's zero date.
      NOT_TIME = "not time" #: String
      WORDS = ["x", "0000-00-00 00:00:00"].freeze #: Array[String]
      # The text ActiveRecord writes a time as, with no offset, which a
      # copy holds in nearly every time column. Date._parse reads any form,
      # at eight times the cost of reading this one by its positions, and
      # it was a third of the time of a scan without the rule.
      PLAIN = /\A\d{4}-\d\d-\d\d \d\d:\d\d:\d\d(?:\.\d{1,9})?\z/ #: Regexp

      # @rbs column: Column
      # @rbs raw: untyped
      # @rbs return: String
      def self.classify(column, raw) = of(at(raw))

      # The class of a stored value that is there, from the instant it
      # stands for, so a row that reads a time once for its orders reads
      # it once for its class too.
      # @rbs time: ::Time?
      # @rbs return: String
      def self.of(time) = time ? SET : NOT_TIME

      # @rbs column: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.admits?(column, klass) = [SET, NOT_TIME].include?(klass)

      # @rbs ours: Column
      # @rbs theirs: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.comparable?(ours, theirs, klass) = true

      # @rbs column: Column
      # @rbs klass: String
      # @rbs choose: _Choices
      # @rbs return: ::Time | String
      def self.build(column, klass, choose)
        return choose.pick(WORDS) if klass == NOT_TIME

        instant(choose)
      end

      # A time from 2000 on. Order builds the times of one row from it.
      # @rbs choose: _Choices
      # @rbs return: ::Time
      def self.instant(choose) = EPOCH + choose.integer(0, HIGH)

      # The instant a stored value stands for, or nil when it reads as no
      # time. A driver hands a time over as a Time, a Date, or the text the
      # database holds; text without an offset is UTC, as ActiveRecord
      # writes it, and a time of day falls on the first day of 2000, as
      # ActiveRecord reads one.
      # @rbs raw: untyped
      # @rbs return: ::Time?
      def self.at(raw)
        case raw
        when ::String then parse(raw)
        when ::Date
          # Date#to_date returns self. A DateTime is also a Date, but
          # converting it to a date would discard its clock and offset.
          return raw.to_time unless raw.to_date.equal?(raw)

          ::Time.utc(raw.year, raw.month, raw.day)
        else raw.respond_to?(:to_time) ? raw.to_time : nil
        end
      end

      # @rbs text: String
      # @rbs return: ::Time?
      def self.parse(text)
        return plain(text) if text.match?(PLAIN)

        parts = ::Date._parse(text)
        parts = {year: 2000, mon: 1, mday: 1, **parts} if parts.slice(:year, :mon, :mday).empty? && parts[:hour]
        year, month, mday = parts.fetch(:year, nil), parts.fetch(:mon, nil), parts.fetch(:mday, nil)
        # An absent zone means UTC. Date._parse gives an explicit nil
        # offset for a zone it does not recognize.
        offset = parts.fetch(:offset, 0) #: Integer?
        return unless year && month && mday && offset

        second = parts.fetch(:sec, 0) + parts.fetch(:sec_fraction, 0)
        ::Time.utc(year, month, mday, parts.fetch(:hour, 0), parts.fetch(:min, 0), second) - offset
      rescue ArgumentError, RangeError
        # Date._parse refuses text over 128 characters, and Time.utc a
        # month or a day out of range, such as the zero date's.
        nil
      end

      # The instant of PLAIN text: the parts Date._parse finds in it, given
      # to Time.utc as parse gives them, so the two agree on every text,
      # the ones Time.utc rolls over (the 30th of February) and refuses
      # (the zero date) alike. The fraction goes in as microseconds, an
      # integer where it has six digits or fewer, which Time.utc takes
      # faster than a Rational.
      # @rbs text: String
      # @rbs return: ::Time?
      def self.plain(text)
        fraction = text.byteslice(20..).to_s
        micro = fraction.size <= 6 ? fraction.ljust(6, "0").to_i : Rational(fraction.ljust(9, "0").to_i, 1000)
        ::Time.utc(text.byteslice(0, 4).to_i, text.byteslice(5, 2).to_i, text.byteslice(8, 2).to_i, text.byteslice(11, 2).to_i, text.byteslice(14, 2).to_i, text.byteslice(17, 2).to_i, micro)
      rescue ArgumentError, RangeError
        nil
      end
    end

    # A driver hands a boolean over as true, 1, or "t" before ActiveRecord
    # casts it, so the stored value is read the way ActiveModel reads it.
    module Flag
      FALSE = [false, 0, "0", "f", "F", "false", "FALSE", "off", "OFF"].freeze #: Array[untyped]

      # @rbs column: Column
      # @rbs raw: untyped
      # @rbs return: String
      def self.classify(column, raw) = FALSE.include?(raw) ? "false" : "true"

      # @rbs column: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.admits?(column, klass) = %w[true false].include?(klass)

      # @rbs ours: Column
      # @rbs theirs: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.comparable?(ours, theirs, klass) = true

      # @rbs column: Column
      # @rbs klass: String
      # @rbs choose: _Choices
      # @rbs return: bool
      def self.build(column, klass, choose) = klass == "true"
    end

    # An integer against the bounds its validators declare, or against 0, 1,
    # and 2 when it has none.
    module Number
      # SQLite stores any value in an integer column, and such a row is one
      # an older import may have left.
      NOT_INTEGER = "not integer" #: String
      WORDS = ["x", "1.5", "one"].freeze #: Array[String]

      # @rbs column: Column
      # @rbs raw: untyped
      # @rbs return: String
      def self.classify(column, raw)
        value = raw.is_a?(::Integer) ? raw : Integer(raw.to_s, exception: false)
        return NOT_INTEGER unless value

        min, max = column.min, column.max
        return "<min" if min && value < min
        return ">max" if max && value > max
        return "min" if min && value == min
        return "max" if max && value == max
        return "in" if min || max

        return "neg" if value.negative?

        value < 2 ? value.to_s : "2+"
      end

      # A class names a bound only when the column has one, and the bands
      # of 0, 1, and 2 only when it has none.
      # @rbs column: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.admits?(column, klass)
        min, max = column.min, column.max
        bands = min || max ? [("<min" if min), ("min" if min), "in", ("max" if max), (">max" if max)].compact : %w[neg 0 1 2+]
        klass == NOT_INTEGER || bands.include?(klass)
      end

      # Every band but not integer is drawn from the bounds, so it means
      # other numbers where they moved.
      # @rbs ours: Column
      # @rbs theirs: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.comparable?(ours, theirs, klass) = klass == NOT_INTEGER || (ours.min == theirs.min && ours.max == theirs.max)

      # @rbs column: Column
      # @rbs klass: String
      # @rbs choose: _Choices
      # @rbs return: Integer | String
      def self.build(column, klass, choose)
        return choose.pick(WORDS) if klass == NOT_INTEGER

        low, high = band(column, klass)
        choose.integer(low, high)
      end

      # @rbs column: Column
      # @rbs klass: String
      # @rbs return: [Integer, Integer]
      def self.band(column, klass)
        min, max = column.min, column.max
        case klass
        when "<min"
          top = bound(min, column, klass) - 1
          [[LOW, top].min, top]
        when ">max"
          bottom = bound(max, column, klass) + 1
          [bottom, [HIGH, bottom].max]
        when "min" then exactly(bound(min, column, klass))
        when "max" then exactly(bound(max, column, klass))
        when "in"
          [min ? min + 1 : [LOW, bound(max, column, klass) - 1].min, max ? max - 1 : [HIGH, bound(min, column, klass) + 1].max]
        when "neg" then [LOW, -1]
        when "2+" then [2, HIGH]
        else exactly(Kinds.whole(klass, column))
        end
      end

      # @rbs value: Integer
      # @rbs return: [Integer, Integer]
      def self.exactly(value) = [value, value]

      # A class names a bound only when the column has it. A file edited by
      # hand can break that, and the error names the column.
      # @rbs value: Integer?
      # @rbs column: Column
      # @rbs klass: String
      # @rbs return: Integer
      def self.bound(value, column, klass)
        value || raise(Error, "#{column.name} has no bound for #{klass}")
      end
    end

    # A string by its length band, the kinds of character it holds, and
    # whether whitespace pads it. A value is never a class: two names of six
    # members would put the names in the file.
    module Text
      CHARACTERS = {
        "space" => /\s/,
        "digit" => /[0-9]/,
        "ascii" => %r{[!-/:-~]},
        "ja" => /[\p{Hiragana}\p{Katakana}\p{Han}ー]/
      }.freeze #: Hash[String, Regexp]

      # Each kind, in the order a class lists them, with a pattern that
      # finds a character of it. The kinds share no character, so a string
      # holds a kind when its pattern matches anywhere: one pass in C per
      # kind, where a lookup per character made the class of a string 7 in
      # 100 of a scan without the rule. other is every character the others
      # leave, built from their own classes.
      FIND = CHARACTERS.merge(
        "other" => Regexp.new("[^#{CHARACTERS.values.map { _1.source.delete_prefix("[").delete_suffix("]") }.join}]")
      ).sort.to_h.freeze #: Hash[String, Regexp]

      # The first character of each alphabet is the smallest of its kind.
      ALPHABET = {
        "space" => [" ", "\t", "\n"],
        "digit" => ("0".."9").to_a,
        "ascii" => [*"a".."z", *"A".."Z", *%w[! " # $ % & ' ( ) * + , - . / : ; < = > ? @ [ \\ ] ^ _ ` { | } ~]],
        "ja" => "あいうえおかきくけこアイウエオー日本語漢字".chars,
        "other" => "éüñßΩЖ한".chars
      }.freeze #: Hash[String, Array[String]]

      # How far past its least length a drawn string can run when the band
      # has no upper end.
      SPAN = 32 #: Integer
      # How many characters a built string chooses. A longer string repeats
      # them: a class says only which kinds of character a string holds, and
      # a choice per character would make the number of choices depend on
      # the length, which is itself a choice.
      PICKS = 4 #: Integer
      # One choice names a kind of the class and a character of that kind:
      # the kind by its remainder, the character by what is left. Enough for
      # every character of the longest alphabet under each of the kinds but
      # space.
      CHOICES = (ALPHABET.size - 1) * ALPHABET.values.map(&:size).max #: Integer
      SHAPE = /\Alen (?<band>\S+) \[(?<kinds>[^\]]*)\](?<pad> pad)?\z/ #: Regexp
      NOT_UTF8 = "not utf-8" #: String

      # @rbs column: Column
      # @rbs raw: untyped
      # @rbs return: String
      def self.classify(column, raw)
        text = raw.to_s
        text = text.dup.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
        # A string that is not UTF-8 would stop the scan at the first
        # character test, and a broken import is a shape worth keeping.
        return NOT_UTF8 unless text.valid_encoding?
        return "empty" if text.empty?

        max = column.max_length
        length = max && text.length > max ? ">#{max}" : (text.length == 1 ? "1" : "2+")
        stripped = text.strip
        kinds = FIND.filter_map { |kind, pattern| kind if stripped.match?(pattern) }
        "len #{length} [#{kinds.join(" ")}]#{" pad" if text != stripped}"
      end

      # A class is admitted only as classify writes it: a band the column
      # can have, the kinds in FIND's order, each once, one space apart.
      # @rbs column: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.admits?(column, klass)
        return true if [NOT_UTF8, "empty"].include?(klass)

        match = SHAPE.match(klass) or return false
        band, kinds = match[:band].to_s, match[:kinds].to_s.split(" ")
        bands = ["1", "2+", *(">#{column.max_length}" if column.max_length)]
        bands.include?(band) && kinds == FIND.keys & kinds && klass == "len #{band} [#{kinds.join(" ")}]#{match[:pad]}"
      end

      # A length band runs up to the length limit, so it holds other
      # strings where the limit moved.
      # @rbs ours: Column
      # @rbs theirs: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.comparable?(ours, theirs, klass) = [NOT_UTF8, "empty"].include?(klass) || ours.max_length == theirs.max_length

      # Every choice at its least gives the shortest string of the class:
      # one character of each kind, one inner space between two of them,
      # and one trailing space for a pad.
      #
      # The class alone decides which choices are made, and with which
      # bounds: a choice whose bound came from an earlier one, such as the
      # pad's share of a drawn length, is made against a fixed bound and
      # cut to fit. Hegel shrinks a failure by changing earlier choices,
      # and a change that moved every later choice to another place made
      # most of its attempts read past the end of the choices it had.
      # @rbs column: Column
      # @rbs klass: String
      # @rbs choose: _Choices
      # @rbs return: String
      def self.build(column, klass, choose)
        return "" if klass == "empty"
        return "\xFF".dup.force_encoding(Encoding::UTF_8) * choose.integer(1, SPAN) if klass == NOT_UTF8

        match = SHAPE.match(klass) or raise Error, "#{column.name} has no string class #{klass}"
        band, kinds, pad = match[:band].to_s, match[:kinds].to_s.split, !match[:pad].nil?
        visible = kinds - ["space"]
        inner = kinds.include?("space")
        twice = inner && visible.size == 1
        least = visible.empty? ? 1 : visible.size + (twice ? 2 : (inner ? 1 : 0)) + (pad ? 1 : 0)
        low, high = lengths(band, least, column)
        raise Error, "no value of #{column.name} is #{klass}" if low > high

        length = choose.integer(low, high)
        more_pad = pad ? choose.integer(0, SPAN) : 0
        more_gap = inner ? choose.integer(0, SPAN) : 0
        lead = pad ? choose.integer(0, SPAN) : 0
        # The characters are integers, not picks, so half of them take the
        # least, as a length does. Through picks, the README's failing
        # property shrank to a member with two loans, one of which did not
        # fail; through integers, to the one loan that fails.
        spaces = ALPHABET.fetch("space")
        space = spaces.fetch(choose.integer(0, spaces.size - 1))
        return space * length if visible.empty?

        picks = Array.new(PICKS) { choose.integer(0, CHOICES - 1) }
        # The length past the least goes to the pad, then to the inner
        # space, then to more characters of the kinds the class holds.
        spare = length - least
        more_pad = more_pad.clamp(0, spare)
        spare -= more_pad
        more_gap = more_gap.clamp(0, spare)
        spare -= more_gap
        pads = pad ? 1 + more_pad : 0
        gaps = inner ? 1 + more_gap : 0
        lead = lead.clamp(0, pads)
        forced = visible + (twice ? visible : [])
        chars = Array.new(forced.size + spare) do |at|
          pick = picks.fetch(at % PICKS)
          kind = forced.fetch(at) { visible.fetch(pick % visible.size) }
          alphabet = ALPHABET.fetch(kind)
          alphabet.fetch(pick / visible.size % alphabet.size)
        end
        space * lead + chars.fetch(0) + space * gaps + chars.drop(1).join + space * (pads - lead)
      end

      # @rbs band: String
      # @rbs least: Integer
      # @rbs column: Column
      # @rbs return: [Integer, Integer]
      def self.lengths(band, least, column)
        case band
        when "1" then [[1, least].max, 1]
        when "2+"
          low = [2, least].max
          [low, column.max_length || low + SPAN]
        else
          low = [Kinds.whole(band.delete_prefix(">"), column) + 1, least].max
          [low, low + SPAN]
        end
      end
    end

    # A string or integer column whose values the code lists (an enum, an
    # inclusion validator). Only here does a value become a class, and only
    # a value the code declares. The class is the value the database holds,
    # so an integer enum's class is =1, not the name the code reads it as:
    # a string enum's class is its stored value too, and the stored value
    # is what a row is built with.
    module Listed
      NOT_LISTED = "not listed" #: String
      LETTERS = [*"a".."z"].freeze #: Array[String]
      # The longest word a built unlisted value has.
      WORD = 8 #: Integer

      # An integer column that holds text, as SQLite lets an import leave,
      # is not integer, as an integer column of no list is.
      # @rbs column: Column
      # @rbs raw: untyped
      # @rbs return: String
      def self.classify(column, raw)
        if column.kind == :integer
          raw = raw.is_a?(::Integer) ? raw : Integer(raw.to_s, exception: false)
          return Number::NOT_INTEGER unless raw
        end
        list(column).include?(raw.to_s) ? "=#{raw}" : NOT_LISTED
      end

      # =value only for a value the code lists: the one place a value of a
      # row is a class, and only because the code holds it already.
      # @rbs column: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.admits?(column, klass)
        return true if klass == NOT_LISTED || (column.kind == :integer && klass == Number::NOT_INTEGER)

        klass.start_with?("=") && list(column).include?(klass.delete_prefix("="))
      end

      # =value is the value on any list that holds it, and not listed is
      # every value the list leaves out, so it means the same only where
      # both lists hold the same values.
      # @rbs ours: Column
      # @rbs theirs: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.comparable?(ours, theirs, klass)
        return true if klass == Number::NOT_INTEGER
        return list(ours).to_set == list(theirs).to_set if klass == NOT_LISTED

        list(theirs).include?(klass.delete_prefix("="))
      end

      # @rbs column: Column
      # @rbs klass: String
      # @rbs choose: _Choices
      # @rbs return: String | Integer
      def self.build(column, klass, choose)
        integer = column.kind == :integer
        if klass.start_with?("=")
          value = klass.delete_prefix("=")
          return integer ? Integer(value) : value
        end
        return unlisted_integer(column, klass, choose) if integer

        # Every letter is chosen, and the length cuts them, so the length
        # decides no choice that comes after it.
        length = choose.integer(1, WORD)
        word = Array.new(WORD) { choose.pick(LETTERS) }.first(length).join
        word += "x" while list(column).include?(word)
        word
      end

      # An unlisted integer is the first one from a chosen one on that the
      # list leaves out, so the least is the least unlisted from 0.
      # @rbs column: Column
      # @rbs klass: String
      # @rbs choose: _Choices
      # @rbs return: String | Integer
      def self.unlisted_integer(column, klass, choose)
        return choose.pick(Number::WORDS) if klass == Number::NOT_INTEGER
        raise Error, "#{column.name} has no class #{klass}" unless klass == NOT_LISTED

        value = choose.integer(LOW, HIGH)
        value += 1 while list(column).include?(value.to_s)
        value
      end

      # @rbs column: Column
      # @rbs return: Array[String]
      def self.list(column) = column.listed || []
    end

    # A JSON document by its type and, for an array or an object, a size
    # band. Never a value, and a key only where the scan was told to keep
    # them for that column: keys are names in one app and people's data,
    # such as a map keyed by email, in another, and only the app's people
    # can tell which. With keys kept, an object's class is its top-level
    # keys, sorted, each with its value's type, up to MANY keys.
    #
    # A driver hands JSON over as the text the database holds, and a row
    # handed to Model.instantiate can hold what JSON.parse gives, so both
    # are read. A built value is what JSON.parse gives, which the model
    # reads and writes alike, except a JSON string and null: they stay
    # JSON text, because a bare Ruby string reads as text and nil as no
    # value at all.
    module Json
      TYPES = %w[null bool number string array object].freeze #: Array[String]
      NOT_JSON = "not json" #: String
      WORDS = ["x", "{"].freeze #: Array[String]
      CONTAINER = /\A(?<type>array|object) (?<size>0|1|2\+)\z/ #: Regexp
      # More keys than this make an object a map more often than a record,
      # and a map's keys are its data.
      MANY = 12 #: Integer
      CAPPED = "object #{MANY + 1}+ keys" #: String
      # A key that reads as a name is written bare, any other as a JSON
      # string, so a key holding ", " or ":" cannot split the class.
      NAME = /\A[A-Za-z_][A-Za-z0-9_]*\z/ #: Regexp
      ENTRY = /(?:"(?:[^"\\]|\\.)*"|[A-Za-z_][A-Za-z0-9_]*):(?:null|bool|number|string|array|object)/ #: Regexp
      KEYED = /\Aobject \{(?<entries>(?:#{ENTRY}(?:, #{ENTRY})*)?)\}\z/ #: Regexp
      # A built object's keys where the class names none.
      KEYS = [*"a".."z"].freeze #: Array[String]
      # How far past its least size a drawn container or string can run.
      SPAN = 4 #: Integer

      # @rbs column: Column
      # @rbs raw: untyped
      # @rbs return: String
      def self.classify(column, raw)
        value = raw.is_a?(::String) ? JSON.parse(raw) : raw
        case value
        when ::Hash
          return keyed(value) if column.keys

          "object #{band(value.size)}"
        when ::Array then "array #{band(value.size)}"
        else type(value) || NOT_JSON
        end
      rescue JSON::ParserError
        NOT_JSON
      end

      # @rbs size: Integer
      # @rbs return: String
      def self.band(size) = size < 2 ? size.to_s : "2+"

      # @rbs object: Hash[untyped, untyped]
      # @rbs return: String
      def self.keyed(object)
        return CAPPED if object.size > MANY

        entries = object.map { |key, value| [key.to_s, type(value)] }.sort_by(&:first)
        return NOT_JSON unless entries.all?(&:last)

        "object {#{entries.map { |key, type| "#{key.match?(NAME) ? key : JSON.generate(key)}:#{type}" }.join(", ")}}"
      end

      # An object's keys only where the column keeps them, and only as
      # keyed writes them: sorted, each once, a name bare and any other key
      # as a JSON string, so no text can pass for a key that is not one.
      # @rbs column: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.admits?(column, klass)
        return true if klass == NOT_JSON || TYPES.first(4).include?(klass)

        container = CONTAINER.match(klass)
        return container[:type] == "array" || !column.keys if container
        return false unless column.keys
        return true if klass == CAPPED

        entries = entries(klass) or return false
        keys = entries.map(&:first)
        written = entries.map { |key, type| "#{key.match?(NAME) ? key : JSON.generate(key)}:#{type}" }
        keys.size <= MANY && keys == keys.sort && klass == "object {#{written.join(", ")}}"
      rescue JSON::ParserError
        false
      end

      # An object's class names its keys on one side and its size on the
      # other where only one side keeps them.
      # @rbs ours: Column
      # @rbs theirs: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.comparable?(ours, theirs, klass) = !klass.start_with?("object") || ours.keys == theirs.keys

      # The keys of a keyed class, each with its value's type, or nil for
      # any other class.
      # @rbs klass: String
      # @rbs return: Array[[String, String]]?
      def self.entries(klass)
        match = KEYED.match(klass) or return
        match[:entries].to_s.scan(ENTRY).map do |entry|
          key, _, type = entry.to_s.rpartition(":")
          [key.start_with?('"') ? JSON.parse(key).to_s : key, type]
        end
      end

      # @rbs column: Column
      # @rbs klass: String
      # @rbs choose: _Choices
      # @rbs return: untyped
      def self.build(column, klass, choose)
        case klass
        when NOT_JSON then choose.pick(WORDS)
        when "null" then "null"
        when "string" then JSON.generate(value("string", choose))
        when "bool", "number" then value(klass, choose)
        when CAPPED then object(items(MANY + 1, MANY + 1 + SPAN, choose))
        when KEYED then entries(klass).to_a.to_h { |key, type| [key, value(type, choose)] }
        else
          match = CONTAINER.match(klass) or raise Error, "#{column.name} has no JSON class #{klass}"
          size = match[:size] == "2+" ? 2 : Integer(match[:size])
          items = items(size, match[:size] == "2+" ? 2 + SPAN : size, choose)
          match[:type] == "array" ? items : object(items)
        end
      end

      # The items of a container of +low+ to +high+ items, each of a type
      # drawn from TYPES. Every item up to +high+ is chosen, and the size
      # cuts them, and an item's value is one choice whatever its type, so
      # neither the size nor a type decides a choice that comes after it.
      # @rbs low: Integer
      # @rbs high: Integer
      # @rbs choose: _Choices
      # @rbs return: Array[untyped]
      def self.items(low, high, choose)
        size = choose.integer(low, high)
        Array.new(high) { of(choose.pick(TYPES), choose.integer(LOW, HIGH)) }.first(size)
      end

      # An object of +items+ under the first keys, one key for each item.
      # @rbs items: Array[untyped]
      # @rbs return: Hash[String, untyped]
      def self.object(items) = KEYS.first(items.size).zip(items).to_h

      # The type of a value as JSON.parse gives it, or nil for a Ruby
      # object JSON has no type for.
      # @rbs value: untyped
      # @rbs return: String?
      def self.type(value)
        case value
        when nil then "null"
        when true, false then "bool"
        when ::Numeric then "number"
        when ::String then "string"
        when ::Array then "array"
        when ::Hash then "object"
        end
      end

      # A value of a type as JSON.parse gives it, from one choice.
      # @rbs type: String
      # @rbs choose: _Choices
      # @rbs return: untyped
      def self.value(type, choose) = of(type, choose.integer(LOW, HIGH))

      # The value of a type that +number+ stands for, so one choice makes a
      # value of any type: its parity a boolean, its digits a string of up
      # to SPAN letters, and 0 the least value of every type. An array or an
      # object inside another is empty: its type is all a class says of it.
      # @rbs type: String
      # @rbs number: Integer
      # @rbs return: untyped
      def self.of(type, number)
        case type
        when "bool" then number.odd?
        when "number" then number
        when "string"
          digits = number.abs.digits(KEYS.size)
          digits.first(number.abs % (SPAN + 1)).map { KEYS.fetch(_1) }.join
        when "array" then []
        when "object" then {}
        end
      end
    end

    # Any other type (a float, a decimal, binary). rowshape does not
    # know its values, so only whether it is there. Its smallest value is 0,
    # which a test replaces where the type needs another.
    module Opaque
      # @rbs column: Column
      # @rbs raw: untyped
      # @rbs return: String
      def self.classify(column, raw) = SET

      # @rbs column: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.admits?(column, klass) = klass == SET

      # @rbs ours: Column
      # @rbs theirs: Column
      # @rbs klass: String
      # @rbs return: bool
      def self.comparable?(ours, theirs, klass) = true

      # @rbs column: Column
      # @rbs klass: String
      # @rbs choose: _Choices
      # @rbs return: Integer
      def self.build(column, klass, choose) = 0
    end

    ENTRIES = {
      reference: Reference,
      time: Moment,
      boolean: Flag,
      integer: Number,
      string: Text,
      json: Json,
      other: Opaque
    }.freeze #: Hash[Symbol, _Entry]

    # @rbs column: Column
    # @rbs return: _Entry
    def self.entry(column) = column.listed ? Listed : ENTRIES.fetch(column.kind)

    # @rbs column: Column
    # @rbs raw: untyped
    # @rbs return: String
    def self.classify(column, raw) = raw.nil? ? NIL : entry(column).classify(column, raw)

    # Whether +klass+ is a class classify can give a value of +column+:
    # nil for any column, and one of its kind's classes.
    # @rbs column: Column
    # @rbs klass: String
    # @rbs return: bool
    def self.admits?(column, klass) = klass == NIL || entry(column).admits?(column, klass)

    # Whether +klass+, a class of +ours+, means the same values of
    # +theirs+, the column as other code declares it: nil always, and
    # another class only where both are of one kind and its entry says
    # the declarations that differ do not move it.
    # @rbs ours: Column
    # @rbs theirs: Column
    # @rbs klass: String
    # @rbs return: bool
    def self.comparable?(ours, theirs, klass)
      return true if klass == NIL

      # The kind and whether the code lists the values choose the entry.
      ours.kind == theirs.kind && ours.listed.nil? == theirs.listed.nil? && entry(ours).comparable?(ours, theirs, klass)
    end

    # @rbs column: Column
    # @rbs klass: String
    # @rbs choose: _Choices
    # @rbs return: untyped
    def self.build(column, klass, choose) = klass == NIL ? nil : entry(column).build(column, klass, choose)

    # @rbs column: Column
    # @rbs klass: String
    # @rbs return: untyped
    def self.smallest(column, klass) = build(column, klass, Least)

    # @rbs text: String
    # @rbs column: Column
    # @rbs return: Integer
    def self.whole(text, column)
      Integer(text, exception: false) || raise(Error, "#{column.name} has no class #{text}")
    end
  end
end
