# frozen_string_literal: true

require 'erasure_engine/version'
require 'erasure_engine/errors'
require 'erasure_engine/rule'
require 'erasure_engine/coverage'
require 'erasure_engine/manifest'
require 'erasure_engine/eraser'
require 'erasure_engine/engine'

# Erases one person's data from the application's database according to a
# manifest the application wrote, and keeps receipts that hold no personal data.
module ErasureEngine
  class << self
    # With a block: declares the application's manifest. Without: returns it.
    def manifest(&)
      @manifest = Manifest.define(&) if block_given?
      @manifest or raise Invalid, 'no manifest declared'
    end

    # Opens the erasure of one person, or returns the request already open
    # under this ref. Nothing is erased before `not_before`.
    def request!(ref:, subject_id:, not_before:, manifest: self.manifest)
      ErasureRequest.open!(ref: ref, subject_id: subject_id, not_before: not_before, manifest: manifest)
    end
  end
end
