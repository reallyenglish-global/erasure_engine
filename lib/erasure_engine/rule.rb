# frozen_string_literal: true

module ErasureEngine
  # An SQL expression used as a replacement value. The row is available as `t`.
  Sql = Data.define(:expression)

  # What happens to one person's rows in one table. Predicates and expressions
  # are SQL written by the application, never input from a request. The row is
  # available as `t` and the person's local id as `:id`.
  class Rule
    NAME = /\A[a-z_][a-z0-9_]*\z/
    KEEP_REASONS = %w[statutory customer_reporting legal_claim security].freeze
    ATTACHMENTS = 'active_storage_attachments'

    attr_reader :kind, :table, :where, :set, :reason, :reviewed

    # @param options [Hash] :where, :set, :reason and :reviewed, as the kind needs
    def initialize(kind:, table:, **options)
      options.assert_valid_keys(:where, :set, :reason, :reviewed)
      @kind = kind
      @table = table
      @where = options[:where]
      @set = options.fetch(:set, {}).transform_keys(&:to_s)
      @reason = options[:reason]
      @reviewed = options.fetch(:reviewed, []).map(&:to_s)
      validate!
    end

    # Changes the person's rows in this step. Shared and kept tables have none.
    def step? = %i[erase scrub files].include?(kind)

    # What the manifest digest is taken over.
    def to_h
      { kind: kind, table: table, where: where, reason: reason, reviewed: reviewed.sort,
        set: set.transform_values { |value| value.is_a?(Sql) ? { sql: value.expression } : value } }
    end

    # @return [Integer, nil] rows of this person the rule applies to
    def count(db, id)
      db.select_value("SELECT COUNT(*) FROM #{from(db)} WHERE #{predicate(id)}") if where
    end

    # @return [Integer] rows that an erasure should have changed and did not
    def residual(db, id)
      return 0 unless step?

      db.select_value("SELECT COUNT(*) FROM #{from(db)} WHERE #{pending(db, id)}")
    end

    # Changes at most `limit` rows. Scrubbing walks forward from `after`, so a
    # replacement that never settles ends the walk and fails the final check.
    # @return [Array(Integer, Object)] rows changed and the last key seen
    def batch(db, id, limit:, after: nil)
      return purge_files(db, id, limit) if kind == :files

      key = db.primary_key(table)
      return [db.update(statement(db, pending(db, id))), nil] unless key.is_a?(String)

      key = "t.#{db.quote_column_name(key)}"
      cursor = after && kind == :scrub ? " AND #{key} > #{db.quote(after)}" : ''
      chosen = "SELECT #{key} FROM #{from(db)} WHERE (#{pending(db, id)})#{cursor} ORDER BY #{key} LIMIT #{Integer(limit)}"
      keys = db.select_values("#{statement(db, "#{key} IN (#{chosen})")} RETURNING #{key}")
      [keys.size, keys.max]
    end

    private

    def validate!
      raise Invalid, "not a table name: #{table.inspect}" unless NAME.match?(table)
      raise Invalid, "keep needs a reason from: #{KEEP_REASONS.join(', ')}" if kind == :keep && KEEP_REASONS.exclude?(reason)
      raise Invalid, "scrub of #{table} sets nothing" if kind == :scrub && set.empty?
    end

    def from(db) = "#{db.quote_table_name(table)} t"

    def predicate(id) = "(#{where.gsub(/(?<!:):id\b/, Integer(id).to_s)})"

    # The person's rows that still need this rule applied.
    def pending(db, id)
      return predicate(id) unless kind == :scrub

      differs = assignments(db).map { |column, value| "t.#{column} IS DISTINCT FROM #{value}" }
      "#{predicate(id)} AND (#{differs.join(' OR ')})"
    end

    def statement(db, condition)
      return "DELETE FROM #{from(db)} WHERE #{condition}" unless kind == :scrub

      "UPDATE #{from(db)} SET #{assignments(db).map { |column, value| "#{column} = #{value}" }.join(', ')} WHERE #{condition}"
    end

    def assignments(db)
      set.map { |column, value| [db.quote_column_name(column), value.is_a?(Sql) ? "(#{value.expression})" : db.quote(value)] }
    end

    # The stored file goes first and deleting it twice is harmless, so an
    # interruption can leave a row without a file, never a file without a row.
    def purge_files(db, id, limit)
      ids = db.select_values("SELECT t.id FROM #{from(db)} WHERE #{predicate(id)} ORDER BY t.id LIMIT #{Integer(limit)}")
      ActiveStorage::Attachment.where(id: ids).includes(:blob).find_each do |attachment|
        blob = attachment.blob
        used_elsewhere = ActiveStorage::Attachment.where(blob_id: blob.id).where.not(id: attachment.id).exists?
        blob.delete unless used_elsewhere
        attachment.delete
        blob.destroy! unless used_elsewhere
      end
      [ids.size, nil]
    end
  end
end
