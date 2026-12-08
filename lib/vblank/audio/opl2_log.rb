# frozen_string_literal: true

module VBlank
  module Audio
    # A log of writes to the AdLib's chip, each with the ticks to wait after it: the form many PC games
    # of the period kept their music in (the IMF files, among them) and their one-voice sound effects.
    #
    # A log plays two ways, and both come from the same data:
    #
    # * A console with an AdLib card sends the writes to the card as their ticks come (the DOS build).
    #   The data is a few bytes a write, not a recording.
    # * Every other console, and the interpreter, plays the recording OPL2Track makes of the same
    #   writes (#render).
    #
    # ### The writes
    #
    # Each write is `[register, value, wait]`: a register of the chip (0 to 255), what goes in it
    # (0 to 255), and how many ticks go by before the next write (0 to 65535). A game gives the ticks a
    # second (`ticks_per_second`), since a log made for a driver that waits at one rate plays at the wrong
    # speed at another. It must divide the 44,100 steps a second OPL2Track plays at.
    #
    # ### An effect
    #
    # A one-voice effect is the same log made from less: the settings of one voice's two operators once,
    # then one byte of pitch for each tick (see .effect). It takes channel 0 of the chip, so the song's
    # writes to that channel wait while it plays (#takes_voice).
    class OPL2Log
      MOST_WAIT = 0xffff

      # The registers of one operator, each in the chip's own form (OPL2Track::CELLS): its cell (0 for a
      # channel's modulator and 3 for its carrier on channel 0).
      CHARACTER = 0x20
      LEVEL = 0x40
      ATTACK = 0x60
      SUSTAIN = 0x80
      WAVE = 0xe0
      PITCH_LOW = 0xa0
      KEY = 0xb0
      CONNECTION = 0xc0
      KEY_DOWN = 0x20
      MODULATOR_CELL = 0x00
      CARRIER_CELL = 0x03

      # What the settings of one operator are called in an effect's instrument.
      OPERATOR_KEYS = %i[character level attack sustain wave].freeze
      OPERATOR_REGISTERS = { character: CHARACTER, level: LEVEL, attack: ATTACK, sustain: SUSTAIN, wave: WAVE }.freeze

      # The channel an effect plays on, and the registers that belong to a channel (its two operators'
      # cells and its three channel registers).
      EFFECT_CHANNEL = 0

      attr_reader :writes, :ticks_per_second

      # The writes of an IMF file's body: four bytes each, the register, the value and a wait of two
      # bytes, low byte first. A file's own first two bytes (its length) are not part of it; the caller
      # takes them off.
      def self.from_imf(bytes, ticks_per_second:)
        bytes = bytes.b
        unless (bytes.bytesize % 4).zero?
          raise ArgumentError, "The AdLib log has #{bytes.bytesize} bytes. Each write is 4 bytes: the register, the value, and a " \
                               "wait of 2 bytes. To fix this, give a whole number of writes."
        end
        new(bytes.unpack("CCv" * (bytes.bytesize / 4)).each_slice(3).to_a, ticks_per_second: ticks_per_second)
      end

      # A one-voice effect: +instrument+ is `{ modulator: {character:, level:, attack:, sustain:, wave:},
      # carrier: {...}, additive: false }`, +block+ the octave (0 to 7), +pitches+ one byte for each tick
      # (the low byte of the pitch, with the key held; 0 lets go).
      def self.effect(instrument:, block:, pitches:, ticks_per_second:)
        refuse_bad_block!(block)
        writes = instrument_writes(instrument)
        key_up = block << 2
        held = false
        pitches.each do |pitch|
          unless pitch.is_a?(Integer) && pitch.between?(0, 255)
            raise ArgumentError, "A pitch byte of the effect is #{pitch.inspect}. It must be a whole number from 0 to 255 (0 lets go of the note)."
          end

          if pitch.zero?
            writes << [KEY, key_up, 1]
            held = false
          else
            writes << [PITCH_LOW, pitch, 0]
            writes << [KEY, key_up | KEY_DOWN, 1]
            held = true
          end
        end
        writes << [KEY, key_up, 0] if held
        new(writes, ticks_per_second: ticks_per_second, takes_voice: EFFECT_CHANNEL)
      end

      # The settings of the two operators of channel 0, as the writes before the first tick.
      def self.instrument_writes(instrument)
        writes = []
        { MODULATOR_CELL => instrument.fetch(:modulator), CARRIER_CELL => instrument.fetch(:carrier) }.each do |cell, operator|
          OPERATOR_KEYS.each do |key|
            value = operator.fetch(key) { raise ArgumentError, "The effect's instrument has no #{key} for its #{cell.zero? ? 'modulator' : 'carrier'}." }
            writes << [OPERATOR_REGISTERS.fetch(key) + cell, value, 0]
          end
        end
        writes << [CONNECTION + EFFECT_CHANNEL, instrument[:additive] ? 1 : 0, 0]
        writes
      end
      private_class_method :instrument_writes

      def self.refuse_bad_block!(block)
        return if block.is_a?(Integer) && block.between?(0, 7)

        raise ArgumentError, "The effect's block is #{block.inspect}. The block is the octave, a whole number from 0 to 7."
      end
      private_class_method :refuse_bad_block!

      # The channel whose registers this log takes from a song that plays beside it, or nil for a log
      # that is a song.
      attr_reader :takes_voice

      def initialize(writes, ticks_per_second:, takes_voice: nil)
        unless ticks_per_second.is_a?(Integer) && ticks_per_second.positive? && (OPL2Track::STEP_RATE % ticks_per_second).zero?
          raise ArgumentError, "The AdLib log has ticks_per_second #{ticks_per_second.inspect}. It must be a whole number that divides " \
                               "#{OPL2Track::STEP_RATE}, such as 140, 700 or 350."
        end

        @writes = writes.map { |register, value, wait| checked_write(register, value, wait) }.freeze
        @ticks_per_second = ticks_per_second
        @takes_voice = takes_voice
        raise ArgumentError, "The AdLib log has no writes." if @writes.empty?
      end

      # How many ticks the whole log waits.
      def total_ticks = @writes.sum { |_, _, wait| wait }

      # The log as the bytes a player keeps: each write four bytes (register, value, wait low, wait high).
      def to_bytes = @writes.flat_map { |register, value, wait| [register, value, wait & 0xff, wait >> 8] }.pack("C*")

      # The recording of the log, signed bytes at +rate+ samples a second (OPL2Track.render).
      def render(rate:)
        loudest = OPL2Track.loudest(@writes, ticks_per_second: @ticks_per_second)
        OPL2Track.render(@writes, rate: rate, loudest: loudest, ticks_per_second: @ticks_per_second).pack("c*")
      end

      private

      def checked_write(register, value, wait)
        unless register.is_a?(Integer) && register.between?(0, 255) && value.is_a?(Integer) && value.between?(0, 255) &&
               wait.is_a?(Integer) && wait.between?(0, MOST_WAIT)
          raise ArgumentError, "The AdLib log has a write #{[register, value, wait].inspect}. A write is [register, value, wait]: the " \
                               "register and the value are whole numbers from 0 to 255, and the wait is a whole number of ticks from 0 to #{MOST_WAIT}."
        end
        [register, value, wait].freeze
      end
    end
  end
end
