# frozen_string_literal: true

module VBlank
  module DSL
    # Instruments
    #
    # An instrument plays notes from one recording: a piano, a synth pad, anything recorded.
    # VBlank covers the whole keyboard from that one recording by reading it faster for higher
    # notes and slower for lower ones. Several notes sound at once, so an instrument plays chords.
    # `instrument` hands one back.
    #
    # ```ruby
    # piano = instrument :piano, from: "piano_c4.wav", note: :C4
    # piano.play(:E4)                 # one note
    # piano.play(:C4, :E4, :G4)       # a chord: all three sound together
    # piano.play(:C4) if pressed(:a)  # a note played from a button
    # ```
    #
    # See Builder#instrument.
    #--
    # A thin layer over a Sample: each note becomes a pitched voice in the mixer, shifted from the
    # sample's own recorded note.
    #++
    class Instrument
      # Built by Builder#instrument, wrapping the sample it plays. +cuts_last_note+ is for an
      # `fm:` instrument on a console that sounds one recording at a time and has no FM chip,
      # where a new note would otherwise not be heard until the last had rung out.
      def initialize(builder, sample, cuts_last_note: false)
        @builder = builder
        @sample = sample
        @cuts_last_note = cuts_last_note
      end

      # The instrument's name, as given to `instrument`.
      def name
        @sample.name
      end

      # Plays one or more notes at once, and returns the instrument so calls chain.
      #
      # One note is a single tone, and several make a chord. Each note sounds on a voice of its
      # own, so the notes do not cut each other off.
      #
      # A Game Boy Color sounds one recording at a time, so there a new note of an `fm:`
      # instrument cuts off its last one, and a chord is heard as its first note. A Sega Genesis
      # plays an `fm:` instrument on its FM chip, so there the notes sound together. When all the
      # chip's free voices are in use, a new note takes the oldest one, and a chord of more notes
      # than those voices plays its first notes. When the songs use every voice, a note borrows
      # one, and that part of the tune is silent while the note sounds. A game that uses
      # `sound_driver` plays the recording there too, one note at a time.
      #
      # ```ruby
      # piano.play(:C4, :E4, :G4, volume: :half)
      # ```
      #
      # Four chords, with a sound VBlank makes:
      #
      # ```ruby sound=play frames=300
      # VBlank.game "CHORDS", consoles: %i[gba] do
      #   keys = instrument :keys,
      #     fm: :electric_piano
      #   game_loop do
      #     after(10) { keys.play(:C4, :E4, :G4) }
      #     after(70) { keys.play(:A3, :C4, :E4) }
      #     after(130) { keys.play(:F3, :A3, :C4) }
      #     after(190) { keys.play(:G3, :B3, :D4) }
      #   end
      # end
      # ```
      #
      # It takes no `now:`, as a recording's `play` takes none (Sample#play).
      #
      # * `notes` - the notes to play, such as `:C4` or `:Fs4`. At least one.
      # * `volume:` - how loud they play: `:full`, `:three_quarter`, `:half`, `:quarter` or `:mute`.
      def play(*notes, volume: :full)
        raise ArgumentError, "play a note — e.g. #{name}.play(:C4)" if notes.empty?

        @builder.record_cut_stop(@sample) if @cuts_last_note
        statements = notes.map do |note|
          @sample.play(pitch: note, volume: volume)
          @builder.last_recorded_statement
        end
        @builder.record_chord(@sample, statements)
        self
      end

      # Stops every note of the instrument still sounding, and returns the instrument.
      #
      # ```ruby
      # piano.stop
      # ```
      def stop
        @sample.stop
        self
      end
    end
  end
end
