# frozen_string_literal: true

# The erasure of one person in this application. Knows the person only by the
# local id of their row, which may no longer exist once the erasure is done.
#
#   waiting -> locked -> erased
#          \-> cancelled
#
# Until the lock everything is reversible. After it nothing is.
class ErasureRequest < ApplicationRecord
  def self.open!(ref:, subject_id:, not_before:, manifest:)
    transaction(requires_new: true) do
      existing = find_by(ref: ref)
      next existing.same_subject!(subject_id) if existing

      table = connection.quote_table_name(manifest.subject_table)
      known = connection.select_value("SELECT 1 FROM #{table} WHERE id = #{Integer(subject_id)}")
      raise ErasureEngine::UnknownSubject, "no row #{Integer(subject_id)} in #{manifest.subject_table}" unless known

      create!(ref: ref, subject_id: subject_id, not_before: not_before).tap { |request| request.receipt!('requested') }
    end
  rescue ActiveRecord::RecordNotUnique
    find_by!(ref: ref).same_subject!(subject_id)
  end

  def waiting? = state == 'waiting'
  def locked? = state == 'locked'
  def finished? = %w[erased cancelled].include?(state)
  def due?(now) = waiting? && held_at.nil? && not_before <= now

  # Stops the erasure until released. `code` is a short lowercase word of the
  # application's choosing, for example 'legal_claim'.
  def hold!(code)
    while_waiting { update!(held_at: Time.current, hold_code: code) && receipt!('held') }
  end

  def release!
    while_waiting { update!(held_at: nil, hold_code: nil) && receipt!('released') }
  end

  def cancel!
    while_waiting { update!(state: 'cancelled') && receipt!('cancelled') }
  end

  def receipt!(event, **)
    ErasureReceipt.create!(ref: ref, event: event, manifest_sha256: manifest_sha256, **)
  end

  def same_subject!(other_id)
    raise ErasureEngine::Refused, "ref #{ref} belongs to another subject" unless subject_id == Integer(other_id)

    self
  end

  private

  def while_waiting(&)
    with_lock do
      raise ErasureEngine::Refused, "request #{ref} is #{state}" unless waiting?

      yield
    end
    self
  end
end
