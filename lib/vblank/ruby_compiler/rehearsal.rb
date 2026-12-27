# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Scene and `func` bodies walked once ahead, so a line can read a handle that a line below it,
    # or another body, makes.
    #
    # Ruby runs a body again each pass, so a local set to a sprite at the bottom of a body holds
    # that sprite where the next pass reads it at the top, and a body can read the sprite another
    # body made in a pass before. A build walks the lines once, in order, and the sprite is not
    # there yet when the read is walked. A body that reads a place before the line that gives the
    # place a handle it makes, or reads what another body reads of it in turn, is noted from one
    # build to the next (Places#note_rehearsed_body). In the builds after, those bodies are walked
    # once before any body is built (PerFrameVerbs#rehearse_bodies): what they record is taken back,
    # and each line that made a handle is kept. The walks that stay are given that handle where they
    # reach the line, instead of making another, in the same order, so a sprite is declared once and
    # every read finds it.
    #
    # The line's verb does not run again, so what it recorded is put back there
    # (PerFrameVerbs#put_back_line). The walk ahead is only trusted for that: a place for the sprite
    # that the game works out is the one the walk that stays was handed, since the walk ahead knew
    # less, and what it recorded to work the place out is gone.
    #
    # Method: our own. Bodies noted by one build are walked once ahead in the next, before any is
    # built.
    class Rehearsal
      # One line that made a handle: the +handle+, the +statements+ the line recorded, those that
      # set its variables at power-on as the line made them (+starts+), and what it added to each
      # list kept beside the program (+listed+).
      MadeLine = Data.define(:handle, :statements, :starts, :listed) do
        # The declarations among the statements, which the program must hold wherever the line is.
        def declarations = statements.select { |node| DECLARED_WITH_HANDLE.include?(node.kind) }
      end

      # What a handle's verb declares: a console's own sprite is an :object, and a painted sprite
      # keeps the picture under it in a :backing_buffer.
      DECLARED_WITH_HANDLE = %i[object backing_buffer].freeze

      def initialize
        @made = Hash.new { |hash, key| hash[key] = [] }
        @given = Hash.new(0)
        @steps = []
        @declarations = {}
        @lines = {}
        @recording = true
      end

      # Is +answer+ a handle a verb made (a sprite, a background), as against a number or a value?
      def self.handle?(answer) = answer.class.name.to_s.start_with?("VBlank::DSL::") && !answer.is_a?(DSL::Value)

      # Does the walk record the lines that make handles, for the walks after to be given them?
      def recording? = @recording

      # The rehearsal is over: the walks that follow are given what it made.
      def replay!
        @recording = false
        @steps.clear
      end

      # +line+, a MadeLine, of the verb called at +key+ (the routine, the file and the place in it).
      def note_made(key, line)
        @made[key] << line
        @steps << key
      end

      # The line the rehearsal kept at +key+ that this walk has not been given yet, or nil where
      # there is none (a line the rehearsal did not reach).
      def next_made(key)
        line = @made.fetch(key, nil)&.at(@given[key]) or return nil
        @given[key] += 1
        @steps << key
        line
      end

      # How many lines are kept, or have been given, for #rewind.
      def step_count = @steps.size

      # Forgets the lines kept, or given, after the first +count+: the walk that reached them is
      # taken back, and the one in its place reaches them again.
      def rewind(count)
        @steps.slice!(count..)&.each { |key| @recording ? @made[key].pop : @given[key] -= 1 }
      end

      # Keeps the declarations in +funcs+, the bodies the rehearsal recorded and took back. Those of
      # a kept line go where the line is; any other (a place in an Array drawn as a sprite) is made
      # once and is given to the body built for real (#declarations_of).
      def keep_declarations(funcs)
        lines = {}.compare_by_identity
        @made.each { |key, made| made.each_with_index { |line, at| line.declarations.each { |node| lines[node] = [key, at] } } }
        funcs.each do |func|
          declared = func.walk.select { |node| DECLARED_WITH_HANDLE.include?(node.kind) }
          of_lines, others = declared.partition { |node| lines.key?(node) }
          @declarations[func.name] = others
          @lines[func.name] = of_lines.map { |node| [node, *lines.fetch(node)] }
        end
      end

      # The declarations kept for the body named +routine+ that no kept line made.
      def declarations_of(routine) = @declarations.fetch(routine, [])

      # The declarations of the lines of the body named +routine+ that the walk that stays did not
      # reach: the handle is known to other bodies, so the program must hold what it draws.
      def unplaced_declarations_of(routine)
        @lines.fetch(routine, []).filter_map { |node, key, at| node if at >= @given[key] }
      end
    end
  end
end
