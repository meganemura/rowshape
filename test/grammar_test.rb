# frozen_string_literal: true

require "test_helper"

# The closed grammar of a shape file: every file a scan writes is read
# back whole, and a file whose class holds any other text is refused.
class GrammarTest < Minitest::Test
  # An error as ActiveModel gives one: the attribute and the type.
  Error = Struct.new(:attribute, :type)

  # A record as the rule reads one, with drawn errors, or a validation
  # that raises.
  class Record
    def initialize(errors, raises = nil)
      @errors = errors
      @raises = raises
    end

    def attributes_before_type_cast = {}

    def valid?
      raise @raises if @raises

      @errors.empty?
    end

    attr_reader :errors
  end

  # An exception class made with Class.new has no name, and one held in
  # a list is given none by the constant.
  ANONYMOUS = [Class.new(ArgumentError)].freeze

  TYPES = [:blank, :too_long, :greater_than_or_equal_to, :taken, :"admin is reserved", :"name?", "a message"].freeze
  RAISES = [nil, RuntimeError, ANONYMOUS.fetch(0), Class.new(ANONYMOUS.fetch(0))].freeze

  def floored(file)
    file.with(tables: file.tables.transform_values do |census|
      census.with(counts: census.counts.transform_values { file.band(_1) }, constraints: census.constraints.map { _1.broken ? _1.with(broken: file.band(_1.broken)) : _1 })
    end)
  end

  # The rule of a record whose errors and raise are drawn.
  def draw_rule(tc, table)
    attributes = table.columns.map(&:name) + ["base"]
    errors = tc.draw(arrays(tuples(sampled_from(attributes), sampled_from(TYPES)), max_size: 3)).map { Error.new(*_1) }
    raises = tc.draw(sampled_from(RAISES))
    Rowshape::Features::Rule.new(table).call([Record.new(errors, raises && raises.new("Mei"))]).fetch(0)
  end

  # The features a scan gives a row of +table+ whose stored values,
  # children, parent, and errors are drawn.
  def draw_shape(tc, table, rule, columns: true)
    raw = table.columns.to_h { [_1.name, Draw.raw(tc, _1)] }
    features = columns ? Rowshape::Features::Columns.new(table).of(raw) : []
    features += table.children.map { Rowshape::Feature.new(column: Rowshape::Count.name(_1), klass: Rowshape::Count.classify(tc.draw(integers(min_value: 0, max_value: 3)))) }
    table.parents.each do |parent|
      found = case tc.draw(integers(min_value: 0, max_value: 2))
      when 0 then parent.columns.to_h { [_1.name, Draw.raw(tc, _1)] }
      when 1 then Rowshape::Parent::Hidden.new(state: parent.columns.to_h { [_1.name, Draw.raw(tc, _1)] })
      else tc.draw(sampled_from([Rowshape::Parent::NONE, Rowshape::Parent::MISSING, Rowshape::Parent::UNKNOWN]))
      end
      features += Rowshape::Features.named(parent.names, parent.classify(found))
    end
    features += draw_rule(tc, table) if rule
    Rowshape::Shape.new(features:)
  end

  # A file as a scan of drawn rows writes it: columns of every kind with
  # their orders, child counts, parents with their states, and the rule,
  # as the drawn switches let the scan read them, or the rule alone, as
  # rowshape verdicts reads it, with drawn constraints.
  def draw_file(tc)
    verdicts = tc.draw(booleans)
    counts = tc.draw(sampled_from(%i[banded hidden]))
    scan = verdicts ? Rowshape::Scan::VERDICTS.with(counts:) : Rowshape::Scan.new(columns: true, rule: tc.draw(booleans), children: tc.draw(booleans), parents: tc.draw(booleans), counts:)
    tables = tc.draw(integers(min_value: 0, max_value: 3)).times.to_h do |at|
      columns = tc.draw(integers(min_value: 0, max_value: 4)).times.map { Draw.column(tc, "c#{_1}") }
      children = scan.children ? tc.draw(integers(min_value: 0, max_value: 2)).times.map { "k#{_1}" } : []
      parents = (scan.parents ? tc.draw(integers(min_value: 0, max_value: 2)) : 0).times.map do |number|
        typed = tc.draw(booleans)
        Rowshape::Parent.new(
          name: "p#{number}", foreign_key: "p#{number}_id", foreign_type: typed ? "p#{number}_type" : nil,
          columns: typed ? [] : tc.draw(integers(min_value: 0, max_value: 2)).times.map { Draw.column(tc, "s#{_1}") }
        )
      end
      table = Rowshape::Table.new(name: "t#{at}", columns:, children:, parents:)
      # A table read through a model the scan made has no rule.
      rule = scan.rule && tc.draw(booleans)
      shapes = tc.draw(integers(min_value: 0, max_value: 5)).times.map { draw_shape(tc, table, rule, columns: scan.columns) }
      counts = shapes.to_h { [_1, tc.draw(integers(min_value: 1, max_value: 100))] }
      constraints = verdicts ? draw_constraints(tc, table) : []
      [table.name, Rowshape::Census.new(table:, counts:, sample: tc.draw(optional(integers(min_value: 2, max_value: 100))), constraints:)]
    end
    unread = tc.draw(integers(min_value: 0, max_value: 2)).times.to_h { ["u#{_1}", Rowshape::Grammar.named(tc.draw(sampled_from(RAISES.compact)))] }
    Rowshape::ShapeFile.new(tables:, unread:, scan:)
  end

  # Constraints of every form, on the table's columns and on a column the
  # copy lacks, counted or not, sorted by name as a file holds them.
  def draw_constraints(tc, table)
    names = table.columns.map(&:name) + ["gone"]
    pick = -> { tc.draw(sampled_from(names)) }
    forms = [
      -> { "#{table.name} uniqueness #{pick.()}#{" scope #{pick.()}" if tc.draw(booleans)}#{" of Book" if tc.draw(booleans)}" },
      -> { "#{table.name}.#{pick.()} not null" },
      -> { "#{table.name} unique #{pick.()},#{pick.()}" },
      -> { "#{table.name} unique index index_#{pick.()}" },
      -> { "#{table.name} check #{pick.()}_in_range" },
      -> { "#{table.name} foreign key #{pick.()}" }
    ]
    drawn = Rowshape::Constraint.numbered(tc.draw(integers(min_value: 0, max_value: 4)).times.map { tc.draw(sampled_from(forms)).call }).sort
    drawn.map do |name|
      reason = tc.draw(optional(sampled_from(Rowshape::Constraint::REASONS + ["raised ActiveRecord::StatementInvalid"])))
      Rowshape::Constraint.new(name:, broken: reason ? nil : tc.draw(integers(min_value: 0, max_value: 100)), reason:)
    end
  end

  def test_writing_and_reading_a_file_loses_nothing_but_the_small_counts
    Hegel.test(test_cases: 300) do |tc|
      file = draw_file(tc)
      assert_equal floored(file), Rowshape::ShapeFile.parse(file.to_json)
    end
  end

  # No class of rowshape's own, no value a column lists, and no key starts
  # with a capital letter, so text that does is outside every feature.
  def test_a_file_with_any_class_replaced_by_other_text_is_refused
    Hegel.test(test_cases: 300) do |tc|
      file = draw_file(tc)
      shaped = file.tables.reject { |_, census| census.counts.empty? }
      tc.assume(!shaped.empty?)
      name, census = tc.draw(sampled_from(shaped.sort))
      shape = tc.draw(sampled_from(census.counts.keys.sort_by(&:key)))
      tc.assume(!shape.features.empty?)
      at = tc.draw(integers(min_value: 0, max_value: shape.features.size - 1))
      text = tc.draw(sampled_from(%w[A M Z])) + tc.draw(text(max_size: 12))
      features = shape.features.dup
      features[at] = features.fetch(at).with(klass: text)
      counts = census.counts.except(shape).merge(Rowshape::Shape.new(features:) => census.counts.fetch(shape))
      broken = file.with(tables: file.tables.merge(name => census.with(counts:)))
      error = assert_raises(Rowshape::Error) { Rowshape::ShapeFile.parse(broken.to_json) }
      assert_equal "#{name} #{features.fetch(at).column} has no class #{JSON.generate(text)}", error.message
    end
  end

  # The two ways a class of the rule held text of a row: a Symbol made
  # from the row's value, and the inspect of a class with no name.
  def test_the_rule_names_no_type_that_is_no_word_and_no_class_with_no_name
    table = Rowshape::Table.new(name: "members", columns: [column("name", :string)])
    rule = ->(record) { Rowshape::Features::Rule.new(table).classes([record]).fetch(0).fetch(0) }
    assert_equal "name:invalid", rule.(Record.new([Error.new(:name, :"admin is reserved")]))
    assert_equal "name:blank,name:invalid", rule.(Record.new([Error.new(:name, :blank), Error.new(:name, "admin is reserved")]))
    assert_equal "raised ArgumentError", rule.(Record.new([], Class.new(ANONYMOUS.fetch(0)).new("Mei")))
    assert_equal "ArgumentError", Rowshape::Grammar.named(ANONYMOUS.fetch(0))
  end

  def parse(tables, scan: %q({"columns":true,"rule":true,"children":true,"parents":true,"counts":"banded"})) = Rowshape::ShapeFile.parse(%({"version":8,"scan":#{scan},"tables":{#{tables}}}))

  MEMBERS = %q("members":{"columns":[{"name":"plan","kind":"string","min":null,"max":null,"max_length":null,"listed":["basic","plus"],"keys":false},{"name":"preferences","kind":"json","min":null,"max":null,"max_length":null,"listed":null,"keys":false}],"children":[],"parents":[],"constraints":[%s],"shapes":[%s]})

  def members(*shapes, scan: %q({"columns":true,"rule":true,"children":true,"parents":true,"counts":"banded"}), constraints: []) = parse(format(MEMBERS, constraints.join(","), shapes.join(",")), scan:)

  def refusal(&) = assert_raises(Rowshape::Error, &).message

  def test_refusals_name_the_table_the_feature_and_the_text
    assert members(%q({"count":1,"features":[["plan","=basic"],["preferences","object 1"],["rule","ok"]]}))
    assert_equal 'members plan has no class "=Mei Tanaka"', refusal { members(%q({"count":1,"features":[["plan","=Mei Tanaka"],["preferences","nil"]]})) }
    assert_equal 'members preferences has no class "object {email:string}"', refusal { members(%q({"count":1,"features":[["plan","nil"],["preferences","object {email:string}"]]})) }
    assert_equal 'members rule has no class "raised #<Class:0x000001>"', refusal { members(%q({"count":1,"features":[["plan","nil"],["preferences","nil"],["rule","raised #<Class:0x000001>"]]})) }
    assert_equal 'members rule has no class "name:blank"', refusal { members(%q({"count":1,"features":[["plan","nil"],["preferences","nil"],["rule","name:blank"]]})) }
    assert_equal 'members shape 1 holds "nickname", which no column, order, count, or parent of members names', refusal { members(%q({"count":1,"features":[["plan","nil"],["preferences","nil"],["nickname","nil"]]})) }
    assert_equal 'members shape 1 lacks "preferences"', refusal { members(%q({"count":1,"features":[["plan","nil"]]})) }
    assert_equal 'members shape 1 holds "plan" twice', refusal { members(%q({"count":1,"features":[["plan","nil"],["plan","=basic"],["preferences","nil"]]})) }
    assert_equal "members shape 2 lacks the rule, and members shape 1 holds it", refusal {
      members(%q({"count":1,"features":[["plan","nil"],["preferences","nil"],["rule","ok"]]}), %q({"count":1,"features":[["plan","=basic"],["preferences","nil"]]}))
    }
  end

  def test_counts_the_file_would_not_write_are_refused
    shape = %q({"count":%d,"features":[["plan","nil"],["preferences","nil"]]})
    assert members(format(shape, 5))
    assert_equal "members shape 1 has count 3, and a file writes a count under 5 as 1", refusal { members(format(shape, 3)) }
    hidden = %q({"columns":true,"rule":true,"children":true,"parents":true,"counts":"hidden"})
    assert_equal "members shape 1 has count 7, and a file that hides its counts writes each as 1", refusal { members(format(shape, 7), scan: hidden) }
    assert_equal "not a rowshape file: table members shape 1 count is 0, not a count", refusal { members(format(shape, 0)) }
  end

  def test_a_field_no_shape_file_has_is_refused
    assert_equal 'not a rowshape file: the file has a field "note" that no shape file has', refusal {
      Rowshape::ShapeFile.parse(%q({"version":8,"scan":{"columns":true,"rule":true,"children":true,"parents":true,"counts":"banded"},"tables":{},"note":"Mei"}))
    }
    assert_equal 'not a rowshape file: table members shape 1 has a field "row" that no shape file has', refusal {
      members(%q({"count":1,"features":[["plan","nil"],["preferences","nil"]],"row":{"plan":"Mei"}}))
    }
    assert_equal 'members error "could not read Mei" names no exception class', refusal { parse(%q("members":{"error":"could not read Mei"})) }
    assert_equal "not a rowshape file: scan counts is \"exact\", not banded or hidden", refusal { members(scan: %q({"columns":true,"rule":true,"children":true,"parents":true,"counts":"exact"})) }
  end

  def test_a_file_of_no_children_and_no_parents_counts_none_and_reads_none
    loans = %q("loans":{"columns":[],"children":["renewals"],"parents":[],"constraints":[],"shapes":[]})
    assert_equal "loans counts children, and the scan counted none", refusal { parse(loans, scan: %q({"columns":true,"rule":true,"children":false,"parents":true,"counts":"banded"})) }
  end

  # A constraint's name is one of its forms on its own table's name, its
  # reason one rowshape gives, and its count banded as a shape's.
  def test_a_constraint_is_held_to_its_forms_its_reasons_and_its_count
    verdicts = %q({"columns":false,"rule":true,"children":false,"parents":false,"counts":"banded"})
    rule = %q({"count":1,"features":[["rule","ok"]]})
    assert members(rule, scan: verdicts, constraints: [%q({"constraint":"members uniqueness plan scope preferences of Member","broken":0}), %q({"constraint":"members uniqueness plan scope preferences of Member 2","not_counted":"type"}), %q({"constraint":"members.plan not null","not_counted":"no column"})])
    assert_equal ["members uniqueness name", "members uniqueness plan", "members uniqueness name 2", "members uniqueness name 3"],
      Rowshape::Constraint.numbered(["members uniqueness name", "members uniqueness plan", "members uniqueness name", "members uniqueness name"])
    assert_equal 'members constraint "members uniqueness plan 1" has no form of a constraint of members', refusal {
      members(rule, scan: verdicts, constraints: [%q({"constraint":"members uniqueness plan 1","broken":0})])
    }
    assert_equal 'members constraint "members check plan = \'Mei\'" has no form of a constraint of members', refusal {
      members(rule, scan: verdicts, constraints: [%q({"constraint":"members check plan = 'Mei'","broken":1})])
    }
    assert_equal 'members constraint "loans.plan not null" has no form of a constraint of members', refusal {
      members(rule, scan: verdicts, constraints: [%q({"constraint":"loans.plan not null","broken":1})])
    }
    assert_equal 'members constraint "members.plan not null" is not counted for "Mei is unique", which is no reason rowshape gives', refusal {
      members(rule, scan: verdicts, constraints: [%q({"constraint":"members.plan not null","not_counted":"Mei is unique"})])
    }
    assert_equal 'members constraint "members.plan not null" has count 3, and a file writes a count under 5 as 1', refusal {
      members(rule, scan: verdicts, constraints: [%q({"constraint":"members.plan not null","broken":3})])
    }
    assert_equal "members constraints are not sorted, or name one twice", refusal {
      members(rule, scan: verdicts, constraints: [%q({"constraint":"members.plan not null","broken":0}), %q({"constraint":"members check positive","broken":0})])
    }
    assert_equal 'members shape 1 holds "plan", which no column, order, count, or parent of members names', refusal {
      members(%q({"count":1,"features":[["plan","nil"],["rule","ok"]]}), scan: verdicts)
    }
  end

  def test_audit_lists_every_name_listed_value_and_key
    member = Rowshape::Parent.new(name: "member", foreign_key: "member_id", foreign_type: nil, columns: [column("plan", :string, listed: %w[basic plus])])
    loans = Rowshape::Table.new(name: "loans", columns: [column("member_id", :reference), column("note", :json, keys: true)], parents: [member])
    shapes = {
      shape(%w[member_id set], ["note", 'object {"due date":string, renewals:number}'], ["member parent", "present"], ["member.plan", "=basic"], ["rule", "note:blank,note:invalid"]) => 7,
      shape(%w[member_id set], %w[note nil], ["member parent", "missing"], ["member.plan", "n/a"], ["rule", "raised ActiveRecord::RecordNotFound"]) => 1
    }
    constraints = [
      Rowshape::Constraint.new(name: "loans check due_after_lent", broken: nil, reason: "raised ActiveRecord::StatementInvalid"),
      Rowshape::Constraint.new(name: "loans foreign key shelf_id", broken: 0, reason: nil),
      Rowshape::Constraint.new(name: "loans uniqueness note scope member_id of Renewal", broken: 2, reason: nil)
    ]
    file = Rowshape::ShapeFile.new(tables: {"loans" => Rowshape::Census.new(table: loans, counts: shapes, constraints:)}, unread: {"visits" => "Rowshape::Error"})
    assert_equal [
      "tables 2: loans, visits",
      "columns loans 3: member_id, note, shelf_id",
      "columns loans.member 1: plan",
      "associations loans 1: member",
      "constraints loans 2: Renewal, due_after_lent",
      "errors loans 1: blank",
      "exceptions 3: ActiveRecord::RecordNotFound, ActiveRecord::StatementInvalid, Rowshape::Error",
      "listed loans.member.plan 2: basic, plus",
      'keys loans.note 2: "due date", renewals'
    ], Rowshape::Grammar.audit(Rowshape::ShapeFile.parse(file.to_json))
  end
end
