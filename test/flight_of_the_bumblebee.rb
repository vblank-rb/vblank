# frozen_string_literal: true

# The opening of "The Flight of the Bumblebee", as one Score every console's sound tests can play: a
# fast, dense, known passage of sixteenth notes on one square voice, so a wake that is late or early
# shows as a note that starts off its moment, and the passage can be listened to.
#
# Source: Nikolai Rimsky-Korsakov, the interlude "Flight of the Bumblebee" from the opera "The Tale
# of Tsar Saltan" (1900), Vivace, 2/4. The composer died in 1908 and the piece is in the public
# domain. The first eight bars of the melody were read by hand off a public-domain printed score:
# the piano score on Wikimedia Commons ("Rimsky-Korsakov, Nikolai - Flight of the bumblebee.pdf",
# from free-scores.com), a reduction of the interlude, since the 1900 score on IMSLP could not be
# fetched. No recording or MIDI file was used. It is the interlude's chromatic run of sixteenths,
# an octave high in bars 1 and 2, the run again in bars 3 and 4 and in bars 5 and 6, and the pp
# figure with its variation in bars 7 and 8.
#
# The score gives no metronome mark that a note count follows from; the tempo here is chosen at a
# quarter note of 180, which is 12 sixteenth notes a second, the speed the piece is played at.
module FlightOfTheBumblebee
  Score = VBlank::Audio::Score

  # One bar a string, eight sixteenth notes, as written ("#" a sharp, "b" a flat).
  BARS = [
    "E6 Eb6 D6 C#6 D6 C#6 C6 B5",
    "C6 B5 Bb5 A5 Ab5 G5 F#5 F5",
    "E5 Eb5 D5 C#5 D5 C#5 C5 B4",
    "C5 B4 Bb4 A4 Ab4 G4 F#4 F4",
    "E4 Eb4 D4 C#4 D4 C#4 C4 B3",
    "E4 Eb4 D4 C#4 D4 C#4 C4 B3",
    "E4 Eb4 D4 Db4 C4 F4 E4 D#4",
    "E4 Eb4 D4 Db4 C4 C#4 D4 D#4"
  ].freeze

  # Sixteenth notes a second, and the ticks a beat that make one note one tick.
  NOTES_A_SECOND = 12
  TICKS_A_BEAT = 4
  QUARTER_NOTES_A_MINUTE = NOTES_A_SECOND * 60 / TICKS_A_BEAT

  SEMITONES = { "C" => 0, "D" => 2, "E" => 4, "F" => 5, "G" => 7, "A" => 9, "B" => 11 }.freeze
  private_constant :SEMITONES

  # The MIDI number of a note name like "C#4" (middle C is "C4", 60).
  def self.midi(name)
    letter, accidental, octave = name.match(/\A([A-G])([#b]?)(\d)\z/).captures
    SEMITONES.fetch(letter) + { "#" => 1, "b" => -1, "" => 0 }.fetch(accidental) + (Integer(octave) + 1) * 12
  end

  # The notes in order, each a MIDI number.
  def self.keys = BARS.flat_map { |bar| bar.split.map { |name| midi(name) } }

  # When each note starts, in seconds from the start of the song: the score's exact times.
  def self.start_seconds = keys.each_index.map { |n| Rational(n, NOTES_A_SECOND) }

  # The song, played once.
  def self.score
    notes = keys.each_with_index.map { |key, tick| Score::Note.new(at: tick, key: key, length: 1) }
    Score.new(parts: [Score::Part.new(notes: notes)], tempo: QUARTER_NOTES_A_MINUTE, ticks_per_beat: TICKS_A_BEAT,
              length: notes.size, plays_once: true)
  end

  # A game that plays the song from its first pass, for +consoles+, with each console's own timer
  # unless +driver+ names settings for `sound_driver`.
  def self.game(consoles: %i[gba snes], driver: {})
    score = self.score
    VBlank.game("BUMBLEBEE", consoles: consoles) do
      enable_sound
      sound_driver(**driver)
      tunes = songs :music, [score]
      started = var :started, 0
      game_loop do
        tunes.play 0 if started == 0
        started = 1
      end
    end
  end
end
