# frozen_string_literal: true

# Requests hold a local id and dates, receipts hold counts and fixed codes.
# Neither table has a column that can carry a name, an address or free text.
class CreateErasureEngineTables < ActiveRecord::Migration[8.1]
  EVENTS = %w[requested held released cancelled locked erase scrub files failed erased].freeze
  REASONS = %w[foreign_key not_unique timeout statement_invalid residual_rows unexpected].freeze

  def up
    create_table :erasure_requests do |t|
      t.string :ref, null: false, index: { unique: true }
      t.bigint :subject_id, null: false
      t.string :state, null: false, default: 'waiting'
      t.datetime :not_before, null: false
      t.datetime :held_at
      t.string :hold_code
      t.string :manifest_sha256
      t.datetime :locked_at
      t.datetime :completed_at
      t.timestamps
      t.check_constraint "state IN ('waiting', 'locked', 'erased', 'cancelled')", name: 'erasure_requests_state'
      t.check_constraint "hold_code ~ '^[a-z][a-z0-9_]{0,39}$'", name: 'erasure_requests_hold_code'
      t.index %i[state not_before]
    end

    create_table :erasure_receipts do |t|
      t.string :ref, null: false, index: true
      t.string :event, null: false
      t.integer :step
      t.string :table_name
      t.bigint :row_count, null: false, default: 0
      t.string :reason
      t.jsonb :counts
      t.string :manifest_sha256
      t.datetime :created_at, null: false
      t.check_constraint "event IN (#{list(EVENTS)})", name: 'erasure_receipts_event'
      t.check_constraint "reason IN (#{list(REASONS)})", name: 'erasure_receipts_reason'
      t.check_constraint "table_name ~ '^[a-z_][a-z0-9_]*$'", name: 'erasure_receipts_table_name'
    end

    execute <<~SQL.squish
      CREATE FUNCTION erasure_receipts_are_permanent() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'erasure receipts are permanent'; END $$
    SQL
    execute <<~SQL.squish
      CREATE TRIGGER erasure_receipts_permanent BEFORE UPDATE OR DELETE ON erasure_receipts
      FOR EACH ROW EXECUTE FUNCTION erasure_receipts_are_permanent()
    SQL
  end

  def down
    drop_table :erasure_receipts
    execute 'DROP FUNCTION erasure_receipts_are_permanent()'
    drop_table :erasure_requests
  end

  private

  def list(values) = values.map { |value| "'#{value}'" }.join(', ')
end
