# frozen_string_literal: true

require "test_helper"

# Sound in a 32-bit game whose pictures are more than 64K. The tables the sound is played from, a
# song's and the one that says which of the card's registers are channel 0's, are read with 16-bit
# places, so they lie before the pictures. A game with many pictures must send the card what the
# same game with one picture sends it.
class TestDOSSoundPast64k < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # A log on channel 1: its registers set up, then the key pressed and let go three times.
  LOG_ON_CHANNEL_ONE = [
    [0x21, 0x21, 0], [0x24, 0x21, 0], [0x41, 0x3f, 0], [0x44, 0, 0], [0x61, 0xf0, 0], [0x64, 0xf0, 0],
    [0x81, 0x0f, 0], [0x84, 0x0f, 0], [0xa1, 0x41, 0], [0xb1, 0x32, 100], [0xb1, 0x12, 50], [0xb1, 0x32, 100],
    [0xb1, 0x12, 50], [0xb1, 0x32, 100], [0xb1, 0x12, 50]
  ].freeze

  INSTRUMENT = {
    modulator: { character: 0x21, level: 0x3f, attack: 0xf0, sustain: 0x0f, wave: 0 },
    carrier: { character: 0x21, level: 0, attack: 0xf0, sustain: 0x0f, wave: 0 },
  }.freeze

  # Pictures of 160 by 160 are 25K each: two lie inside 64K, five go well past it.
  def self.pictures(build, count)
    Array.new(count) do |number|
      name = :"wall#{number}"
      build.image name, width: 160, height: 160, data: [%i[red blue green white cyan][number]] * (160 * 160)
      name
    end
  end

  private def built(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos, variant: :none)

  # What the card was sent, without the frames it was sent in.
  private def card_writes(program)
    run = DOS::CheckedRun.new
    run.run(program, frames: 60)
    run.opl_writes.map { |_, register, value| [register, value] }
  end

  private def singing(count)
    built do
      screen :bitmap
      names = TestDOSSoundPast64k.pictures(self, count)
      song(:tune) do
        tempo 150
        voice(:lead) { %i[C4 E4 G4 C5].each { |pitch| note pitch, :quarter } }
      end
      play_song :tune
      picked = 0
      game_loop do
        picked = (picked + 1) % count
        blit names, 0, 0, showing: picked
      end
    end
  end

  def test_a_song_beside_late_pictures_sends_the_card_what_it_sends_beside_one
    assert_equal card_writes(singing(1)), card_writes(singing(5))
  end

  # The effect takes channel 0 for a time while the log plays: the log's writes to channel 1 still
  # reach the card, which the table of channel 0's registers decides. The effect ends before the
  # log.
  private def logging(count)
    built do
      screen :bitmap
      names = TestDOSSoundPast64k.pictures(self, count)
      tune = chip_song :tune, chip: :adlib, writes: LOG_ON_CHANNEL_ONE, ticks_per_second: 700
      ping = chip_effect :ping, chip: :adlib, instrument: INSTRUMENT, block: 5,
                                pitches: ([0x41] * 30) + [0], ticks_per_second: 140
      picked = 0
      pass = 0
      game_loop do
        pass += 1
        picked = (picked + 1) % count
        blit names, 0, 0, showing: picked
        tune.play if pass == 3
        ping.play if pass == 6
      end
    end
  end

  def test_a_log_beside_an_effect_and_late_pictures_sends_the_card_what_it_sends_beside_one
    beside_one = card_writes(logging(1))

    assert_equal 3, beside_one.count([0xb1, 0x32]) # the log's own three presses
    assert_equal beside_one, card_writes(logging(5))
  end

  # Maps of nearly 64K, and a song that takes what is near past it.
  private def maps(songs:)
    built do
      screen :tiled
      image(:ground, "#" => :gray) { (["#" * 8] * 8).join("\n") }
      tiles :plain, "#" => :ground
      background :first, tiles: :plain, map: ["#" * 128] * 128
      background :second, tiles: :plain, map: ["#" * 128] * 124
      if songs
        song(:tune) do
          tempo 150
          voice(:lead) { 400.times { note :C4, :eighth } }
        end
        play_song :tune
      end
      game_loop {}
    end
  end

  def test_a_game_whose_maps_and_music_pass_64k_together_plays_both
    assert_equal card_writes(maps(songs: false)), []
    refute_empty card_writes(maps(songs: true))
  end

  # Songs alone past 64K, sixteen bytes a note, the one played last of all: its notes lie past the
  # first 64K of them. It wobbles, and an effect is struck over it. A turning background reads its
  # cells from where a build past 64K keeps them.
  private def long_songs
    built do
      screen :rotozoom, backdrop: :black
      image(:checker, "#" => :yellow, "." => :blue) { (["####....", "....####"] * 4).join("\n") }
      tiles :floor, "c" => :checker
      floor = background :floor, tiles: :floor, map: Array.new(16) { "c " * 8 }
      %i[first second].each do |name|
        song(name) do
          tempo 150
          voice(:lead) { 2100.times { |n| note %i[C4 D4 E4 F4 G4][n % 5], :eighth } }
        end
      end
      song(:last) do
        tempo 150
        voice(:lead) do |voice|
          voice.vibrato depth: 12, speed: 4, after: 2
          600.times { |n| voice.note %i[A4 C5 E5][n % 3], :eighth }
        end
      end
      ping = sound_effects :pings, [VBlank::Audio::Score.new(
        parts: [VBlank::Audio::Score::Part.new(plays: nil, notes: [VBlank::Audio::Score::Note.new(at: 0, key: 84, length: 4)])],
        tempo: 150, ticks_per_beat: 4, priority: 1
      )]
      pass = 0
      game_loop do
        pass += 1
        play_song :last if pass == 2
        ping.play 0 if pass == 30
        music_volume 60 if pass == 45
        floor.rotate! pass * 3
      end
    end
  end

  # The checked run holds every write to the card to the interpreter's sound log.
  def test_songs_past_64k_play_as_the_interpreter_logs_them
    run = DOS::CheckedRun.new
    run.run(long_songs, frames: 90)

    assert_operator run.opl_writes.size, :>, 60
  end
end
