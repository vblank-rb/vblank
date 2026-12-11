# frozen_string_literal: true

# Small packs written the way VBlank's own library is, for the tests of how the compiler walks that
# code. This file counts as library code (RubyCompiler.library_game_code?) so a game's `uses` of one
# of its modules walks it as the library's own is walked.
module LibraryWalkPacks
  FILE = __FILE__

  # Asks the compiler's own question of a path, with this file's path answered yes.
  module ThisFileIsLibraryCode
    def library_game_code?(path) = path == FILE || super
  end
  VBlank::RubyCompiler.singleton_class.prepend(ThisFileIsLibraryCode)

  # A block Ruby runs, leaving a round with `next` under a test the game works out.
  module NextUnderPlayedTest
    def marks(pick)
      n = 0
      [10, 20, 30].each_with_index do |_x, i|
        next if pick == i

        n += 1
      end
      n
    end
  end

  # The same, leaving the call with `break`.
  module BreakUnderPlayedTest
    def marks_until(pick)
      n = 0
      [10, 20, 30].each_with_index do |_x, i|
        break if pick == i

        n += 1
      end
      n
    end
  end

  # A `next` under a test that setup settled, which Ruby takes as it does anywhere.
  module NextUnderKnownTest
    def marks_known
      n = 0
      [10, 20, 30].each_with_index do |_x, i|
        next if i == 1

        n += 1
      end
      n
    end
  end

  # A `raise` under a test the game works out, and one that nothing the game works out reaches.
  module RaiseUnderPlayedTest
    def guarded(pick)
      raise ArgumentError, "pick out of range" if pick > 5

      pick
    end
  end

  module RaiseOnTheBuildsPath
    def always_stops
      raise ArgumentError, "this is always wrong"
    end
  end

  # A `begin ... end` with no rescue, giving the answer of its last line.
  module PlainBeginAnswer
    def doubled_in_a_begin(step)
      twice = begin
        half = 2
        half * 2
      end
      step * twice
    end
  end

  # A variable made the first time the verb is called, kept in an instance variable of the builder.
  module VariableMadeOnce
    def count_up_once_made
      @made_count ||= var :made_count, 0
      @made_count += 1
      nil
    end
  end

  # A Hash holding a variable of the game, and a write to one of its keys.
  module VariableInAHash
    def store_in_a_hash(step)
      slots = { total: var(:hash_total, 0) }
      slots[:total] = step * 2
      nil
    end
  end

  # A local that names a variable of the game, written under a test the game works out.
  module HandleWrittenUnderATest
    def write_when_big(step)
      level = var :handle_level, 1
      level = step if step > 2
      nil
    end
  end

  # A constant of Ruby that every library file may name.
  module NamesNumeric
    def checked_unit(step)
      raise ArgumentError, "a unit is a number" unless 2.is_a?(Numeric)

      step * 2
    end
  end

  # A verb that names a variable and then writes it, called above the game's loop as well as in it.
  module NamesAVariableThenWritesIt
    def remember_start(start)
      home = var :home_copy, 0
      home = start
      nil
    end
  end

  # A verb that notes on the builder where it was called from, and says so if told two places.
  module NotesAPlaceOnTheBuilder
    def mark_place(place, pick)
      if @marked_place && @marked_place != place
        raise ArgumentError, "already marked :#{@marked_place}, now :#{place}"
      end
      @marked_place = place if pick > 1
      nil
    end
  end

  # A verb given a block above the loop, which asks a public helper of its file for what it keeps.
  module VerbWithBlockAndHelper
    def keep_block_answer(&block)
      kept_answers[:block] = block.call
      nil
    end

    def kept_answers = @kept_answers ||= {}
  end

  # A verb that keeps an Array on the builder and adds to it, as one keeps colours it has met.
  module KeepsAListOnTheBuilder
    def meet_color(color)
      @met_colors ||= []
      @met_colors << color unless @met_colors.include?(color)
      @met_colors.size
    end
  end

  # A verb that writes numbers of a light, given known numbers.
  module WritesLightNumbers
    def dim_the_light_fully
      light = spotlight at: [120, 80], radius: 40, dark: 0
      light.radius = 0
      light.dark = 100
      nil
    end
  end

  # A verb that hands on the expression a number is made of, as collision code hands it on.
  module HandsOnNumberNode
    def check_node_of(number)
      raise ArgumentError, "the number has no expression" if number.node.nil?

      nil
    end
  end

  # A block Ruby runs for its effect, whose last line is a test on the game's numbers.
  module EachEndingInTest
    def count_big(limit)
      n = 0
      [10, 20, 30].each { |x| n += 1 if x > 5 && n < limit }
      n
    end
  end

  # A method that takes anything and refuses it, its parameters named by nothing.
  module RefusesWhateverItIsGiven
    def refuse_anything(*, **)
      raise ArgumentError, "this takes nothing"
    end
  end
end
