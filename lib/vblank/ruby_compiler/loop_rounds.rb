# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The loops the game plays that the walk is inside, outermost first. Each is walked once for all
    # its rounds. So a line that reads a name, above a literal that gives the name a new Hash, is
    # walked before that Hash is made, though the next round of the loop reads the new Hash there.
    # What a round reads a name without is noted here, and the build that follows makes the Hash
    # before the read (Choices#note_read_before_made).
    #
    # Method: a fact carried round a loop's back edge, which a data-flow analysis finds by going
    # round again until nothing changes; ours builds the game again, as for every fact it learns.
    class LoopRounds
      # One such loop: the blocks of the game each variable was given something in during the walk
      # of the round, and the Hashes a line read a variable without. What the start of a name's
      # scope is given, as the nil it holds there, is not given in a round.
      Round = Data.define(:given, :missed)

      NONE = [].freeze

      def initialize
        @open = []
      end

      # Walks a round, given as the block, and gives the block's answer and the Hashes missed in it.
      def walk
        @open.push(round = Round.new(given: {}.compare_by_identity, missed: []))
        [yield, round.missed]
      ensure
        @open.pop
      end

      # +variable+ is given something in +block+.
      def note_given(variable, block) = @open.each { |round| (round.given[variable] ||= []) << block }

      # A branch the game takes has ended, and +sides+ are the blocks of its sides that go on to the
      # lines after. A variable each of them gave is given in +block+, around the branch.
      def note_branch(sides, block)
        @open.each do |round|
          given = round.given.select { |_, blocks| sides.all? { |side| blocks.any? { |each| each.equal?(side) } } }
          given.each_key { |variable| round.given[variable] << block }
        end
      end

      # +variable+ is read without the Hashes +parts+ name, whose literals are not walked yet. The
      # block says whether the line that reads is inside a block of the game. A round that gave the
      # variable something on the way to the read reads that, whatever the round before left there.
      def note_read_without(variable, parts)
        @open.each do |round|
          next if round.given.fetch(variable, NONE).any? { |block| yield block }

          round.missed.concat(parts)
        end
      end
    end
  end
end
