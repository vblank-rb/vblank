# frozen_string_literal: true

module VBlank
  module IR
    # A program that did something no backend allows while it ran: pushed onto a full list,
    # played a recording nobody declared, spent a frame that never ends. Every backend that
    # plays a program raises this one error for it, carrying its own sentence about what
    # happened, so a game's test asserts one thing whichever backend played the game.
    #
    # It is the game going wrong, and only that. A backend failing in its own right — a
    # compiler that is missing, a program that crashed — raises an error of that backend's.
    class ProgramError < StandardError; end

    # A game read or wrote a list at a place it does not hold. A console whose cartridge does not
    # check the place goes on there, so what checks a cartridge tells this apart.
    class ListIndexError < ProgramError; end
  end
end
