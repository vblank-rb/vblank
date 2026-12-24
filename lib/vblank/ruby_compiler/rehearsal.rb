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
    # and each handle they made is kept by the line that made it. The walks that stay are handed
    # that handle instead of making another, in the same order, so a sprite is declared once and
    # every read finds it.
    #
    # Method: our own. Bodies noted by one build are walked once ahead in the next, before any is
    # built.
    class Rehearsal
      def initialize
        @made = Hash.new { |hash, key| hash[key] = [] }
        @given = Hash.new(0)
        @declarations = {}
        @recording = true
      end

      # What a handle's verb declares: a console's own sprite is an :object, and a painted sprite
      # keeps the picture under it in a :backing_buffer.
      DECLARED_WITH_HANDLE = %i[object backing_buffer].freeze

      # Is +answer+ a handle a verb made (a sprite, a background), as against a number or a value?
      def self.handle?(answer) = answer.class.name.to_s.start_with?("VBlank::DSL::") && !answer.is_a?(DSL::Value)

      # Does the walk record the handles it makes, for the walks after to be given them?
      def recording? = @recording

      # The rehearsal is over: the walks that follow are given what it made.
      def replay!
        @recording = false
        @given.clear
      end

      # +handle+, made by the verb called at +key+ (the routine, the file and the place in it).
      def note_made(key, handle) = @made[key] << handle

      # The handle the rehearsal made at +key+ that this walk has not been given yet, or nil where
      # there is none (a line the rehearsal did not reach).
      def next_made(key)
        handles = @made.fetch(key, nil) or return nil
        handles[@given[key]].tap { |handle| @given[key] += 1 if handle }
      end

      # The declarations of the handles in +funcs+, the bodies the rehearsal recorded and took back,
      # which the body built for real is given again (#declarations_of): a sprite is declared where
      # its verb ran, and that verb does not run again.
      def keep_declarations(funcs)
        funcs.each do |func|
          @declarations[func.name] = func.walk.select { |node| DECLARED_WITH_HANDLE.include?(node.kind) }
        end
      end

      # The declarations kept for the body named +routine+.
      def declarations_of(routine) = @declarations.fetch(routine, nil)
    end
  end
end
