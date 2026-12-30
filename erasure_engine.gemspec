# frozen_string_literal: true

require_relative 'lib/erasure_engine/version'

Gem::Specification.new do |spec|
  spec.name = 'erasure_engine'
  spec.version = ErasureEngine::VERSION
  spec.authors = ['ReallyEnglish']
  spec.summary = "Declared, repeatable erasure of one person's data in a Rails application, with receipts."
  spec.homepage = 'https://github.com/reallyenglish-global/erasure_engine'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 3.4'
  spec.metadata['allowed_push_host'] = 'https://rubygems.pkg.github.com/reallyenglish-global'
  spec.metadata['rubygems_mfa_required'] = 'true'

  spec.files = Dir['app/**/*.rb', 'db/migrate/*.rb', 'lib/**/*.rb', 'README.md', 'CHANGELOG.md', 'LICENSE']
  spec.require_paths = ['lib']

  spec.add_dependency 'activerecord', '>= 8.1', '< 9'
  spec.add_dependency 'activestorage', '>= 8.1', '< 9'
  spec.add_dependency 'pg', '>= 1.5'
  spec.add_dependency 'railties', '>= 8.1', '< 9'
end
