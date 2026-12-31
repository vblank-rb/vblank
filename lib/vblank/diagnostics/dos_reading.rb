# frozen_string_literal: true

module VBlank
  module Diagnostics
    # WHAT A READER OVER A RUNNING DOS PROGRAM CAN BE ASKED that only DOS's way of keeping things answers —
    # the same questions an Advance reader answers its own way (AdvanceReading).
    #
    # A DOS program plays in DOSBox (ruby-dos-emulator), and the one reader (Verifier) plays it there
    # through DOSProbe: its picture, its memory by offset, and keys held, which is what a film asks, and the
    # passes the game finished, from the runtime's own count (CountedPasses), as a profile reads them. Whose
    # each sprite is it cannot answer yet; the lowering's own run (IR::Backends::DOS::HeadlessRun) reads that,
    # and the question here says so.
    module DOSReading
      include CountedPasses

      # The card's palette of 256 colours, kept in the card.
      PALETTE = Verifier::PaletteLayout.new(half: 0, group: 256)

      # A DOS game keeps its saves in a file beside the program: its save memory and nothing else,
      # however long (IR::Backends::DOS::Runtime::Saving).
      SAVE_FILE = Verifier::SaveFileLayout.new(whole: IR::SaveLayout::SIZE, clock_bytes: 0)

      # The labels in the mix that are reached only for a sample it holds
      # (IR::Backends::DOS::Runtime::Samples.emit_make_bytes): the recordings' sum held to a byte,
      # and the whole sum held to what the card takes.
      CUT_LABELS = %w[rt_sample_recordings_held_high rt_sample_recordings_held_low
                      rt_sample_held_high rt_sample_held_low].freeze

      # The cut is counted as the mix is made, by watching the processor reach those labels. What
      # the card puts out has the wave and noise voices and the AdLib added, which hide it. The
      # labels add no bytes, so the program counted is the program shipped.
      def watch_cut_off
        built = @rom.built or return
        return if built.source_program.main_volume&.zero?

        ensure_rendered! # the machine, held at its start
        offsets = built.labels.values_at(*CUT_LABELS).compact
        @probe.watch_code(offsets, data_segment: built.data_segment) unless offsets.empty?
      end

      def count_cut_off(counter, frame) = counter.add_cut(frame, @probe.take_arrival_count)

      def sprites(_name = nil) = Console.for(console).refuse_unreadable_sprites!

      # No song is ever playing: the build refuses a game that plays one, which Lowering::NOT_LOWERED_YET
      # says (Reference#music_playing).
      def music_playing = nil
    end
  end
end
