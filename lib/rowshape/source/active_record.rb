# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  module Source
    # The one code that touches ActiveRecord. It reads a model's columns and
    # validators into a Table, and its rows in id order, in batches, with
    # writes refused. Its one write is plant, which a test calls to put a
    # row of a shape into the test database. It requires nothing: the host
    # app has loaded ActiveRecord already.
    module ActiveRecord
      TIMES = %i[datetime date time timestamp timestamptz].freeze #: Array[Symbol]

      # created_at and updated_at stay: a time's order with them is a
      # shape (returned before created), and a row built without them
      # would take the clock's time when a test writes it.
      # @rbs model: untyped
      # @rbs keys: Array[String]
      # @rbs children: bool
      # @rbs return: Table
      def self.table(model, keys: [], children: true)
        references = model.reflect_on_all_associations(:belongs_to).map { _1.foreign_key.to_s }
        columns = model.columns.reject { _1.name == model.primary_key }
        Table.new(name: model.table_name, columns: columns.map { column(model, _1, references, keys) }, children: children ? counted(model).map { _1.name.to_s } : [])
      end

      # The has_many and has_one associations whose children a row counts.
      # One grouped query per batch counts them, so an association that
      # such a query cannot read is left out: through, whose children are
      # rows of a third table; as:, whose children name their parent's type
      # too; and a scope that takes the owner, which is another query for
      # every row.
      # @rbs model: untyped
      # @rbs return: Array[untyped]
      def self.counted(model)
        model.reflect_on_all_associations.select do |reflection|
          %i[has_many has_one].include?(reflection.macro) && !reflection.through_reflection? && !reflection.options[:as] && !reflection.scope&.arity&.positive?
        end
      end

      # A function that counts the children of a batch of +model+'s records
      # through each association +names+ names, in the batch's order: one
      # grouped count per association and batch, never one per row. It reads
      # the child table as the scan reads a table, without its default
      # scope, and keeps the association's own scope but its order, which a
      # grouped count cannot take on Postgres.
      # @rbs model: untyped
      # @rbs names: Array[String]
      # @rbs return: ^(Array[untyped]) -> Hash[String, Array[Integer]]
      def self.counter(model, names)
        reflections = names.map { |name| model.reflect_on_association(name) or raise Error, "#{model.table_name} has no association #{name}" }
        lambda do |batch|
          reflections.to_h do |reflection|
            owners = batch.map { _1.read_attribute(reflection.active_record_primary_key) }
            children = reflection.klass.unscoped
            children = reflection.scope_for(children).unscope(:order) if reflection.scope
            counts = children.where(reflection.foreign_key => owners.compact.uniq).group(reflection.foreign_key).count
            [reflection.name.to_s, owners.map { counts.fetch(_1, 0) }]
          end
        end
      end

      # Each row of +model+ in id order, as {table:, id:, key:}. +function+
      # takes each batch of records and gives one key per record, in order.
      # A tool that compares the copy before and after a change reads the
      # same stream with its own function.
      # @rbs model: untyped
      # @rbs function: ^(Array[untyped]) -> Array[untyped]
      # @rbs &block: (Hash[Symbol, untyped]) -> void
      # @rbs return: void
      def self.each_result(model, function, &block)
        ::ActiveRecord::Base.while_preventing_writes do
          model.unscoped.find_in_batches do |batch|
            batch.zip(function.call(batch)) { |record, key| block.call({table: model.table_name, id: record.id, key:}) }
          end
        end
      end

      # Writes +row+ into +model+'s table as the database will hold it, and
      # gives the record read back. The INSERT is built below the model's
      # attribute types, because insert! still runs normalizes (it strips a
      # padded name) and casts a value that reads as no integer or no time
      # to NULL; see docs/decisions/0002-plant-below-the-attribute-types.md.
      # So no validation, callback, normalizes, or enum runs, and what the
      # database refuses (a NOT NULL, a check, a foreign key) raises the
      # error ActiveRecord raises for it. It reads the record back without
      # the default scope, as the scan reads a table.
      # @rbs model: untyped
      # @rbs row: Hash[String, untyped]
      # @rbs return: untyped
      def self.plant(model, row)
        raise InProduction, "Rowshape.plant writes rows that today's code does not make, and a production database is no place for them" if production?

        table = model.arel_table
        columns = model.columns_hash
        fields = row.map do |name, value|
          column = columns[name.to_s] or raise Error, "#{model.table_name} has no column #{name}"
          [table[column.name], stored(column, value)] #: [untyped, untyped]
        end
        primary_key = model.primary_key
        id = model.with_connection { _1.insert(::Arel::InsertManager.new(table).insert(fields), "Rowshape.plant", primary_key, row[primary_key]) }
        model.unscoped.find(id)
      end

      # A string is the text the database holds, so it goes in as it is:
      # padded, unlisted, or text that reads as no number, time, or JSON.
      # A time, or text that reads as one, as gaps and rows print it, goes
      # in as ActiveRecord writes the column's type, so a query compares it
      # with the rows a test made. Any other value of a JSON column is the
      # document JSON.parse gives, written as JSON text.
      # @rbs column: untyped
      # @rbs value: untyped
      # @rbs return: untyped
      def self.stored(column, value)
        type = column.type
        if TIMES.include?(type)
          time = Kinds::Moment.at(value)
          return value unless time

          type == :date ? time.to_date : time
        elsif %i[json jsonb].include?(type) && !value.nil? && !value.is_a?(::String)
          JSON.generate(value)
        else
          value
        end
      end

      # A planted row has no place in production. Without Rails there is
      # no environment to ask, and the caller is a test.
      # @rbs return: bool
      def self.production?
        defined?(::Rails) && ::Rails.respond_to?(:env) ? ::Rails.env.production? : false
      end

      # @rbs model: untyped
      # @rbs column: untyped
      # @rbs references: Array[String]
      # @rbs keys: Array[String]
      # @rbs return: Column
      def self.column(model, column, references, keys)
        name = column.name.to_s
        validators = model.validators_on(name)
        kind = kind(column, name, references)
        min, max = kind == :integer ? bounds(validators) : [nil, nil]
        Column.new(
          name:, kind:, min:, max:,
          max_length: kind == :string ? max_length(validators) : nil,
          listed: kind == :string ? listed(model, name, validators) : nil,
          keys: kind == :json && keys.include?("#{model.table_name}.#{name}")
        )
      end

      # @rbs column: untyped
      # @rbs name: String
      # @rbs references: Array[String]
      # @rbs return: Symbol
      def self.kind(column, name, references)
        type = column.type
        return :reference if references.include?(name) || name.end_with?("_id")
        return :time if TIMES.include?(type)
        return type if %i[boolean integer].include?(type)
        return :string if %i[string text].include?(type)
        return :json if %i[json jsonb].include?(type)

        :other
      end

      # The tightest bounds the numericality validators state as numbers. A
      # bound given as a method or a lambda is left out: it is not a fact
      # of the code until it runs.
      # @rbs validators: Array[untyped]
      # @rbs return: [Integer?, Integer?]
      def self.bounds(validators)
        mins = [] #: Array[Integer]
        maxes = [] #: Array[Integer]
        validators.grep(::ActiveModel::Validations::NumericalityValidator).each do |validator|
          options = validator.options
          mins << options[:greater_than_or_equal_to].ceil if number?(options[:greater_than_or_equal_to])
          mins << options[:greater_than].floor + 1 if number?(options[:greater_than])
          maxes << options[:less_than_or_equal_to].floor if number?(options[:less_than_or_equal_to])
          maxes << options[:less_than].ceil - 1 if number?(options[:less_than])
          next unless number?(options[:equal_to])

          mins << options[:equal_to].ceil
          maxes << options[:equal_to].floor
        end
        [mins.max, maxes.min]
      end

      # @rbs validators: Array[untyped]
      # @rbs return: Integer?
      def self.max_length(validators)
        validators.grep(::ActiveModel::Validations::LengthValidator)
          .filter_map { |validator| validator.options.values_at(:maximum, :is).find { _1.is_a?(Integer) } }.min
      end

      # The values the code lists for a string column: an enum's stored
      # values, or an inclusion validator's array.
      # @rbs model: untyped
      # @rbs name: String
      # @rbs validators: Array[untyped]
      # @rbs return: Array[String]?
      def self.listed(model, name, validators)
        enum = model.defined_enums[name]
        return enum.values.map(&:to_s) if enum

        list = validators.grep(::ActiveModel::Validations::InclusionValidator).first&.options&.[](:in)
        list.map(&:to_s) if list.is_a?(Array) || list.is_a?(Set)
      end

      # @rbs value: untyped
      # @rbs return: bool
      def self.number?(value) = value.is_a?(Numeric) && value.finite?
    end
  end
end
