# frozen_string_literal: true

module ErasureEngine
  # The manifest does not cover the database, or a rule is unsound. Messages
  # name tables and columns, never row data.
  class Invalid < StandardError; end

  # The request is in a state that does not allow this. After the lock nothing
  # can be held or cancelled.
  class Refused < StandardError; end

  # No row of the subject table has this id.
  class UnknownSubject < StandardError; end

  # A step could not be completed. The message is a step, a table and a fixed
  # reason code. The original error is deliberately not attached: database
  # errors quote the values of the row they failed on.
  class StepFailed < StandardError; end
end
