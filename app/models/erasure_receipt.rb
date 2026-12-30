# frozen_string_literal: true

# One thing that happened to an erasure request. Append-only: the database
# refuses updates and deletes. Holds a ref, counts and fixed codes, so the
# record of an erasure never contains what was erased.
class ErasureReceipt < ApplicationRecord
  def readonly? = persisted?
end
