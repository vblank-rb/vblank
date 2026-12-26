# frozen_string_literal: true

require "test_helper"

# The one reader over a running cartridge plays a Super Nintendo cartridge in bsnes and answers
# the questions it answers for the other consoles.
class TestSNESVerifier < Minitest::Test
  Verifier = VBlank::Diagnostics::Verifier

  private def rom
    VBlank.build("READER", console: :snes, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
      hero = sprite :dot, at: [30, 40]
      steps = 7
      seen = 0
      game_loop do
        wait_vblank
        seen += 1
        if held(:right)
          steps += 1
          hero.x = 50
        end
      end
    end
  end

  # 128 sprites moved on every pass, too many to place in one frame, so that a frame ends with a
  # pass part way through placing them. Each is as far right of its column as the others: the
  # pass count, from 0 to 7.
  private def late_rom
    VBlank.build("LATE", console: :snes, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
      dots = Array.new(128) { |n| sprite :"dot#{n}", image: :dot, at: [(n % 16) * 14, 8 + ((n / 16) * 14)] }
      t = 0
      game_loop do
        t += 1
        t = 0 if t == 8
        dots.each_with_index { |d, n| d.x = ((n % 16) * 14) + t }
      end
    end
  end

  # How far right of its column each sprite read is.
  private def offsets(sprites) = sprites.map { |sprite| sprite.x % 14 }

  def test_a_read_part_way_through_a_pass_says_it_is_not_complete
    reader = Verifier.new(late_rom, frames: 8)
    reads = Array.new(24) do
      reader.step
      [reader.sprites_complete?, offsets(reader.sprites)]
    end
    complete, partial = reads.partition(&:first)

    refute_empty complete
    refute_empty partial
    complete.each { |_, seen| assert_equal [128, 1], [seen.length, seen.uniq.length] }
    # Part way through, what has been placed so far: fewer than all, and all of the one pass.
    partial.each do |_, seen|
      assert_operator seen.length, :<, 128
      assert_operator seen.uniq.length, :<=, 1
    end
  end

  def test_watched_sprites_are_complete_passes_however_late
    built = late_rom
    reader = Verifier.new(built, frames: 0).watch_sprites
    reader.step(40)
    kept = reader.sprites_by_frame

    assert_operator kept.length, :>=, 10
    kept.each do |shown|
      wanted = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: shown.frame).sprites
      assert_equal wanted.map { |s| [s.name, s.x, s.y] }.sort, shown.sprites.map { |s| [s.name, s.x, s.y] }.sort,
                   "pass #{shown.frame}"
    end
  end

  # A game that keeps a number in save memory and counts it up each pass.
  private def saving_rom
    VBlank.build("SAVER", console: :snes, out: StringIO.new, err: StringIO.new) do
      best = save_var :best, 5
      game_loop { best += 3 }
    end
  end

  # What a reader left open saved, and a weak map holding it, which loses it once Ruby has collected
  # it. A WeakRef keeps its references in a class variable that only the main Ractor may read, and
  # this run plays its tests in Ractors; a weak map is an object of its own.
  LeftOpen = Data.define(:save, :held) do
    def reader_alive? = held.key?(:reader)
  end

  # A reader nobody closed is collected by Ruby in the end, and the cartridge read next in this
  # process starts with its save memory as the console leaves it: the one cartridge's save is
  # never the other's. Most tests never close a reader, so this is the usual case.
  #
  # Readers earlier tests left open are collected first, so the copy of the core the open reader
  # takes is the one the next reader takes after it.
  def test_a_reader_left_open_hands_its_save_to_no_other_cartridge
    collect_readers_left_open
    left_open = Thread.new { play_reader_left_open }.value
    collect_readers_left_open
    refute left_open.reader_alive?, "the reader left open was collected"

    fresh = Verifier.new(saving_rom, frames: 0)
    fresh_save = fresh.save_bytes
    fresh.close

    refute_nil fresh_save
    # The first bytes are the save's own mark and the saved number.
    refute_equal left_open.save.byteslice(0, 16), fresh_save.byteslice(0, 16),
                 "the cartridge read next started from the open reader's save"
  end

  # Played on a thread of its own and let go of there: Ruby looks for what is still held on
  # every stack, and a word left on the test's own could keep the reader from being collected.
  private def play_reader_left_open
    reader = Verifier.new(saving_rom, frames: 10)
    LeftOpen.new(save: reader.save_bytes, held: ObjectSpace::WeakMap.new.tap { |held| held[:reader] = reader })
  end

  private def collect_readers_left_open = 3.times { GC.start(full_mark: true, immediate_sweep: true) }

  def test_it_reads_the_picture_at_the_consoles_size
    reader = Verifier.new(rom, frames: 8)

    assert_equal 256, reader.screen_width
    assert_equal 224, reader.screen_height
    assert reader.pixel_is?(33, 43, :red), "the sprite is where the game put it"
    refute reader.pixel_is?(120, 120, :red), "and nowhere else"
  end

  def test_it_reads_a_variable_and_the_sprites_by_name
    built = rom
    reader = Verifier.new(built, frames: 8, vars: built.var_addresses)
    hero = reader.sprites.first

    assert_equal 7, reader.var(:steps)
    assert_equal [30, 40], [hero.x, hero.y]
  end

  def test_a_step_holds_buttons_as_the_other_consoles_do
    built = rom
    reader = Verifier.new(built, frames: 8, vars: built.var_addresses)
    reader.step(4, keys: VBlank::IR::Buttons.mask(:right))

    assert_operator reader.var(:steps), :>, 7
    assert_equal 50, reader.sprites.first.x
  end

  def test_a_step_holds_the_second_controllers_buttons
    built = VBlank.build("JOINS", console: :snes, out: StringIO.new, err: StringIO.new) do
      joins = 0
      game_loop { joins += 1 if pressed(:start, player: 2) }
    end
    reader = Verifier.new(built, frames: 8, vars: built.var_addresses)
    reader.step(4, keys: VBlank::IR::Buttons.mask(:start))

    assert_equal 0, reader.var(:joins)

    reader.step(4, keys: VBlank::IR::Buttons.mask(:p2_start))

    assert_equal 1, reader.var(:joins)
  end

  def test_it_counts_the_passes_the_console_finished
    shorter = Verifier.new(rom, frames: 8).passes
    longer = Verifier.new(rom, frames: 18).passes

    assert_equal 10, longer - shorter
  end

  def test_two_runs_of_one_cartridge_are_one_picture
    built = rom

    assert Verifier.new(built, frames: 8).same_picture_as?(Verifier.new(built, frames: 8))
  end

  def test_the_colour_table_has_the_consoles_shape
    reader = Verifier.new(rom, frames: 8)

    assert_equal 256, reader.palette.size
    assert_equal 128, reader.palette(:sprites).size
    assert_equal 16, reader.palette(:sprites, 0).size
  end

  def test_a_game_that_makes_no_sound_is_silent
    assert Verifier.new(rom, frames: 20).silent?
  end

  # The console takes some frames to reach the game's first pass, so a frame's sound in the wrong
  # frame shows here: the first frames are quiet and the last are not.
  def test_it_records_each_frames_sound_when_the_game_makes_it
    reader = Verifier.new(beeper, frames: 40)
    energy = reader.audio_energy_by_frame

    assert reader.sound?
    assert_equal 40, energy.size
    assert_equal 0, energy.first
    assert_operator energy.last, :>, 0
    assert_equal 0, reader.audio_samples.size % 2, "left and right by turns"
  end

  # Its sound is 48000 samples a second, more than the other consoles' emulator hands over, so a
  # recording read at their rate is too many frames long.
  def test_a_recording_of_its_cartridge_is_as_long_as_the_frames_played
    heard = VBlank::Diagnostics::SoundRecording.of(beeper.source_program, on: :cartridge, frames: 40)

    assert_equal 48_000, heard.rate
    frame = heard.rate * heard.frame_seconds
    assert_in_delta 40, heard.samples.size / frame, 1
    assert_operator heard.samples.last(frame.round).map(&:abs).max, :>, 0
  end

  # The eight voices are not the other consoles' four, so a voice named as another console names
  # it is refused in plain words, naming the Super Nintendo's own.
  def test_hearing_a_voice_of_another_console_names_the_voices_it_has
    error = assert_raises(ArgumentError) { Verifier.new(beeper, frames: 2).hearing(only: :noise) }

    assert_match "no voice noise", error.message
    assert_match "voice0", error.message
  end

  private def beeper
    VBlank.build("BEEPER", console: :snes, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      define_sound :ping, frequency: 880, decay: :none
      n = 0
      game_loop do
        beep :ping if n == 3
        n += 1
      end
    end
  end
end
