# frozen_string_literal: true

# A small game on its sound driver's timer, for the tests of where each sound request is heard
# (IR::SoundTimeline, Reference::SoundProgram, and each build's own sound program as its slice lands).
#
# The game loop's pass numbered c is the one whose count is c. The pass that sets the game up comes
# first and spans blank 0 to blank 1, so pass c starts at blank c + 1 and ends at blank c + 2.
#
# A test names when the game asks for its chime (`chime_on: { pass => rows }`, rows nil for a plain
# request) and names its song (`song_on:`, the same way), and the driver's settings. Each expected wake
# is worked out by hand in the test, from the console's numbers, and written as a literal.
module SoundMomentsGame
  Score = VBlank::Audio::Score

  # The driver's timer as a Super Nintendo original names it: timer 0's 8 kHz over 96.
  WAKES = Rational(8000, 96)

  # 50 ticks a second (tempo 125, 24 ticks a beat), or as +ticks_per_beat+ says: a note on every tick,
  # coming round at 8.
  def self.tune(ticks_per_beat: 24)
    Score.new(tempo: 125, ticks_per_beat: ticks_per_beat, length: 8,
              parts: [Score::Part.new(notes: (0...8).map { |at| Score::Note.new(at: at, key: :C4, length: 1) })])
  end

  # 50 ticks a second too: one hit on the noise voice at tick 0 and one at tick +second+, so it takes no
  # voice from the song. With +group+, the chime and the bell cut each other off.
  def self.chime(second: 2, group: nil)
    Score.new(tempo: 125, length: second + 1, plays_once: true, group: group,
              parts: [Score::Part.new(plays: :noise, notes: [0, second].map { |at| Score::Note.new(at: at, key: :A5, length: 1) })])
  end

  # The game, built for +console+. On each pass of +stop_on+ the game stops the music, and on +silent_on+
  # it sets the music volume to 0, and on each of +beep_on+ it beeps on the second square voice, which the
  # tune leaves alone. A second effect, the bell, is the chime again under another name, asked for on
  # +bell_on+ as the chime is. On each pass of +clock_on+ (`pass => [clock, settings]`) the game
  # changes its sound driver's clock (`sound_driver_clock`). On the pass +switch_on+ the game names
  # +second_tune+, the list's second song. On each pass of +this_frame_on+ (`pass => song`) it asks for
  # that song `this_frame: true`, after the pass's clock change.
  def self.program(console: :snes, driver: { interrupts_per_second: WAKES }, chime_on: {}, song_on: {}, chime: self.chime,
                   stop_on: [], silent_on: nil, bell_on: {}, beep_on: [], tune: self.tune,
                   second_tune: nil, switch_on: nil, halt_on: nil, clock_on: {}, this_frame_on: {})
    music = [tune, *second_tune]
    hit = chime
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval do
      enable_sound
      sound_driver(**driver)
      define_sound :ping, frequency: 1500, duty: :half, decay: :none, volume: 15
      effects = sound_effects :sfx, { chime: hit, bell: hit }
      tunes = songs :music, music
      count = var(:count, 0)
      game_loop do
        song_on.each { |pass, rows| tunes.play 0, sent_after_rows: rows if count == pass }
        stop_on.each { |pass| stop_music if count == pass }
        tunes.play 1 if switch_on && count == switch_on
        music_volume 0 if silent_on && count == silent_on
        beep_on.each { |pass| beep :ping if count == pass }
        chime_on.each { |pass, rows| effects.play :chime, sent_after_rows: rows if count == pass }
        bell_on.each { |pass, rows| effects.play :bell, sent_after_rows: rows if count == pass }
        clock_on.each { |pass, change| sound_driver_clock(change.first, **change.last) if count == pass }
        this_frame_on.each { |pass, song| tunes.play song, this_frame: true if count == pass }
        halt if halt_on && count == halt_on
        count = count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # A song of two long notes, one on each square voice, played once.
  def self.long_two_part_tune
    parts = %i[C4 C3].map { |key| Score::Part.new(notes: [Score::Note.new(at: 0, key: key, length: 400)]) }
    Score.new(tempo: 125, length: 400, plays_once: true, parts: parts)
  end

  # On the Advance, the game names the long two-part tune in pass 0, which is stamped at blank 2
  # (561,792), picked up on wake 2 (280,896 + 2 * 201,326.6 = 683,549.2) and keyed on wake 3 (884,875.8),
  # its first tick at 0.6 of a tick a wake. Wake 3 falls in pass 2, from blank 3 (842,688) to blank 4,
  # and the game beeps on the second square voice in that pass too.
  def self.beep_beside_note_program = program(console: :gba, tune: long_two_part_tune, song_on: { 0 => nil }, beep_on: [2])

  # What +player+ logged of +name+'s notes that sound, each a Reference::TimedSound.
  def self.notes_of(player, name)
    player.timed_audio.select { |timed| timed.entry[0] == :note && timed.entry[1] == name && timed.entry[2].positive? }
  end
end
