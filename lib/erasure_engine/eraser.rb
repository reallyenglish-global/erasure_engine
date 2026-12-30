# frozen_string_literal: true

module ErasureEngine
  # Carries out one request. Safe to run again at any point: every step only
  # touches what is still there, and the request row is locked while it works.
  class Eraser
    REASONS = { ActiveRecord::InvalidForeignKey => 'foreign_key', ActiveRecord::RecordNotUnique => 'not_unique',
                ActiveRecord::QueryCanceled => 'timeout', ActiveRecord::LockWaitTimeout => 'timeout',
                ActiveRecord::Deadlocked => 'timeout', ActiveRecord::StatementInvalid => 'statement_invalid' }.freeze

    def initialize(request, manifest: ErasureEngine.manifest, batch_size: 1000)
      @request = request
      @manifest = manifest
      @batch_size = batch_size
    end

    # @return [String] the state of the request afterwards
    # @raise [Invalid] the manifest does not cover the database: nothing changed
    # @raise [StepFailed] a step failed after the lock: run again to continue
    def run(now: Time.current)
      return @request.state if @request.reload.finished?

      @manifest.check!(db)
      return @request.state unless @request.locked? || lock(now)

      @manifest.steps.each.with_index(1) { |rule, step| apply(rule, step) }
      complete
      @request.state
    end

    private

    def db = ErasureRequest.connection
    def id = @request.subject_id

    # The point of no return. The date and the hold are read again under the
    # row lock, so a hold placed a moment earlier wins.
    def lock(now)
      @request.with_lock do
        next false unless @request.due?(now)

        counts = counted
        @request.update!(state: 'locked', locked_at: now, manifest_sha256: @manifest.sha256)
        @request.receipt!('locked', counts: counts)
        true
      end
    end

    # Rows per table before anything changes. A rule on the subject table can
    # only ever be about one row: more means its predicate names other people.
    def counted
      @manifest.rules.each_with_object(Hash.new(0)) do |rule, counts|
        rows = rule.count(db, id) or next
        raise Invalid, "a rule on #{rule.table} matches #{rows} rows for one person" if rule.table == @manifest.subject_table && rows > 1

        counts[rule.table] += rows
      end
    end

    # One transaction per batch, with its receipt, so a count is never lost and
    # never recorded for work that was rolled back.
    def apply(rule, step)
      after = nil
      loop do
        rows = @request.with_lock do
          rows, after = rule.batch(db, id, limit: @batch_size, after: after)
          @request.receipt!(rule.kind.to_s, step: step, table_name: rule.table, row_count: rows) if rows.positive?
          rows
        end
        break if rows < @batch_size
      end
    rescue StandardError => e
      reason = REASONS.find { |error, _| e.is_a?(error) }&.last || 'unexpected'
      @request.receipt!('failed', step: step, table_name: rule.table, reason: reason)
      raise StepFailed, "step #{step} (#{rule.kind} #{rule.table}): #{reason}", cause: nil
    end

    # Erased is only said after looking: no row left to delete, no value left
    # that differs from its replacement.
    def complete
      left = @manifest.steps.each_with_object(Hash.new(0)) { |rule, counts| counts[rule.table] += rule.residual(db, id) }.select { |_, rows| rows.positive? }
      if left.any?
        @request.receipt!('failed', reason: 'residual_rows', counts: left)
        raise StepFailed, 'check: residual_rows'
      end

      @request.with_lock do
        next if @request.finished?

        done = ErasureReceipt.where(ref: @request.ref, event: %w[erase scrub files]).group(:table_name).sum(:row_count)
        @request.update!(state: 'erased', completed_at: Time.current)
        @request.receipt!('erased', counts: done)
      end
    end
  end
end
