# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  module Source
    # The one code that touches ActiveRecord. It reads a model's columns and
    # validators into a Table, and its rows in key order, in batches, with
    # writes refused, with the counts of their children and their parents.
    # Its one write is plant, which a test calls to put a row of a shape
    # into the test database, and it tells the recorder which tables each
    # statement writes (watch). It requires nothing: the host app has
    # loaded ActiveRecord already.
    module ActiveRecord
      TIMES = %i[datetime date time timestamp timestamptz].freeze #: Array[Symbol]
      # Rows per query of a scan.
      BATCH = 1000 #: Integer
      # The adapters of MySQL, which holds dates that no Time can: the zero
      # date and dates with a zero month or day, which servers before 5.7
      # wrote by default. mysql2 hands the zero date over as nil, which
      # reads as NULL, and raises on the others, which stops the scan. Their
      # time columns are selected as the text the server holds, as SQLite
      # hands over its own, so the core reads both into the same classes.
      # Trilogy speaks to the same servers; it was not measured.
      TEXT_TIMES = %w[Mysql2 Trilogy].freeze #: Array[String]

      # A row as the driver handed it over, which answers what a feature
      # function asks of a record. A scan that reads no rule builds no
      # record: building one and reading its values back was a tenth of such
      # a scan, and the classes of the columns read the values the driver
      # handed over, as the record keeps them. A scan that reads the rule builds each record as it
      # reads the row, as a find does, so a callback that runs on a find
      # runs there, and not inside the rule, which turns an error into the
      # row's verdict.
      #
      # A row whose inheritance column names no class of the code cannot be
      # built at all: a find of it raises SubclassNotFound. That is the
      # shape of the row, not a fault of the app, so the error is kept and
      # raised by each question asked of the record, and the rule's verdict
      # on the row is the error, as for a validator that raises.
      class Row
        # @rbs @model: untyped
        # @rbs @values: Hash[String, untyped]
        # @rbs @record: untyped
        # @rbs @unbuilt: Exception?

        # @rbs model: untyped
        # @rbs values: Hash[String, untyped]
        # @rbs record: bool
        # @rbs return: void
        def initialize(model, values, record)
          @model = model
          @values = values
          @record = nil
          @unbuilt = nil
          build if record
        end

        # @rbs return: Hash[String, untyped]
        def attributes_before_type_cast = @values

        # A column's value as the record reads it, through the column's type.
        # @rbs name: String
        # @rbs return: untyped
        def read_attribute(name) = @model.type_for_attribute(name).deserialize(@values[name])

        # The record's validations, with no uniqueness validator querying
        # (Source::ActiveRecord.unqueried).
        # @rbs return: bool
        def valid? = ActiveRecord.unqueried { record.valid? }

        # @rbs return: untyped
        def errors = record.errors

        # The record a read of the row by the model gives.
        # @rbs return: untyped
        def record
          build unless @record || @unbuilt
          unbuilt = @unbuilt
          raise unbuilt if unbuilt

          @record
        end

        private

        # @rbs return: void
        def build
          @record = @model.instantiate(@values)
        rescue ::ActiveRecord::SubclassNotFound => e
          @unbuilt = e
        end
      end

      # The fiber-local flag that unqueried sets.
      UNQUERIED = :rowshape_unqueried #: Symbol

      # What a uniqueness validator does while the flag is set in the
      # fiber that runs it: nothing. It is prepended to ActiveRecord's
      # UniquenessValidator, so it holds every subclass too, and it reads
      # the flag of the fiber that validates, so any other thread or fiber
      # validates as the app does.
      module Unqueried
        # @rbs record: untyped
        # @rbs return: void
        def validate(record)
          super unless Thread.current[UNQUERIED]
        end
      end

      # Runs +block+ with the uniqueness validators skipped in this fiber.
      # A uniqueness validator asks the table whether another row holds the
      # value, one query per row: on a copy whose column has no index, that
      # query was most of a scan's time, and its error, taken, is about
      # other rows, which a verdict leaves out.
      #
      # The module is prepended once and does nothing outside this block,
      # so a console the scan runs in keeps the app's validations: removing
      # the validators from the model would take them from every thread for
      # the length of the scan, and running the validation callbacks by hand
      # would rebuild what ActiveModel does with before_validation, on:,
      # if:, and unless:, which changes between versions of Rails.
      # @rbs &block: () -> bool
      # @rbs return: bool
      def self.unqueried(&block)
        validator = ::ActiveRecord::Validations::UniquenessValidator #: untyped
        validator.prepend(Unqueried) unless validator <= Unqueried
        was = Thread.current[UNQUERIED]
        Thread.current[UNQUERIED] = true
        block.call
      ensure
        Thread.current[UNQUERIED] = was
      end

      # created_at and updated_at stay: a time's order with them is a
      # shape (returned before created), and a row built without them
      # would take the clock's time when a test writes it.
      #
      # +except+ names what the person leaves out, as "table", "table.column",
      # "table.association", or "table.association.column". A feature that
      # reads anything left out is left out with it, so no class of it is in
      # the file and no name of it either: a column's orders with other
      # times; a parent whose foreign key or type column, or whose table, is
      # left out; a child count whose association, child table, or child's
      # foreign key is; and a parent's state column, by its own name or by
      # its column in the parent's table.
      # @rbs model: untyped
      # @rbs keys: Array[String]
      # @rbs children: bool
      # @rbs parents: bool
      # @rbs parent_columns: Array[String]
      # @rbs except: Array[String]
      # @rbs return: Table
      def self.table(model, keys: [], children: true, parents: true, parent_columns: [], except: [])
        name = model.table_name
        references = model.reflect_on_all_associations(:belongs_to).map { _1.foreign_key.to_s }
        key = key(model)
        columns = model.columns.reject { key.include?(_1.name) || except.include?("#{name}.#{_1.name}") }
        Table.new(
          name:, columns: columns.map { column(model, _1, references, keys) },
          children: children ? counted(model).reject { child_left_out?(model, _1, except) }.map { _1.name.to_s } : [],
          parents: parents ? parents(model, keys, parent_columns, except) : []
        )
      end

      # The table an INSERT, a REPLACE, or an UPDATE writes, quoted in any
      # way a database quotes it, after a schema or not. It is found
      # anywhere in a statement, so the fixtures' DELETE then INSERT, sent
      # as one, names its table. A word it takes that is no table, such as
      # SET after an upsert's UPDATE, names no model, and nothing comes of it.
      WRITE = /\b(?:INSERT\s+(?:OR\s+\w+\s+)?INTO|REPLACE\s+INTO|UPDATE)\s+(?:ONLY\s+)?(?:[`"\[]?\w+[`"\]]?\.)?[`"\[]?(\w+)/i #: Regexp

      # The tables +sql+ writes, by WRITE.
      # @rbs sql: String
      # @rbs return: Array[String]
      def self.written(sql) = sql.scan(WRITE).flatten.uniq

      # Calls +block+ with the tables each statement ActiveRecord sends
      # writes, insert_all and SQL a test runs by hand among them, from now
      # until unwatch is given what this gives back. The statement's text
      # is read for its table alone.
      # @rbs &block: (Array[String]) -> void
      # @rbs return: untyped
      def self.watch(&block)
        ::ActiveSupport::Notifications.subscribe("sql.active_record") do |*event|
          sql = event.last[:sql]
          tables = sql.is_a?(String) ? written(sql) : [] #: Array[String]
          block.call(tables) unless tables.empty?
        end
      end

      # @rbs subscriber: untyped
      # @rbs return: void
      def self.unwatch(subscriber) = ::ActiveSupport::Notifications.unsubscribe(subscriber)

      # The tables, besides +model+'s own, whose rows the features of
      # +table+ read: the child table of each count, and the parent table
      # of each parent that is not polymorphic. A write to one of them
      # changes the shapes of +model+'s rows with no write to its table. A
      # polymorphic parent's table is any table its type names, so it is
      # not one of them.
      # @rbs model: untyped
      # @rbs table: Table
      # @rbs return: Array[String]
      def self.reached(model, table)
        names = table.children + table.parents.reject(&:foreign_type).map(&:name)
        names.filter_map { model.reflect_on_association(_1)&.klass&.table_name }.uniq
      end

      # Whether +except+ leaves out the children of +reflection+: by the
      # association, by the child table, or by the child's foreign key,
      # which a count of them reads.
      # @rbs model: untyped
      # @rbs reflection: untyped
      # @rbs except: Array[String]
      # @rbs return: bool
      def self.child_left_out?(model, reflection, except)
        return false if except.empty?

        child = reflection.klass.table_name
        ["#{model.table_name}.#{reflection.name}", child, *Array(reflection.foreign_key).map { "#{child}.#{_1}" }].intersect?(except)
      end

      # The parent of each belongs_to a row reads. A parent's state columns
      # are the columns of its own table whose values the code lists, its
      # booleans, and the ones +named+ names as "table.association.column",
      # each declared as the parent's own scan declares it, so a state has
      # the class the parent's own shapes give it. A polymorphic parent is a
      # row of one table or another, so it has no state columns. A parent
      # that +except+ leaves out, by its association, its foreign key or
      # type column, or its table, is not read; nor is a state column it
      # leaves out (Source::ActiveRecord.table).
      # @rbs model: untyped
      # @rbs keys: Array[String]
      # @rbs named: Array[String]
      # @rbs except: Array[String]
      # @rbs return: Array[Parent]
      def self.parents(model, keys, named, except = [])
        followed(model).filter_map do |reflection|
          name = reflection.name.to_s
          foreign_key = reflection.foreign_key.to_s
          prefix = "#{model.table_name}.#{name}"
          reads = [prefix, "#{model.table_name}.#{foreign_key}"]
          if reflection.polymorphic?
            type = reflection.foreign_type.to_s
            next if [*reads, "#{model.table_name}.#{type}"].intersect?(except)

            next Parent.new(name:, foreign_key:, foreign_type: type, columns: [])
          end
          next if [*reads, reflection.klass.table_name].intersect?(except)

          wanted = named.filter_map { _1.delete_prefix("#{prefix}.") if _1.start_with?("#{prefix}.") }
          columns = table(reflection.klass, keys:, children: false, parents: false, except:).columns.reject { except.include?("#{prefix}.#{_1.name}") }
          Parent.new(name:, foreign_key:, foreign_type: nil, columns: columns.select { _1.listed || _1.kind == :boolean || wanted.include?(_1.name) })
        end
      end

      # Every name of +model+ that a person can leave out, as
      # Source::ActiveRecord.table reads them: its table, each column, each
      # association, and, for each association that is not polymorphic, the
      # table at its other end and that table's columns, and for a
      # belongs_to each column as "table.association.column". A name of a
      # column that the scan does not read, such as one that is no state of
      # a parent, is no mistake, only no change.
      # @rbs model: untyped
      # @rbs return: Array[String]
      def self.names(model)
        name = model.table_name
        reflections = model.reflect_on_all_associations
        others = reflections.reject(&:polymorphic?).flat_map do |reflection|
          klass = reflection.klass
          other = klass.table_name
          states = reflection.macro == :belongs_to ? klass.columns.map { "#{name}.#{reflection.name}.#{_1.name}" } : [] #: Array[String]
          [other, *klass.columns.map { "#{other}.#{_1.name}" }, *states]
        rescue StandardError
          # An association whose class or table the code or the copy
          # lacks offers no names; the scan names its error.
          [] #: Array[String]
        end
        [name, *model.columns.map { "#{name}.#{_1.name}" }, *reflections.map { "#{name}.#{_1.name}" }, *others]
      end

      # The belongs_to associations whose parents a row reads. One query per
      # batch finds them, so an association that such a query cannot find is
      # left out: a scope that takes the owner, which is another query for
      # every row, and a foreign key of more than one column.
      # @rbs model: untyped
      # @rbs return: Array[untyped]
      def self.followed(model)
        model.reflect_on_all_associations(:belongs_to).reject do |reflection|
          reflection.foreign_key.is_a?(Array) || reflection.scope&.arity&.positive?
        end
      end

      # Every model the app defines whose table a scan can read, one per
      # table, in order of name: concrete and named, and the base class of
      # a table of several classes, which reads every row of it. Where two
      # models name one table, the first by name reads it. A Rails app
      # loads its models when one is first named, so the app is loaded
      # whole first. The join class a has_and_belongs_to_many builds is left
      # out: its table has no key, and no code of the app names it.
      # @rbs return: Array[untyped]
      def self.models = concrete.uniq(&:table_name)

      # The model of each of +tables+ that the app has. Where several
      # models name one table, such as an admin's model of members beside
      # Member, it is the one named after the table, as Rails names a
      # model's table: a shape file names its tables and not the models
      # its scan read, and a scan most often named that one. Otherwise it
      # is the first by name, as in models.
      # @rbs tables: Array[String]
      # @rbs return: Array[untyped]
      def self.models_of(tables)
        reading = concrete.group_by(&:table_name)
        tables.filter_map do |name|
          reading[name]&.then { |named| named.find { _1.name == ::ActiveSupport::Inflector.classify(name) } || named.first }
        end
      end

      # The models models chooses from, in order of name.
      # @rbs return: Array[untyped]
      def self.concrete
        ::Rails.application.eager_load! if defined?(::Rails.application) && ::Rails.application
        named = ::ActiveRecord::Base.descendants.reject { _1.abstract_class? || _1.name.nil? || _1.name.start_with?("HABTM_") }
        named.map(&:base_class).uniq.sort_by(&:name)
      end
      private_class_method :concrete

      # A model of +name+, a table the code has no model of, which reads
      # its columns as the database declares them. It reads no type column
      # as a class, since no class of the code is stored there.
      # @rbs name: String
      # @rbs return: untyped
      def self.anonymous(name)
        model = ::Class.new(::ActiveRecord::Base) #: untyped
        model.table_name = name
        model.inheritance_column = "_rowshape_no_type"
        model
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

      # A function that finds the parents of a batch of +model+'s records
      # through each belongs_to of +parents+, in the batch's order: one query
      # per association and batch, never one per row, and for a polymorphic
      # one, one per type the batch names. It reads the parent table as the
      # scan reads a table, without its default scope, so a parent that a
      # soft delete hides is present, with its deleted_at among its columns
      # when a person names it. It keeps the association's own scope but its
      # order. A row gets the parent's values as the driver handed them over,
      # or the class that says why it has none.
      # @rbs model: untyped
      # @rbs parents: Array[Parent]
      # @rbs return: ^(Array[untyped]) -> Hash[String, Array[Parent::found]]
      def self.lookup(model, parents)
        reflections = parents.to_h { |parent| [parent, model.reflect_on_association(parent.name) || raise(Error, "#{model.table_name} has no association #{parent.name}")] }
        lambda do |batch|
          reflections.to_h do |parent, reflection|
            keys = batch.map { _1.read_attribute(parent.foreign_key) }
            type = parent.foreign_type
            next [parent.name, found(reflection.klass, reflection, keys, parent.columns.map(&:name))] unless type

            [parent.name, found_by_type(model, reflection, keys, batch.map { _1.read_attribute(type) })]
          end
        end
      end

      # What each of +keys+ names in +klass+'s table: the values of
      # +columns+ in the row it names, or why there is none. One query finds
      # every row the keys name. A key is matched by its text: a polymorphic
      # id column is often text, so that it can name rows of tables whose
      # keys are integers and of tables whose keys are not, and its "12"
      # names the row whose integer key is 12, as the query reads it.
      # @rbs klass: untyped
      # @rbs reflection: untyped
      # @rbs keys: Array[untyped]
      # @rbs columns: Array[String]
      # @rbs return: Array[Parent::found]
      def self.found(klass, reflection, keys, columns)
        primary_key = reflection.association_primary_key(klass).to_s
        wanted = keys.compact.uniq
        rows = {} #: Hash[String, Hash[String, untyped]]
        unless wanted.empty?
          parents = readable(klass, [primary_key, *columns])
          parents = reflection.scope_for(parents).unscope(:order) if reflection.scope
          klass.with_connection { _1.select_all(parents.where(primary_key => wanted).arel, "Rowshape parents") }.each { rows[_1.fetch(primary_key).to_s] = _1 }
        end
        keys.map { |key| key.nil? ? Parent::NONE : rows.fetch(key.to_s, Parent::MISSING) }
      end

      # What each key names in the table of the model its type names, with
      # one query per type, or unknown type where the type names no model.
      # @rbs model: untyped
      # @rbs reflection: untyped
      # @rbs keys: Array[untyped]
      # @rbs types: Array[untyped]
      # @rbs return: Array[Parent::found]
      def self.found_by_type(model, reflection, keys, types)
        by_type = keys.zip(types).reject { _1.first.nil? }.group_by(&:last).to_h do |type, pairs|
          klass = model_named(model, type)
          wanted = pairs.map(&:first).uniq
          [type, klass && wanted.zip(found(klass, reflection, wanted, [])).to_h]
        end
        keys.zip(types).map { |key, type| key.nil? ? Parent::NONE : by_type.fetch(type)&.fetch(key) || Parent::UNKNOWN }
      end

      # The model a polymorphic type names, or nil where it names none of
      # the app's models. The type is the row's text, so it is only looked
      # up, as ActiveRecord looks it up, and never printed.
      # @rbs model: untyped
      # @rbs type: untyped
      # @rbs return: untyped
      def self.model_named(model, type)
        return if type.nil? || type.to_s.empty?

        klass = model.polymorphic_class_for(type.to_s)
        klass if klass.is_a?(Class) && klass < ::ActiveRecord::Base && !klass.abstract_class?
      rescue NameError, ArgumentError
        nil
      end

      # Each row of +model+ in key order, as {table:, id:, key:}, where id
      # is the key's value, or its values when the key is several columns.
      # +function+ takes each batch of Rows, the ones the scan reads, and
      # gives one key per row, in order; a function that needs the model's
      # record asks a row for its record. A tool that compares the copy
      # before and after a change reads the same stream with its own
      # function. Handing it the scan's rows, not records, gives a row the
      # same classes in both, and gives a row that no record can be built
      # from its rule's verdict, where building the records stopped there.
      # @rbs model: untyped
      # @rbs function: ^(Array[Row]) -> Array[untyped]
      # @rbs &block: (Hash[Symbol, untyped]) -> void
      # @rbs return: void
      def self.each_result(model, function, &block)
        key = key(model)
        each_batch(model, records: true) do |rows|
          rows.zip(function.call(rows)) do |row, result|
            id = key.map { row.read_attribute(_1) }
            block.call({table: model.table_name, id: id.one? ? id.fetch(0) : id, key: result})
          end
        end
      end

      # Each batch of +model+'s rows of +part+ in key order, as Rows, with
      # writes refused, and with the record of each row when +records+ is
      # true. It reads the table without its default scope, and pages by the
      # last key it read, so each query starts where the last one stopped:
      # after +after+, the key of a row read before, when given. The block
      # takes the rows of the page that are in +part+'s sample, the key of
      # the last row of the page, and how many rows the page held. A row
      # left out of the sample is never built, so its record never is.
      # @rbs model: untyped
      # @rbs records: bool
      # @rbs size: Integer
      # @rbs after: Array[untyped]?
      # @rbs part: Part
      # @rbs &block: (Array[Row], Array[untyped], Integer) -> void
      # @rbs return: void
      def self.each_batch(model, records:, size: BATCH, after: nil, part: Part::WHOLE, &block)
        key = key(model)
        first = within(readable(model), model, key.fetch(0), part).order(key.to_h { [_1, :asc] }).limit(size)
        last = after
        ::ActiveRecord::Base.while_preventing_writes do
          loop do
            page = last.nil? ? first : first.where(following(model.arel_table, key, last))
            rows = model.with_connection { _1.select_all(page.arel, "Rowshape scan") }.to_a
            break if rows.empty?

            tip = rows.fetch(-1).values_at(*key)
            kept = part.sample ? rows.select { part.sampled?(_1.values_at(*key)) } : rows
            block.call(kept.map { Row.new(model, _1, records) }, tip, rows.size)
            break if rows.size < size

            last = tip
          end
        end
      end

      # The columns of +model+'s primary key, which a scan pages by. A table
      # with none is refused: paging by any other column can skip a row or
      # read it twice, and paging by an offset reads the table again for
      # every page.
      # @rbs model: untyped
      # @rbs return: Array[String]
      def self.key(model)
        key = Array(model.primary_key).map { String(_1) }
        raise Error, "#{model.table_name} has no primary key, and a scan pages by it" if key.empty?

        key
      end

      # The rows of +relation+ whose +key+ is in +part+. An integer key read
      # from the command line is an Integer, and anything else would be
      # cast to no key at all, which no row has, so it is refused.
      # @rbs relation: untyped
      # @rbs model: untyped
      # @rbs key: String
      # @rbs part: Part
      # @rbs return: untyped
      def self.within(relation, model, key, part)
        return relation unless part.ranged?

        key_bounds(model, part)
        relation.where(key => part.from...part.to)
      end

      # Refuses a bound of +part+ that +model+'s key cannot read. A scan
      # asks before it reads any table, so a bound the arguments got wrong
      # stops it at once, not after hours of the tables before.
      # @rbs model: untyped
      # @rbs part: Part
      # @rbs return: void
      def self.key_bounds(model, part)
        key = key(model).fetch(0)
        [part.from, part.to].each do |bound|
          next if bound.nil? || bound.is_a?(Integer) || model.columns_hash.fetch(key).type != :integer

          raise Error, "#{model.table_name}.#{key} is an integer, and #{bound} is none"
        end
      end

      # The rows after +last+ in key order: the first column greater, or
      # the first equal and the second greater, and so on. Arel builds it
      # from the key's attributes, so each value is cast as a where casts it.
      # @rbs table: untyped
      # @rbs key: Array[String]
      # @rbs last: Array[untyped]
      # @rbs return: untyped
      def self.following(table, key, last)
        key.each_index.map do |at|
          equal = key.first(at).each_with_index.map { |name, before| table[name].eq(last.fetch(before)) }
          (equal + [table[key.fetch(at)].gt(last.fetch(at))]).reduce { |all, node| all.and(node) }
        end.reduce { |any, node| any.or(node) }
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
      #
      # A shape leaves out every column of the key, so a row of one holds
      # none. A key the database makes needs nothing. A key it does not
      # make, text or several columns, is the test's to give in +row+, and
      # the database refuses the row without it.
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
        given = row.transform_keys(&:to_s)
        several = primary_key.is_a?(Array)
        id = model.with_connection do |connection|
          planted = connection.insert(::Arel::InsertManager.new(table).insert(fields), "Rowshape.plant", primary_key, several ? nil : given[primary_key])
          # Postgres takes a new id from a sequence that an id given in the
          # INSERT does not move, so the next row a test made would take the
          # planted id and break the key. SQLite and MySQL move past it on
          # their own. ActiveRecord's fixtures reset the sequence the same way.
          connection.reset_pk_sequence!(model.table_name) if !several && !given[primary_key].nil? && connection.respond_to?(:reset_pk_sequence!)
          planted
        end
        # An INSERT hands back one column's value, so a key of several
        # columns is read back by the values the row gave for it.
        key = several ? primary_key.map { given[_1] } : id
        begin
          readable(model).find(key)
        rescue ::ActiveRecord::SubclassNotFound
          # A row whose type names no class of the code is the row a shape
          # of a type not listed asks for, and no find of the model can
          # read it. Read back as its table's columns, as --table reads a
          # table, it still gives the test its key, to point a child at.
          readable(anonymous(model.table_name)).find(key)
        end
      end

      # +model+'s rows without the default scope, with each column as the
      # driver can hand it over whole: on MySQL, a time column as the text
      # the server holds (TEXT_TIMES). +names+, when given, are the only
      # columns read, as the parents of a batch need a few of them.
      # @rbs model: untyped
      # @rbs names: Array[String]?
      # @rbs return: untyped
      def self.readable(model, names = nil)
        model.with_connection do |connection|
          text = TEXT_TIMES.include?(connection.adapter_name)
          next model.unscoped unless names || text

          columns = names ? model.columns.select { names.include?(_1.name) } : model.columns
          model.unscoped.select(columns.map do |column|
            name = connection.quote_table_name("#{model.table_name}.#{column.name}")
            text && TIMES.include?(column.type) ? "CAST(#{name} AS CHAR) AS #{connection.quote_column_name(column.name)}" : name
          end)
        end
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
        kind = encrypted?(model, name) ? :other : kind(column, name, references)
        min, max = kind == :integer ? bounds(validators) : [nil, nil]
        Column.new(
          name:, kind:, min:, max:,
          max_length: kind == :string ? max_length(validators) : nil,
          listed: %i[string integer].include?(kind) ? listed(model, name, validators) : nil,
          keys: kind == :json && keys.include?("#{model.table_name}.#{name}")
        )
      end

      # @rbs column: untyped
      # @rbs name: String
      # @rbs references: Array[String]
      # @rbs return: Symbol
      def self.kind(column, name, references)
        type = column.type
        # A Postgres array names the type of its items, and its value is
        # the text {1,2}, which read as one integer is never one.
        return :other if column.respond_to?(:array?) && column.array?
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

      # The values the code lists for a string or an integer column: an
      # enum's stored values, or an inclusion validator's array. A boolean
      # column is left out: inclusion in [true, false] is how a model
      # requires one, and its two values are its kind already.
      # @rbs model: untyped
      # @rbs name: String
      # @rbs validators: Array[untyped]
      # @rbs return: Array[String]?
      def self.listed(model, name, validators)
        return classes(model) if name == model.inheritance_column.to_s

        enum = model.defined_enums[name]
        return enum.values.map(&:to_s) if enum

        list = validators.grep(::ActiveModel::Validations::InclusionValidator).first&.options&.[](:in)
        list.map(&:to_s) if list.is_a?(Array) || list.is_a?(Set)
      end

      # The names the inheritance column of a table of several classes
      # holds for the classes the code defines: the model's own, then each
      # concrete subclass's by name. They are names of code, as an enum's
      # values are, so a stored name no class has is not listed.
      # @rbs model: untyped
      # @rbs return: Array[String]
      def self.classes(model)
        subclasses = model.descendants.reject { _1.abstract_class? || _1.name.nil? }.sort_by(&:name)
        [model, *subclasses].map { String(_1.sti_name) }
      end

      # An attribute the model encrypts holds ciphertext, whose length and
      # characters say nothing of the value, so it is only there or not.
      # Its class needs no key.
      # @rbs model: untyped
      # @rbs name: String
      # @rbs return: bool
      def self.encrypted?(model, name) = model.respond_to?(:encrypted_attributes) && model.encrypted_attributes&.include?(name.to_sym) || false

      # @rbs value: untyped
      # @rbs return: bool
      def self.number?(value) = value.is_a?(Numeric) && value.finite?
    end
  end
end
