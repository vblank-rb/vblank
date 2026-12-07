# frozen_string_literal: true

module VBlank
  module Audio
    # A track read as notes, which is what a console that plays notes on short recorded instruments
    # wants, where OPL2Track plays the same writes through the chip into one long recording.
    #
    # A track is a log of writes to the AdLib chip. Each of its nine channels plays one
    # note at a time, made of two operators, and the chip's data sheet says which writes are a note:
    #
    # - A NOTE STARTS when the channel's key bit (register 0xB0 + channel, bit 5) goes from 0 to 1, and
    #   ENDS when it goes back to 0. Its pitch is the ten-bit number split over 0xA0 and the low two
    #   bits of 0xB0, in the octave (block) of 0xB0's bits 2 to 4.
    # - ITS INSTRUMENT is the two operators' registers (0x20, 0x60, 0x80 and 0xE0 for each, and the
    #   modulator's 0x40) and the channel's 0xC0, as they stand when the key goes down.
    # - ITS LOUDNESS is the carrier's total level, the low six bits of its 0x40: how far below full it
    #   plays, three quarters of a decibel a step. The carrier's key scaling, the top two bits, belongs
    #   to the instrument.
    #
    # Two near-misses, both writes to a note that is sounding, and neither strikes it again: a new
    # pitch with the key left down is the same note carrying on at another pitch, and a new carrier
    # level is the same note getting louder or quieter. Each is a Change on the note.
    class OPL2Score
      # The modulator's operator cell for each channel; the carrier's is three past it (OPL2Track::CELLS).
      MODULATOR_CELLS = [0, 1, 2, 8, 9, 10, 16, 17, 18].freeze
      CARRIER_OFFSET = 3
      CHANNELS = MODULATOR_CELLS.length

      LOW_PITCH = 0xa0
      KEY = 0xb0
      CONNECTION = 0xc0
      LEVEL = 0x40
      OPERATOR_REGISTERS = [0x20, 0x60, 0x80, 0xe0].freeze

      KEY_BIT = 0x20
      LEVEL_BITS = 0x3f
      KEY_SCALING_BITS = 0xc0

      # The chip's clock over 72, which the pitch number is counted against (the data sheet: a pitch
      # number f in block b sounds at f * 49716 / 2^(20 - b) hertz).
      PITCH_CLOCK = 49_716
      PITCH_SHIFT = 20

      # A loudness of 0 to 15, as a song's note takes it. Full is fifteen, and each step of the
      # carrier's level is three quarters of a decibel down from there.
      LOUDEST = 15
      DECIBELS_PER_LEVEL = 0.75

      Note = Data.define(:channel, :at, :length, :hz, :volume, :instrument, :changes)
      # A pitch or a loudness changed on a sounding note, +at+ the tick; the one that did not change is nil.
      Change = Data.define(:at, :hz, :volume)
      # The registers that make one instrument (see the class comment), in a fixed order.
      Instrument = Data.define(:registers)

      attr_reader :notes, :instruments

      # +writes+ as OPL2Track plays them: [register, value, ticks to wait after].
      def initialize(writes)
        @registers = Array.new(256, 0)
        @instruments = []
        @notes = []
        read(writes)
      end

      def self.hertz(fnum, block) = fnum * PITCH_CLOCK * (2.0**(block - PITCH_SHIFT))

      def self.volume_of(level) = (LOUDEST * (10.0**(-DECIBELS_PER_LEVEL * level / 20.0))).round

      # Each instrument is one held note, played through the chip (OPL2Track) at RECORDED_PITCH on
      # channel nought with its carrier at full. A note of a song plays that recording faster or slower
      # for its own pitch.
      #
      # A note that holds keeps sounding as long as its key is down: its carrier's envelope type (0x20,
      # bit 5) is set. Its recording stops a whole number of waves after HOLD_FROM_SECONDS, past the
      # attack and the fall to the level it holds at, and a held note reads round those waves for as
      # long as it lasts. A note that does not hold dies away by itself, so its recording runs out
      # instead, DYING_SECONDS long.
      RECORDING_RATE = OPL2Track::CONSOLE_SAMPLE_RATE
      RECORDED_FNUM = 345
      RECORDED_BLOCK = 4
      RECORDED_KEY = :C4
      C4_HZ = 261.6256
      HOLD_FROM_SECONDS = 0.15
      HELD_WAVES = 8
      DYING_SECONDS = 0.6
      HOLDS_BIT = 0x20
      # A let-go note fades over this long rather than stopping, which would click.
      RELEASE_SECONDS = 0.05

      # 700 ticks a second, as a log of the common file format is played (OPL2Track::TICKS_PER_SECOND), at a song's
      # 24 ticks to a beat.
      TICKS_PER_BEAT = 24
      TEMPO = OPL2Track::TICKS_PER_SECOND * 60 / TICKS_PER_BEAT

      # One instrument's recording: signed samples, the rate a song's note reads them at to sound
      # RECORDED_KEY, and the sample a held note reads round from (nil for one that dies away).
      Recording = Data.define(:pcm, :rate, :holds_from)

      # Declares each instrument on the game being built (+build+) as a recorded instrument named
      # +prefix+ and its number, and answers the names in the order of #instruments.
      def declare_instruments(build, prefix)
        @instruments.each_with_index.map do |instrument, number|
          name = :"#{prefix}_#{number}"
          recording = self.class.recording_of(instrument)
          build.instrument name, pcm: recording.pcm, rate: recording.rate, note: RECORDED_KEY,
                                 holds_from: recording.holds_from, envelope: { release: RELEASE_SECONDS }
          name
        end
      end

      # The notes as a song: a part for each channel that plays, every note on the instrument +names+
      # gives its number, and each Change a note that carries the one sounding on.
      def score(names, plays_once: false)
        parts = @notes.group_by(&:channel).sort.map do |_, notes|
          Score::Part.new(plays: names[notes.first.instrument], volume: LOUDEST,
                                         notes: notes.flat_map { |note| song_notes(note, names) })
        end
        Score.new(parts: parts, tempo: TEMPO, ticks_per_beat: TICKS_PER_BEAT, plays_once: plays_once)
      end

      def self.recording_of(instrument)
        holds = instrument.registers[1].anybits?(HOLDS_BIT)
        seconds = holds ? HOLD_FROM_SECONDS + 0.1 : DYING_SECONDS
        writes = held_note_writes(instrument, (seconds * OPL2Track::TICKS_PER_SECOND).ceil)
        samples = OPL2Track.render(writes, rate: RECORDING_RATE, loudest: OPL2Track.loudest(writes))
        recorded_hz = hertz(RECORDED_FNUM, RECORDED_BLOCK)
        rate = (RECORDING_RATE * C4_HZ / recorded_hz).round
        return Recording.new(pcm: samples, rate: rate, holds_from: nil) unless holds

        hold = (HOLD_FROM_SECONDS * RECORDING_RATE).round
        waves = (HELD_WAVES * RECORDING_RATE / recorded_hz).round
        Recording.new(pcm: samples[0, hold + waves], rate: rate, holds_from: hold)
      end

      # The writes that play +instrument+ on channel nought, its key held for +ticks+.
      def self.held_note_writes(instrument, ticks)
        r = instrument.registers
        carrier = CARRIER_OFFSET
        operators = OPERATOR_REGISTERS.each_with_index.flat_map do |base, n|
          [[base, r[2 * n], 0], [base + carrier, r[(2 * n) + 1], 0]]
        end
        operators + [[LEVEL, r[8], 0], [LEVEL + carrier, r[9], 0], [CONNECTION, r[10], 0],
                     [LOW_PITCH, RECORDED_FNUM & 0xff, 0],
                     [KEY, KEY_BIT | (RECORDED_BLOCK << 2) | (RECORDED_FNUM >> 8), ticks]]
      end

      private

      # A struck note, then a note that carries it on for each Change, at the pitch and loudness it
      # has by then.
      def song_notes(note, names)
        hz = note.hz
        volume = note.volume
        ends = note.at + note.length
        struck = Score::Note.new(at: note.at, length: note.length, hz: hz, volume: volume,
                                                instrument: names[note.instrument])
        [struck] + note.changes.map do |change|
          hz = change.hz || hz
          volume = change.volume || volume
          Score::Note.new(at: change.at, length: ends - change.at, hz: hz, volume: volume, glides: true)
        end
      end

      def read(writes)
        sounding = Array.new(CHANNELS)
        time = 0
        writes.each do |register, value, wait|
          @registers[register] = value
          channel = key_channel(register) || pitch_channel(register)
          if channel
            follow_key(channel, sounding, time)
          elsif (channel = carrier_channel(register)) && sounding[channel]
            change_volume(sounding[channel], channel, time)
          end
          time += wait
        end
        sounding.compact.each { |note| finish(note, time) }
        @notes.sort_by! { |note| [note.at, note.channel] }
      end

      def key_channel(register) = (register - KEY if register.between?(KEY, KEY + CHANNELS - 1))
      def pitch_channel(register) = (register - LOW_PITCH if register.between?(LOW_PITCH, LOW_PITCH + CHANNELS - 1))

      def carrier_channel(register)
        MODULATOR_CELLS.index(register - LEVEL - CARRIER_OFFSET) if register.between?(LEVEL, LEVEL + 0x15)
      end

      # A write to 0xA0 or 0xB0: a key going down strikes a note, one coming up ends it, and a pitch
      # moved while it is held carries it on.
      def follow_key(channel, sounding, time)
        down = @registers[KEY + channel].anybits?(KEY_BIT)
        note = sounding[channel]
        if down && note.nil?
          sounding[channel] = strike(channel, time)
        elsif !down && note
          finish(note, time)
          sounding[channel] = nil
        elsif down && pitch_hz(channel) != note[:hz]
          note[:hz] = pitch_hz(channel)
          note[:changes] << Change.new(at: time, hz: note[:hz], volume: nil)
        end
      end

      def change_volume(note, channel, time)
        volume = volume(channel)
        return if volume == note[:volume]

        note[:volume] = volume
        note[:changes] << Change.new(at: time, hz: nil, volume: volume)
      end

      def strike(channel, time)
        { channel: channel, at: time, hz: pitch_hz(channel), volume: volume(channel), first_hz: pitch_hz(channel),
          first_volume: volume(channel), instrument: instrument(channel), changes: [] }
      end

      def finish(note, time)
        @notes << Note.new(channel: note[:channel], at: note[:at], length: time - note[:at], hz: note[:first_hz],
                           volume: note[:first_volume], instrument: note[:instrument], changes: note[:changes])
      end

      def pitch_hz(channel)
        key = @registers[KEY + channel]
        self.class.hertz(((key & 3) << 8) | @registers[LOW_PITCH + channel], (key >> 2) & 7)
      end

      def volume(channel) = self.class.volume_of(@registers[LEVEL + carrier(channel)] & LEVEL_BITS)

      def carrier(channel) = MODULATOR_CELLS[channel] + CARRIER_OFFSET

      # The instrument this channel's registers make now, by its place in #instruments.
      def instrument(channel)
        modulator = MODULATOR_CELLS[channel]
        operators = OPERATOR_REGISTERS.flat_map { |base| [@registers[base + modulator], @registers[base + carrier(channel)]] }
        registers = operators + [@registers[LEVEL + modulator], @registers[LEVEL + carrier(channel)] & KEY_SCALING_BITS,
                                 @registers[CONNECTION + channel]]
        found = Instrument.new(registers: registers)
        @instruments.index(found) || (@instruments << found).length - 1
      end
    end
  end
end
