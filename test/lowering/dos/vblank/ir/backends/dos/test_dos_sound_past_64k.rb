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

  # Maps of nearly 64K, and a song that takes what is near past it. The song is read with 16-bit
  # places, so it counts with the maps.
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

  def test_near_art_that_passes_64k_with_its_music_is_refused_in_plain_words
    DOS.new.build(maps(songs: false))
    error = assert_raises(DOS::LoweringError) { DOS.new.build(maps(songs: true)) }

    assert_match(/maps, backgrounds and music are \d+ bytes.*shorter songs/, error.message)
  end
end
