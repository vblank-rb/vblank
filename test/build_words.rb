# frozen_string_literal: true

require "stringio"

# What a build tells the author of a game, for a test of a guardrail's words.
module BuildWords
  # The build's words for +game+ on +console+, its cartridge or its computer version, on one line.
  private def build_words_for(game, console:, for_computer:)
    err = StringIO.new
    game.checked_program(err: err, console: console, for_computer: for_computer)
    err.string.split.join(" ")
  end
end
