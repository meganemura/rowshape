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

        # The record, or nil where none was built.
        # @rbs return: untyped
        def built = @record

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
        begin
          Thread.current[UNQUERIED] = true
          block.call
        ensure
          Thread.current[UNQUERIED] = was
        end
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

      class << self
        private

        # The models models chooses from, in order of name.
        # @rbs return: Array[untyped]
        def concrete
          ::Rails.application.eager_load! if defined?(::Rails.application) && ::Rails.application
          named = ::ActiveRecord::Base.descendants.reject { _1.abstract_class? || _1.name.nil? || _1.name.start_with?("HABTM_") }
          named.map(&:base_class).uniq.sort_by(&:name)
        end
      end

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
      # scan reads a table, with no scope, so a row that is there is found,
      # with its state columns. Where the parent model has a default scope
      # or the association a scope of its own, one more query per
      # association and batch asks which of the rows found the app's read
      # through the association finds, and a row it does not is hidden. A
      # row gets the parent's values as the driver handed them over, or the
      # class that says why it has none.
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
      # +columns+ in the row it names, as a Parent::Hidden where the
      # association's read leaves the row out (seen), or why there is none.
      # One query finds every row the keys name. A key is matched by its
      # text: a polymorphic id column is often text, so that it can name
      # rows of tables whose keys are integers and of tables whose keys are
      # not, and its "12" names the row whose integer key is 12, as the
      # query reads it.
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
          parents = readable(klass, [primary_key, *columns]).where(primary_key => wanted)
          klass.with_connection { _1.select_all(parents.arel, "Rowshape parents") }.each { rows[_1.fetch(primary_key).to_s] = _1 }
        end
        visible = seen(klass, reflection, primary_key, wanted.select { rows.key?(_1.to_s) })
        keys.map do |key|
          next Parent::NONE if key.nil?

          row = rows.fetch(key.to_s, nil)
          next Parent::MISSING unless row

          visible.nil? || visible.include?(key.to_s) ? row : Parent::Hidden.new(state: row)
        end
      end

      # The keys, as text, of the rows of +found+ that a read through
      # +reflection+ finds: the parent model's default scope, then the
      # association's own scope, as the association's reader applies them,
      # without their order. nil where neither scope can leave a row out,
      # which asks nothing: most parents have neither, and the scan then
      # sends no query for it.
      # @rbs klass: untyped
      # @rbs reflection: untyped
      # @rbs primary_key: String
      # @rbs found: Array[untyped]
      # @rbs return: Set[String]?
      def self.seen(klass, reflection, primary_key, found)
        return unless reflection.scope || scoped?(klass)
        return Set.new if found.empty?

        read = klass.default_scoped
        read = reflection.scope_for(read) if reflection.scope
        read = read.unscope(:order).where(primary_key => found).select(klass.arel_table[primary_key])
        klass.with_connection { _1.select_values(read.arel, "Rowshape parents seen") }.to_set(&:to_s)
      end

      # Whether +klass+ reads its table through a default scope: the
      # query of its default read differs from the scan's, which has none.
      # @rbs klass: untyped
      # @rbs return: bool
      def self.scoped?(klass) = klass.default_scoped.to_sql != klass.unscoped.to_sql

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

            tail = rows.fetch(-1)
            tip = key.map { tail[_1] }
            kept = part.sample ? rows.select { |row| part.sampled?(key.map { row[_1] }) } : rows
            batch = kept.map { Row.new(model, _1, records) }
            with_parents(model, batch) if records
            block.call(batch, tip, rows.size)
            break if rows.size < size

            last = tip
          end
        end
      end

      # Loads each record's parent through each belongs_to for the batch at
      # once, one query per association, as an includes of the app's would.
      # A Rails app requires every belongs_to, so each row's validations ask
      # for each parent, and a validator can read one: the rule sent a query
      # for each parent of each row, which on a Postgres copy was nine
      # tenths of the scan of a table with two parents. The record holds the
      # parent its reader gives, through the association's scope and the
      # parent's default scope, so a verdict is the one the row's own reads
      # give. A parent that cannot be loaded for the batch, such as a row of
      # a class the code no longer has, is left for each record to read as
      # the app does, and so is a polymorphic one whose type names no model.
      #
      # Only a parent a validator names is loaded: a required belongs_to
      # adds one. The library app requires none, its validations read no
      # parent, and loading each batch's members anyway made its scan with
      # the rule a seventh slower on SQLite. A block that reads an optional
      # parent reads it row by row, as before.
      # @rbs model: untyped
      # @rbs batch: Array[Row]
      # @rbs return: void
      def self.with_parents(model, batch)
        records = batch.filter_map(&:built)
        return if records.empty?

        model.reflect_on_all_associations(:belongs_to).each do |reflection|
          next if model.validators_on(reflection.name).empty?

          owners = reflection.polymorphic? ? records.select { model_named(model, _1[reflection.foreign_type]) } : records
          preload(owners, reflection.name)
        end
      end

      # The fewest records with_parents loads apart once a load of more has
      # failed: below it each record reads its own parent.
      SPLIT = 16 #: Integer

      # Loads the parent +name+ of each of +owners+, and where one parent
      # cannot be loaded, the parents of each half of them, so the few rows
      # whose parent is of a class the code no longer has cost a few loads
      # of halves, not a load for each row of each batch they are in. On
      # the billing stand-in, four plans of such a class put one in nearly
      # every batch of subscriptions.
      # @rbs owners: Array[untyped]
      # @rbs name: Symbol
      # @rbs return: void
      def self.preload(owners, name)
        ::ActiveRecord::Associations::Preloader.new(records: owners, associations: name).call
      rescue StandardError
        return if owners.size < SPLIT

        half = owners.size / 2
        preload(owners.first(half), name)
        preload(owners.drop(half), name)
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
      # stops it at once, not after hours of the tables before. A bound
      # bounds every table a scan reads, and a key type that casts it to
      # nil, as Postgres's uuid casts a number, would read no row of the
      # table in every part: the parts' files would merge into a file that
      # holds none of its rows and says nothing of it.
      # @rbs model: untyped
      # @rbs part: Part
      # @rbs return: void
      def self.key_bounds(model, part)
        key = key(model).fetch(0)
        type = model.type_for_attribute(key)
        [part.from, part.to].each do |bound|
          next if bound.nil?
          raise Error, "#{model.table_name}.#{key} is an integer, and #{bound} is none" if model.columns_hash.fetch(key).type == :integer && !bound.is_a?(Integer)
          raise Error, "#{model.table_name}.#{key} holds #{type.type} keys, and #{bound} is none" if type.cast(bound).nil?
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

      # Runs +block+ with a connection to the database +config+ names, the
      # database of one version's schema, opened apart from the app's
      # connections and closed after: a Hash of settings, a URL, or the name
      # of an environment of the app's database configuration, such as
      # test, whose database of +model+'s name, or of the app's first when
      # no model is given, it opens. The copy's own
      # connections are never touched, so the scan reads the copy as the
      # app connects to it.
      #
      # A database of another adapter than the copy's is refused: their
      # columns, indexes, and checks are not written alike. So is one that
      # holds no table, or a SQLite file that is not there, which SQLite
      # would make empty: a schema mistyped would show no constraint at all.
      # @rbs config: untyped
      # @rbs model: untyped
      # @rbs &block: (untyped) -> untyped
      # @rbs return: untyped
      def self.with_schema(config, model, &block)
        model ||= ::ActiveRecord::Base
        resolved = schema_config(config, model)
        if resolved.adapter == "sqlite3" && !resolved.database.to_s.start_with?(":memory:", "file:") && !::File.exist?(resolved.database.to_s)
          raise Error, "no database #{resolved.database} to read the schema from"
        end

        handler = ::ActiveRecord::ConnectionAdapters::ConnectionHandler.new
        begin
          pool = handler.establish_connection(resolved, owner_name: "Rowshape::Schema")
          pool.with_connection do |schema|
            ours, theirs = model.with_connection(&:adapter_name), schema.adapter_name
            raise Error, "the schema's database is #{theirs} and the copy's #{ours}, whose schemas are not written alike" unless ours == theirs
            raise Error, "the schema's database #{resolved.database} holds no table" if schema.data_sources.empty?

            block.call(schema)
          end
        ensure
          handler.clear_all_connections!
        end
      end

      # The configuration +config+ names (with_schema).
      # @rbs config: untyped
      # @rbs model: untyped
      # @rbs return: untyped
      def self.schema_config(config, model)
        return ::ActiveRecord::Base.configurations.resolve(config) unless config.is_a?(::String) && !config.include?(":")

        name = model.connection_db_config.name
        ::ActiveRecord::Base.configurations.configs_for(env_name: config, name:) or
          raise Error, "no database #{name} in the #{config} environment of the app's database configuration; name another environment or a URL"
      end

      # The constraints of +model+'s table, planned and not counted: each
      # uniqueness validator the code declares on the table's classes, and,
      # with a connection to a +schema+, each NOT NULL, unique index, check,
      # and foreign key that schema declares on the table and the copy
      # lacks. A constraint that reads a column +except+ leaves out is left
      # out with it. Each counts the rows of +part+ that break it with one
      # query, on every row of the part: a sample is chosen by a digest of
      # the key, which SQL cannot compute.
      # @rbs model: untyped
      # @rbs schema: untyped
      # @rbs part: Part
      # @rbs except: Array[String]
      # @rbs return: Array[Constraint::Pending]
      def self.constraints(model, schema: nil, part: Part::WHOLE, except: [])
        name = model.table_name
        left_out = ->(column) { except.include?("#{name}.#{column}") }
        pending = uniqueness(model, part, left_out)
        pending += model.with_connection { declared(model, _1, schema, part, left_out) } if schema&.data_source_exists?(name)
        Constraint.numbered(pending.map(&:name)).each_with_index.map do |renamed, at|
          raise Error, "#{name} has a constraint whose name holds a space or a comma: #{renamed}" unless Constraint.parts(name, renamed)

          pending.fetch(at).with(name: renamed)
        end
      end

      # A uniqueness validator runs on a stored row's valid? unless its on:
      # leaves out :update. Validators of the table's subclasses follow its
      # own, by name, so the order is the same on every run.
      # @rbs model: untyped
      # @rbs part: Part
      # @rbs left_out: ^(String) -> bool
      # @rbs return: Array[Constraint::Pending]
      def self.uniqueness(model, part, left_out)
        classes = [model, *model.descendants.sort_by { _1.name.to_s }]
        validators = classes.flat_map { |klass| klass.validators.grep(::ActiveRecord::Validations::UniquenessValidator).map { [_1, declaring(klass, _1)] } }.uniq(&:first)
        validators.flat_map do |validator, declaring|
          on = validator.options[:on]
          next [] if on && !Array(on).include?(:update)

          validator.attributes.filter_map { |attribute| unique(model, validator, declaring, attribute.to_s, part, left_out) }
        end
      end

      # The class that declares +validator+, which +klass+ holds: the
      # highest of +klass+ and its superclasses that holds it. A validator
      # keeps the class in no option it shows, and a subclass holds every
      # validator of its superclass.
      # @rbs klass: untyped
      # @rbs validator: untyped
      # @rbs return: untyped
      def self.declaring(klass, validator)
        klass = klass.superclass while klass.superclass.respond_to?(:validators) && klass.superclass.validators.include?(validator)
        klass
      end

      # One attribute of a uniqueness validator, named by the attribute, its
      # scope, and the class that declares it when that is a subclass of
      # +model+. A row breaks it, as Rails' validator says, when another row
      # of the validator's finder class, one that its conditions keep,
      # holds the same values. SQL counts that only where it compares the
      # values the query of the validator compares, so an option it cannot
      # follow is a reason:
      #
      # - if and unless run Ruby on the row, and so do conditions that take
      #   the record.
      # - allow_blank skips a value Ruby calls blank, whitespace of any
      #   script included, which no SQL of every database matches.
      # - An attribute or a scope named by its association is read through
      #   the parent row, so a row whose parent is gone compares as nil.
      # - An attribute type that is not the column's own, such as one
      #   normalizes, an enum, or encrypts decorates, changes the value
      #   before the query compares it.
      #
      # The values each row holds are the ones compared: a before_validation
      # that rewrites one before the validator runs is not followed.
      # @rbs model: untyped
      # @rbs validator: untyped
      # @rbs declaring: untyped
      # @rbs attribute: String
      # @rbs part: Part
      # @rbs left_out: ^(String) -> bool
      # @rbs return: Constraint::Pending?
      def self.unique(model, validator, declaring, attribute, part, left_out)
        options = validator.options
        finder = declaring.abstract_class? ? model.base_class : declaring
        scope = column_names(options[:scope])
        named = [attribute, *scope]
        return if named.any?(&left_out)

        of = declaring < model ? " of #{declaring.name}" : ""
        name = "#{model.table_name} uniqueness #{attribute}#{" scope #{scope.join(",")}" unless scope.empty?}#{of}"
        conditions = options[:conditions]
        reason = if options[:if] then "if"
        elsif options[:unless] then "unless"
        elsif conditions && conditions.arity != 0 then "conditions"
        elsif options[:allow_blank] then "allow_blank"
        elsif named.any? { finder._reflect_on_association(_1) } then "association"
        elsif named.any? { !model.columns_hash.key?(_1) } then "no column"
        elsif named.any? { !own_type?(finder, _1) } then "type"
        end
        return Constraint::Pending.new(name:, reason:, count: nil) if reason

        Constraint::Pending.new(name:, reason: nil, count: -> { count(model, unique_query(model, finder, declaring, validator, named, part)) })
      end

      # Whether +model+ reads column +name+ through the type the connection
      # gives the column, so a value the query compares is the value stored.
      # @rbs model: untyped
      # @rbs name: String
      # @rbs return: bool
      def self.own_type?(model, name)
        column = model.columns_hash.fetch(name)
        # Rails 8.1 keeps the type on the column; an earlier one asks the
        # connection for the type of its SQL type.
        cast = (column.cast_type if column.respond_to?(:cast_type)) || model.with_connection { _1.lookup_cast_type(column.sql_type) }
        model.type_for_attribute(name).instance_of?(cast.class)
      end

      # The query that counts the rows of +part+ a uniqueness validator
      # finds taken. It groups the finder's rows by what the validator
      # compares: the attribute as the connection compares it for the
      # validator's case_sensitive (lower-cased, or as binary on MySQL), and
      # each scope column as it is, with NULL equal to NULL, as Rails'
      # query compares a nil. In a group, c rows meet the conditions, s
      # rows are rows the validator runs on in the part, and sc are both. A
      # row of s is taken when another row of c holds its values: every row
      # of s when c is 2 or more, and the s rows that are not the c row when
      # c is 1.
      # @rbs model: untyped
      # @rbs finder: untyped
      # @rbs declaring: untyped
      # @rbs validator: untyped
      # @rbs named: Array[String]
      # @rbs part: Part
      # @rbs return: String
      def self.unique_query(model, finder, declaring, validator, named, part)
        options = validator.options
        table = finder.arel_table
        group = finder.with_connection do |connection|
          value = ::Arel::Nodes.build_quoted("")
          named.each_with_index.map do |column, at|
            attribute = table[column]
            next attribute unless at.zero?

            node = if !options.key?(:case_sensitive) then connection.default_uniqueness_comparison(attribute, value)
            elsif options[:case_sensitive] then connection.case_sensitive_comparison(attribute, value)
            else connection.case_insensitive_comparison(attribute, value)
            end
            node.right.is_a?(::Arel::Nodes::Bin) ? ::Arel::Nodes::Bin.new(node.left) : node.left
          end
        end
        conditions = options[:conditions]
        kept = conditions ? among(finder, finder.unscoped.instance_exec(&conditions)) : "1=1"
        subject = subject(model, declaring, part)
        rows = finder.unscoped
        rows = rows.where(table[named.fetch(0)].not_eq(nil)) if options[:allow_nil]
        sums = "SUM(CASE WHEN #{kept} THEN 1 ELSE 0 END) AS c, SUM(CASE WHEN #{subject} THEN 1 ELSE 0 END) AS s, " \
          "SUM(CASE WHEN #{kept} AND #{subject} THEN 1 ELSE 0 END) AS sc"
        inner = rows.select(::Arel.sql(sums)).group(group).having(::Arel.sql("COUNT(*) > 1"))
        # The alias is no word a server keeps: MySQL 8 reserves GROUPS.
        "SELECT COALESCE(SUM(CASE WHEN c >= 2 THEN s ELSE s - sc END), 0) FROM (#{inner.to_sql}) taken WHERE c >= 1"
      end

      # The SQL that says a row is one the scan reads of +part+ and that
      # +declaring+'s validators run on: a row of +declaring+ when it is a
      # subclass of +model+, else of +model+, and, in a table of several
      # classes, of a class the code has, since a row of another class is
      # never built and never validated.
      # @rbs model: untyped
      # @rbs declaring: untyped
      # @rbs part: Part
      # @rbs return: String
      def self.subject(model, declaring, part)
        klass = declaring < model ? declaring : model
        relation = within(klass.unscoped, model, key(model).fetch(0), part)
        if klass == klass.base_class && klass.columns_hash.key?(klass.inheritance_column)
          relation = relation.where(klass.inheritance_column => [nil, "", *[klass, *klass.descendants].map(&:sti_name)])
        end
        relation.where_clause.empty? ? "1=1" : among(model, relation)
      end

      # The SQL that says a row of +model+'s table is one of +relation+'s:
      # the relation's own conditions on the row, where they read the
      # row's table alone, and else its key among the relation's keys. A
      # constraint's query asks it of each row it groups, and Postgres
      # runs a key IN a subquery as a list it hashes only while the list
      # fits its work_mem: on the billing stand-in, the million keys of a
      # part of its invoices did not, each row scanned the list again, and
      # the count of one unique index had not ended after ten minutes.
      # @rbs model: untyped
      # @rbs relation: untyped
      # @rbs return: String
      def self.among(model, relation)
        if own?(model, relation)
          # In parentheses, as the callers join it to others with AND.
          return "(#{model.with_connection { |connection| connection.unprepared_statement { connection.to_sql(relation.where_clause.ast) } }})"
        end

        key = key(model)
        columns = model.with_connection { |connection| key.map { connection.quote_table_name("#{model.table_name}.#{_1}") } }
        "(#{columns.join(", ")}) IN (#{relation.unscope(:select).select(key).to_sql})"
      end

      # Whether +relation+ is rows of +model+'s table that its conditions
      # alone choose: no join, no other source, no grouping or limit, so
      # each condition reads a column of the row it is asked of.
      # @rbs model: untyped
      # @rbs relation: untyped
      # @rbs return: bool
      def self.own?(model, relation)
        relation.table_name == model.table_name && relation.joins_values.empty? && relation.left_outer_joins_values.empty? &&
          relation.from_clause.empty? && relation.group_values.empty? && relation.having_clause.empty? &&
          relation.limit_value.nil? && relation.offset_value.nil? && !relation.where_clause.empty?
      end

      # The NOT NULLs, unique indexes, checks, and foreign keys of
      # +model+'s table that +schema+ declares and +copy+, the copy's
      # connection, lacks. A check or a foreign key the copy holds but has
      # not validated is lacking: its rows were never checked.
      # @rbs model: untyped
      # @rbs copy: untyped
      # @rbs schema: untyped
      # @rbs part: Part
      # @rbs left_out: ^(String) -> bool
      # @rbs return: Array[Constraint::Pending]
      def self.declared(model, copy, schema, part, left_out)
        name = model.table_name
        rows = within(model.unscoped, model, key(model).fetch(0), part)
        subject = rows.where_clause.empty? ? "1=1" : among(model, rows)
        columns = copy.columns(name).to_h { [_1.name, _1] }
        not_null(model, schema, rows, columns, left_out) +
          unique_indexes(model, copy, schema, subject, columns, left_out) +
          checks(model, copy, schema, rows) +
          foreign_keys(model, copy, schema, rows, columns, left_out)
      end

      # A NOT NULL the schema declares on a column the copy lets be NULL.
      # @rbs model: untyped
      # @rbs schema: untyped
      # @rbs rows: untyped
      # @rbs columns: Hash[String, untyped]
      # @rbs left_out: ^(String) -> bool
      # @rbs return: Array[Constraint::Pending]
      def self.not_null(model, schema, rows, columns, left_out)
        schema.columns(model.table_name).filter_map do |column|
          ours = columns[column.name]
          next if column.null || left_out.call(column.name) || (ours && !ours.null)

          name = "#{model.table_name}.#{column.name} not null"
          next Constraint::Pending.new(name:, reason: "no column", count: nil) unless ours

          Constraint::Pending.new(name:, reason: nil, count: -> { count(model, rows.where(column.name => nil).select("COUNT(*)").to_sql) })
        end
      end

      # A unique index of the schema that no unique index of the copy
      # covers: one with no condition, on some of its columns, that treats
      # NULLs as it does or as equal. A plain index is named by its
      # columns, and one with a condition or on an expression by its name.
      # A row breaks it when another row of the table holds the same
      # values, NULLs apart unless the index treats them as equal, among
      # the rows its condition keeps.
      # @rbs model: untyped
      # @rbs copy: untyped
      # @rbs schema: untyped
      # @rbs subject: String
      # @rbs columns: Hash[String, untyped]
      # @rbs left_out: ^(String) -> bool
      # @rbs return: Array[Constraint::Pending]
      def self.unique_indexes(model, copy, schema, subject, columns, left_out)
        table = model.table_name
        ours = copy.indexes(table).select(&:unique)
        schema.indexes(table).select(&:unique).filter_map do |index|
          named = index.columns
          next if named.is_a?(::Array) && named.any?(&left_out)
          next if ours.any? { covers?(_1, index) }

          name = named.is_a?(::Array) && index.where.nil? ? "#{table} unique #{named.join(",")}" : "#{table} unique index #{index.name}"
          reason = if !named.is_a?(::Array) then "expression"
          elsif index.lengths.is_a?(::Hash) ? !index.lengths.empty? : !index.lengths.nil? then "lengths"
          elsif named.any? { !columns.key?(_1) } then "no column"
          end
          next Constraint::Pending.new(name:, reason:, count: nil) if reason

          Constraint::Pending.new(name:, reason: nil, count: -> { count(model, index_query(model, index, named, subject)) })
        end
      end

      # @rbs ours: untyped
      # @rbs index: untyped
      # @rbs return: bool
      def self.covers?(ours, index)
        return ours.columns == index.columns && ours.where == index.where unless ours.columns.is_a?(::Array) && index.columns.is_a?(::Array)

        (ours.where.nil? || ours.where == index.where) && (ours.columns - index.columns).empty? && (!equal_nulls?(index) || equal_nulls?(ours))
      end

      # @rbs index: untyped
      # @rbs return: bool
      def self.equal_nulls?(index) = index.respond_to?(:nulls_not_distinct) && index.nulls_not_distinct ? true : false

      # @rbs model: untyped
      # @rbs index: untyped
      # @rbs named: Array[String]
      # @rbs subject: String
      # @rbs return: String
      def self.index_query(model, index, named, subject)
        base = model.base_class
        table = base.arel_table
        rows = base.unscoped
        rows = named.reduce(rows) { |kept, column| kept.where(table[column].not_eq(nil)) } unless equal_nulls?(index) #: untyped
        rows = rows.where(::Arel.sql(index.where)) if index.where
        inner = rows.select(::Arel.sql("SUM(CASE WHEN #{subject} THEN 1 ELSE 0 END) AS s")).group(named.map { table[_1] }).having(::Arel.sql("COUNT(*) > 1"))
        "SELECT COALESCE(SUM(s), 0) FROM (#{inner.to_sql}) taken"
      end

      # A check of the schema whose expression no validated check of the
      # copy has. A row breaks it when its expression is false; a NULL
      # passes a check, so NOT of it keeps only the false rows.
      # @rbs model: untyped
      # @rbs copy: untyped
      # @rbs schema: untyped
      # @rbs rows: untyped
      # @rbs return: Array[Constraint::Pending]
      def self.checks(model, copy, schema, rows)
        table = model.table_name
        return [] unless schema.supports_check_constraints? && copy.supports_check_constraints?

        ours = copy.check_constraints(table).select { validated?(_1) }.map { _1.expression.split.join(" ") }
        schema.check_constraints(table).filter_map do |check|
          next if ours.include?(check.expression.split.join(" "))

          Constraint::Pending.new(name: "#{table} check #{check.name}", reason: nil,
            count: -> { count(model, rows.where(::Arel.sql("NOT (#{check.expression})")).select("COUNT(*)").to_sql) })
        end
      end

      # A foreign key of the schema that no validated foreign key of the
      # copy has: the same columns, to the same table and key. A row breaks
      # it when its columns are all set and no row of the parent table holds
      # them.
      # @rbs model: untyped
      # @rbs copy: untyped
      # @rbs schema: untyped
      # @rbs rows: untyped
      # @rbs columns: Hash[String, untyped]
      # @rbs left_out: ^(String) -> bool
      # @rbs return: Array[Constraint::Pending]
      def self.foreign_keys(model, copy, schema, rows, columns, left_out)
        table = model.table_name
        return [] unless schema.supports_foreign_keys? && copy.supports_foreign_keys?

        ours = copy.foreign_keys(table).select { validated?(_1) }.map { [column_names(_1.column), _1.to_table, column_names(_1.primary_key)] }
        schema.foreign_keys(table).filter_map do |foreign|
          named, parent, key = column_names(foreign.column), foreign.to_table, column_names(foreign.primary_key)
          next if named.any?(&left_out) || ours.include?([named, parent, key])

          name = "#{table} foreign key #{named.join(",")}"
          reason = if named.any? { !columns.key?(_1) } then "no column"
          elsif !copy.data_source_exists?(parent) then "no table"
          elsif key.any? { !copy.column_exists?(parent, _1) } then "no column"
          end
          next Constraint::Pending.new(name:, reason:, count: nil) if reason

          pairs = named.zip(key).map do |column, to|
            "rowshape_parent.#{copy.quote_column_name(to)} = #{copy.quote_table_name("#{table}.#{column}")}"
          end
          missing = "NOT EXISTS (SELECT 1 FROM #{copy.quote_table_name(parent)} rowshape_parent WHERE #{pairs.join(" AND ")})"
          set = named.reduce(rows) { |kept, column| kept.where.not(column => nil) } #: untyped
          Constraint::Pending.new(name:, reason: nil, count: -> { count(model, set.where(::Arel.sql(missing)).select("COUNT(*)").to_sql) })
        end
      end

      # A column or the columns of a key, as a foreign key names them.
      # @rbs columns: untyped
      # @rbs return: Array[String]
      def self.column_names(columns) = Array(columns).map { String(_1) }

      # @rbs definition: untyped
      # @rbs return: bool
      def self.validated?(definition) = !definition.respond_to?(:validated?) || definition.validated? ? true : false

      # The one number +sql+ gives, read with writes refused.
      # @rbs model: untyped
      # @rbs sql: String
      # @rbs return: Integer
      def self.count(model, sql)
        ::ActiveRecord::Base.while_preventing_writes do
          Integer(model.with_connection { _1.select_value(sql, "Rowshape constraint") })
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
      #
      # A shape leaves out every column of the key, so a row of one holds
      # none. A key the database makes needs nothing. A key it does not
      # make, text or several columns, is the test's to give in +row+, and
      # the database refuses the row without it.
      # @rbs model: untyped
      # @rbs row: Hash[String | Symbol, untyped]
      # @rbs return: untyped
      def self.plant(model, row)
        raise InProduction, "Rowshape.plant writes rows that today's code does not make, and a production database is no place for them" if production?

        table = model.arel_table
        columns = model.columns_hash
        fields = row.map do |name, value|
          column = columns[name.to_s] or raise Error, "#{model.table_name} has no column #{name}"
          [table[column.name], stored(column, value, json: json?(model, column))] #: [untyped, untyped]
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
      # @rbs json: bool
      # @rbs return: untyped
      def self.stored(column, value, json:)
        type = column.type
        if TIMES.include?(type)
          time = Kinds::Moment.at(value)
          return value unless time

          type == :date ? time.to_date : time
        elsif json && !value.nil? && !value.is_a?(::String)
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
        kind = encrypted?(model, name) ? :other : kind(column, name, references, json: json?(model, column))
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
      # @rbs json: bool
      # @rbs return: Symbol
      def self.kind(column, name, references, json:)
        type = column.type
        # A Postgres array names the type of its items, and its value is
        # the text {1,2}, which read as one integer is never one.
        return :other if column.respond_to?(:array?) && column.array?
        return :reference if references.include?(name) || name.end_with?("_id")
        return :time if TIMES.include?(type)
        return type if %i[boolean integer].include?(type)
        return :json if json
        return :string if %i[string text].include?(type)

        :other
      end

      # Whether +column+ holds JSON as the code reads it: a json or jsonb
      # column, or a text column the model declares json. MariaDB keeps a
      # JSON column as LONGTEXT with a check, which its driver and the
      # schema call text, so an app there declares the attribute json, and
      # the code reads the column as JSON.
      # @rbs model: untyped
      # @rbs column: untyped
      # @rbs return: bool
      def self.json?(model, column)
        return true if %i[json jsonb].include?(column.type)

        %i[string text].include?(column.type) && model.type_for_attribute(column.name.to_s).type == :json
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
