# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A scene or `func` body walked twice, so a line above the one that makes a handle can read it.
    #
    # Ruby runs a body again each pass, so a local set to a sprite at the bottom of the body holds
    # that sprite where the next pass reads it at the top. A build walks the lines once, in order,
    # and the sprite is not there yet when the top is walked. A body that reads a place before the
    # line that gives the place a handle it makes is noted from one build to the next
    # (Places#note_rehearsed_body), and in the builds after, its walk is done once to make the
    # handles (the lines it recorded are taken back, PerFrameVerbs#undo_to), then again for real.
    # The second walk is handed each handle the first made instead of making another, in the same
    # order, so a sprite is declared once.
    class Rehearsal
      def initialize
        @made = Hash.new { |hash, offset| hash[offset] = [] }
        @given = Hash.new(0)
        @recording = true
      end

      # Is +answer+ a handle a verb made (a sprite, a background), as against a number or a value?
      def self.handle?(answer) = answer.class.name.to_s.start_with?("VBlank::DSL::") && !answer.is_a?(DSL::Value)

      # Does the walk record the handles it makes, for the walk after to be given them?
      def recording? = @recording

      # The first walk is over: the walk that follows is given what this one made.
      def replay!
        @recording = false
        @given.clear
      end

      # +handle+, made by the verb called at +offset+ in the file.
      def note_made(offset, handle) = @made[offset] << handle

      # The handle the first walk made at +offset+ that this walk has not been given yet, or nil
      # where there is none (a line the first walk did not reach).
      def next_made(offset)
        handles = @made.fetch(offset, nil) or return nil
        handles[@given[offset]].tap { |handle| @given[offset] += 1 if handle }
      end
    end
  end
end
