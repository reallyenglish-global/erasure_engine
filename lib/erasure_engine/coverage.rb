# frozen_string_literal: true

module ErasureEngine
  # Compares a manifest with the database it is about. A table nobody
  # classified, or a personal looking column nobody looked at, stops everything.
  class Coverage
    INTERNAL = %w[schema_migrations ar_internal_metadata erasure_requests erasure_receipts].freeze
    PERSONAL = /email|name|phone|(\A|_)ip(\z|_)|address|login|token|password|birth/

    def initialize(manifest, db)
      @manifest = manifest
      @db = db
    end

    def check!
      raise Invalid, 'no subject table' unless @manifest.subject_table

      # In this order: columns can only be read once every table is known.
      { 'undeclared tables' => -> { tables - declared }, 'unknown tables' => -> { declared - tables },
        'unknown columns' => -> { unknown_columns }, 'unreviewed columns' => -> { unreviewed_columns },
        'undeclared files' => -> { undeclared_files } }.each do |problem, find|
        names = find.call
        raise Invalid, "#{problem}: #{names.sort.join(', ')}" if names.any?
      end
    end

    private

    def tables = @tables ||= @db.tables - INTERNAL
    def declared = @manifest.rules.map(&:table).uniq
    def columns(table) = @db.columns(table).map(&:name)

    def unknown_columns
      @manifest.rules.flat_map { |rule| ((rule.set.keys + rule.reviewed) - columns(rule.table)).map { |column| "#{rule.table}.#{column}" } }
    end

    # Rows of a table that is only ever erased are gone, columns and all. Any
    # other table keeps rows, so each personal looking column must be replaced
    # by a scrub or named as reviewed.
    def unreviewed_columns
      @manifest.rules.group_by(&:table).flat_map do |table, rules|
        next [] if rules.all? { |rule| %i[erase files].include?(rule.kind) }

        accounted = rules.flat_map { |rule| rule.set.keys + rule.reviewed }
        (columns(table).grep(PERSONAL) - accounted).map { |column| "#{table}.#{column}" }
      end
    end

    # Read from the rows, so it also holds for attachments declared in code
    # that the manifest author never saw.
    def undeclared_files
      return [] unless tables.include?(Rule::ATTACHMENTS)

      stored = @db.select_rows("SELECT DISTINCT record_type, name FROM #{Rule::ATTACHMENTS}").map { |type, name| "#{type}.#{name}" }
      stored - @manifest.file_kinds
    end
  end
end
