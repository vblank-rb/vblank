# frozen_string_literal: true

# A part of a game that is written in a file of its own, so a refusal at a call of it can be told to point at the
# file the call is written in, not at this one.
class PartInAnotherFile
  def initialize = @n = 0

  def step = @n += 1

  def with_one(given) = given + @n
end
