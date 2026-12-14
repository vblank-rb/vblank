# frozen_string_literal: true

# A part of a game that is written in a file of its own, so a refusal at a call of it can be told to point at the
# file the call is written in, not at this one.
class PartInAnotherFile
  def initialize = @n = 0

  def step = @n += 1

  def with_one(given) = given + @n

  # Reads a library the game may not use, so a refusal of it is in this file, a call away from the game's line.
  def reads_the_environment = ENV.fetch("HOME", "").size + @n

  # The same, given a number the game works out, so what it gives is not the same on every pass.
  def reads_it_given(given) = reads_the_environment + given
end
