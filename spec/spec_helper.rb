# frozen_string_literal: true

ENV['RAILS_ENV'] = 'test'
require_relative 'dummy/config/environment'
require_relative 'support/application'

# A fresh database for every run: Active Storage's migration, the engine's own,
# then the tables of the dummy application.
config = ActiveRecord::Base.connection_db_config
abort 'Expected erasure_engine_test' unless Rails.env.test? && config.database == 'erasure_engine_test'

begin
  ActiveRecord::Base.connection.current_database
rescue ActiveRecord::NoDatabaseError
  ActiveRecord::Tasks::DatabaseTasks.create(config)
  ActiveRecord::Base.establish_connection
end
db = ActiveRecord::Base.connection
abort 'Unexpected connected database' unless db.current_database == 'erasure_engine_test'

db.execute('DROP SCHEMA public CASCADE; CREATE SCHEMA public')
ActiveRecord::Migration.verbose = false
[ActiveStorage::Engine, ErasureEngine::Engine].each do |engine|
  ActiveRecord::MigrationContext.new(engine.root.join('db/migrate').to_s).migrate
end
ActiveRecord::Schema.define do
  create_table :learners do |t|
    t.string :name, :phone, :locale
    t.string :email, index: { unique: true }
  end
  create_table(:courses) { |t| t.bigint :learner_id, null: false }
  create_table :events do |t|
    t.bigint :course_id, null: false
    t.string :kind
  end
  create_table :comments do |t|
    t.bigint :learner_id, null: false
    t.text :body
  end
  create_table :payments do |t|
    t.bigint :learner_id, null: false
    t.string :payer_name
    t.integer :amount
  end
  create_table(:lessons) { |t| t.string :title }
end
APPLICATION_TABLES = %w[learners courses events comments payments lessons].freeze

RSpec.configure do |config|
  config.disable_monkey_patching!
  config.order = :random

  # Erasure commits step by step, so examples commit and clean up. TRUNCATE is
  # not stopped by the row trigger on receipts.
  config.after do
    tables = APPLICATION_TABLES + %w[erasure_requests erasure_receipts active_storage_attachments active_storage_blobs]
    ApplicationRecord.connection.execute("TRUNCATE #{tables.join(', ')} RESTART IDENTITY CASCADE")
    FileUtils.rm_rf(Rails.root.join('tmp/storage'))
  end
end
