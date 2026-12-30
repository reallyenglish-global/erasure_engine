# frozen_string_literal: true

require 'digest'
require 'json'

module ErasureEngine
  # Everything an application decided about the personal data in its database:
  # for each table, whether a person's rows are erased, scrubbed, kept for a
  # stated reason, or are not about a person at all.
  class Manifest
    attr_reader :subject_table, :rules, :file_kinds

    def self.define(&)
      new.tap { |manifest| manifest.instance_eval(&) }.freeze
    end

    def initialize
      @rules = []
      @file_kinds = []
    end

    # The table whose `id` names the person in this application.
    def subject(table) = @subject_table = table

    # Deletes the person's rows.
    def erase(table, where:) = add(:erase, table, where: where)

    # Replaces values in the person's rows. Values are literals or `sql(...)`.
    def scrub(table, where:, set:, reviewed: []) = add(:scrub, table, where: where, set: set, reviewed: reviewed)

    # Leaves the person's rows as they are, for a reason from a fixed list.
    def keep(table, reason:, where: nil, reviewed: []) = add(:keep, table, where: where, reason: reason, reviewed: reviewed)

    # Tables that hold nothing about a person.
    def shared(*tables, reviewed: []) = tables.each { |table| add(:shared, table, reviewed: reviewed) }

    # Stored files attached to the person's records. `where` selects rows of
    # active_storage_attachments.
    def files(record_type, name, where: 't.record_id = :id')
      @file_kinds << "#{record_type}.#{name}"
      type, name = [record_type, name].map { |value| ApplicationRecord.connection.quote(value.to_s) }
      add(:files, Rule::ATTACHMENTS, where: "t.record_type = #{type} AND t.name = #{name} AND (#{where})")
    end

    # Stored files that are not about a person.
    def shared_files(record_type, name)
      @file_kinds << "#{record_type}.#{name}"
      add(:shared, Rule::ATTACHMENTS, reviewed: %w[name]) if rules.none? { |rule| rule.table == Rule::ATTACHMENTS }
    end

    def sql(expression) = Sql.new(expression)

    # Rules that change rows, in the order they were declared.
    def steps = rules.select(&:step?)

    # Raises ErasureEngine::Invalid unless the manifest accounts for every
    # table of the database. Run it in CI: it also runs before every erasure.
    def check!(db) = Coverage.new(self, db).check!

    # Identifies the rules an erasure ran under.
    def sha256
      Digest::SHA256.hexdigest(JSON.generate(subject: subject_table, files: file_kinds.sort, rules: rules.map(&:to_h)))
    end

    private

    def add(kind, table, **) = @rules << Rule.new(kind: kind, table: table, **)
  end
end
