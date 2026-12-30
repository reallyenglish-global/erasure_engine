# frozen_string_literal: true

require 'rails'
require 'active_record/railtie'
require 'active_storage/engine'
require 'erasure_engine'

module Dummy
  class Application < Rails::Application
    config.root = File.expand_path('..', __dir__)
    config.load_defaults 8.1
    config.eager_load = true
    config.active_storage.service = :test
    config.logger = ActiveSupport::Logger.new(IO::NULL)
    config.secret_key_base = 'dummy'
  end
end
