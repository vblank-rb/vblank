# frozen_string_literal: true

# What each console does with each verb: what an answer is, and a table of them for each console.
# The build's refusals and the reference pages under .claude/dsl/ are made from the tables.

require_relative "answers/answer"   # What an answer to "what does this verb do here?" is
require_relative "answers/parts"    # The parts of a verb a console answers on its own
require_relative "answers/groups"   # The verbs by reference page, and which have no case yet
require_relative "answers/rows"     # Every answer of every console, as data
require_relative "answers/advance"  # The Game Boy Advance's answers: every verb works
require_relative "answers/color"    # The Game Boy Color's answers
require_relative "answers/snes"     # The Super Nintendo's answers
require_relative "answers/genesis"  # The Sega Genesis's answers
require_relative "answers/ps1"      # The PlayStation's answers
require_relative "answers/ps1_style" # How a PlayStation game looks, and what a scene affords
require_relative "answers/dos"      # DOS's answers
