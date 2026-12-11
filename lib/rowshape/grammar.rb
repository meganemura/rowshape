# rbs_inline: enabled
# frozen_string_literal: true

require "json"

module Rowshape
  # The closed grammar of a shape file: what each string in it may be.
  # Every string is one of three things:
  #
  # 1. a word of rowshape's own: a kind, a class such as "nil", "set", or
  #    "len 2+ [ascii]", an order, a count band, a parent's class;
  # 2. a name the code declares: a table, a column, an association, the
  #    class of an exception the rule raised or that stopped a table's
  #    read, or the type of a validation error;
  # 3. one of the two declared exceptions: a value the code lists for a
  #    column (=value), and a key of a JSON column the scan was told to
  #    keep.
  #
  # check holds a census to it as a file is read, so a class that holds
  # any other text, a value of a row, is refused with its table, its
  # feature, and the text. audit lists every string of kinds 2 and 3, so a
  # person reads in a minute what a file would tell: a name the code made
  # from data, or a key that is a person's, is there to see. The grammar
  # is pure: it reads the file alone.
  module Grammar
    # A class name as Ruby spells a constant path.
    CONSTANT = /\A[A-Z][A-Za-z0-9_]*(?:::[A-Z][A-Za-z0-9_]*)*\z/ #: Regexp
    # An error type as the code writes a Symbol: a word, not a message.
    IDENTIFIER = /\A[A-Za-z_][A-Za-z0-9_]*[?!]?\z/ #: Regexp
    # A string audit prints as it is; any other it prints as JSON, so a
    # space, a comma, or a line break in it shows.
    BARE = /\A[A-Za-z0-9_.:+\-]+\z/ #: Regexp

    # The name of +klass+, or of the first class it descends from that has
    # one. A class made with Class.new has none, and its inspect holds an
    # address, which no file should.
    # @rbs klass: Class
    # @rbs return: String
    def self.named(klass)
      named = klass.ancestors.find { _1.is_a?(Class) && _1.name.to_s.match?(CONSTANT) }
      named&.name || "Exception"
    end

    # Each feature a shape of +table+ holds but the rule, with the classes
    # it admits. The first of two features of one name wins, as a shape
    # cannot hold both.
    # @rbs table: Table
    # @rbs return: Hash[String, ^(String) -> bool]
    def self.features(table)
      features = {} #: Hash[String, ^(String) -> bool]
      table.columns.each { |column| features[column.name] ||= ->(klass) { Kinds.admits?(column, klass) } }
      table.orders.each_key { features[_1] ||= ->(klass) { Order::CLASSES.include?(klass) } }
      table.children.each { features[Count.name(_1)] ||= ->(klass) { Count::CLASSES.include?(klass) } }
      table.parents.each { |parent| parent.names.each { |name| features[name] ||= ->(klass) { parent.admits?(name, klass) } } }
      features
    end

    # Refuses +census+, read from a file of +scan+, when a shape holds a
    # feature its table does not name, lacks one it names, holds a class
    # the feature does not admit, or holds a count the file would not
    # write. A table read with the rule holds it in every shape or in
    # none: a table read through a model the scan made has no rule.
    # @rbs census: Census
    # @rbs scan: Scan
    # @rbs return: void
    def self.check(census, scan)
      table = census.table
      name = table.name
      raise Error, "#{name} counts children, and the scan counted none" if !scan.children && !table.children.empty?
      raise Error, "#{name} reads parents, and the scan read none" if !scan.parents && !table.parents.empty?

      features = features(table)
      rule = scan.rule && !features.key?(Feature::RULE)
      ruled = nil #: bool?
      census.counts.each_with_index do |(shape, count), at|
        where = "#{name} shape #{at + 1}"
        check_count(where, count, scan)
        names = shape.features.map(&:column)
        twice = names.find { names.count(_1) > 1 }
        raise Error, "#{where} holds #{JSON.generate(twice)} twice" if twice

        held = rule && names.include?(Feature::RULE)
        ruled = held if ruled.nil?
        raise Error, "#{where} #{held ? "holds" : "lacks"} the rule, and #{name} shape 1 #{ruled ? "holds" : "lacks"} it" if held != ruled

        shape.features.each do |feature|
          admits = features[feature.column] || (->(klass) { Features::Rule.admits?(table, klass) } if held && feature.column == Feature::RULE)
          raise Error, "#{where} holds #{JSON.generate(feature.column)}, which no column, order, count, or parent of #{name} names" unless admits
          raise Error, "#{name} #{feature.column} has no class #{JSON.generate(feature.klass)}" unless admits.call(feature.klass)
        end
        missing = features.keys.find { !names.include?(_1) }
        raise Error, "#{where} lacks #{JSON.generate(missing)}" if missing
      end
    end

    # A banded file writes a count under ShapeFile::FLOOR as 1, and a file
    # that hides its counts writes each as 1, so any other count says more
    # of the rows than the file may.
    # @rbs where: String
    # @rbs count: Integer
    # @rbs scan: Scan
    # @rbs return: void
    def self.check_count(where, count, scan)
      if scan.hidden?
        raise Error, "#{where} has count #{count}, and a file that hides its counts writes each as 1" unless count == 1
      elsif count != 1 && count < ShapeFile::FLOOR
        raise Error, "#{where} has count #{count}, and a file writes a count under #{ShapeFile::FLOOR} as 1"
      end
    end

    # Every string of +file+ that is no word of rowshape's own, one line
    # per group: the names the code declares (tables, columns, associations,
    # error types, exceptions), then the values each column lists, then
    # the keys of each JSON column. Each line is the group, the number of
    # distinct strings, and the strings, sorted.
    # @rbs file: ShapeFile
    # @rbs return: Array[String]
    def self.audit(file)
      groups = Hash.new { |hash, key| hash[key] = [] } #: Hash[String, Array[String]]
      groups["tables"].concat(file.tables.keys + file.unread.keys)
      groups["exceptions"].concat(file.unread.values)
      file.tables.sort.each do |name, census|
        table = census.table
        groups["columns #{name}"].concat(table.columns.map(&:name) + table.parents.flat_map(&:reads))
        groups["associations #{name}"].concat(table.children + table.parents.map(&:name))
        table.parents.each { |parent| groups["columns #{name}.#{parent.name}"].concat(parent.columns.map(&:name)) }
        declared = table.columns.to_h { ["#{name}.#{_1.name}", _1] }
        table.parents.each { |parent| parent.columns.each { declared["#{name}.#{parent.state(_1)}"] = _1 } }
        declared.each { |path, column| groups["listed #{path}"].concat(column.listed || []) }
        census.counts.each_key { |shape| audit_shape(groups, table, shape) }
      end
      order = %w[tables columns associations errors exceptions listed keys]
      groups.reject { |_, strings| strings.empty? }.sort_by { |group, _| [order.index(group.split.first) || order.size, group] }.map do |group, strings|
        distinct = strings.uniq.sort
        "#{group} #{distinct.size}: #{distinct.map { _1.match?(BARE) ? _1 : JSON.generate(_1) }.join(", ")}"
      end
    end

    # The error types and exceptions a shape's rule names, and the keys of
    # each JSON column it holds.
    # @rbs groups: Hash[String, Array[String]]
    # @rbs table: Table
    # @rbs shape: Shape
    # @rbs return: void
    def self.audit_shape(groups, table, shape)
      shape.features.each do |feature|
        column = table.column(feature.column)
        klass = feature.klass
        if column.nil? && feature.column == Feature::RULE
          if klass.start_with?(Features::Rule::RAISED)
            groups["exceptions"] << klass.delete_prefix(Features::Rule::RAISED)
          elsif klass != Features::Rule::OK
            groups["errors #{table.name}"].concat(klass.split(",").map { _1.rpartition(":").last } - [Features::Rule::INVALID])
          end
        elsif column&.keys
          groups["keys #{table.name}.#{column.name}"].concat(Kinds::Json.entries(klass).to_a.map(&:first))
        end
      end
    end
  end
end
