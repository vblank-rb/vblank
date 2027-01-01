# frozen_string_literal: true

require "test_helper"
require "many_tiles"

# A PlayStation game whose levels do not all fit in the console's 2 megabytes of RAM, built as a
# disc that holds each level's code and tables, and played from it in Beetle PSX, held to the
# interpreter after every pass, its music included. The game says nothing about the disc: the levels
# are its scenes. The console's own games read a level over the last level's, into the same memory,
# and emptied the processor's instruction cache before they ran it (psx-spx, "CDROM Controller",
# "Cache Control").
class TestPS1LevelsFromDisc < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # Words in each level's map: the cave and the sea 240K each, more than stays free beside the
  # sky's 1.8 megabytes, so no level stays in memory. The levels' code is at the same addresses,
  # and dig and swim are long straight runs of it: the sea is quick to read after the cave, so
  # some of the cave's instructions are still in the processor's cache when the sea starts unless
  # the load empties it.
  LEVEL_WORDS = [60_000, 60_000, 450_000].freeze

  def self.entry(level, at) = (level * 1_000_000) + (at * 7)

  # Passes 1 and 2 are the cave, 3 the sea, 4 the sky, and 5 on the cave again. Each level reads its
  # own map, near its end, and calls a routine no other level calls, and one all of them call. The
  # cave and the sea load a group of table_groups too.
  private def levels_game(sizes)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      cave_map, sea_map, sky_map = sizes.each_with_index.map do |words, level|
        table :"map#{level}", Array.new(words) { |at| TestPS1LevelsFromDisc.entry(level, at) }, width: :word
      end
      cave_end, sea_end, sky_end = sizes.map { |words| words - 8 }
      rubies = table :rubies, [5, 6]
      pearls = table :pearls, [50, 60]
      gems = table_groups :gems, 0 => [:rubies], 1 => [:pearls]
      song(:tune) do
        tempo 150
        voice(:lead) { |v| 8.times { v.note :C5, :sixteenth } }
      end
      level = 0
      passes = 0
      read = 0
      total = 0
      scene :cave do
        read = cave_map[cave_end + passes]
        gems.load 0
        total += rubies[1]
        call :dig
        call :count
      end
      scene :sea do
        read = sea_map[sea_end + passes]
        gems.load 1
        total += pearls[1]
        call :swim
        call :count
      end
      scene :sky do
        read = sky_map[sky_end + passes]
        call :fly
        call :count
      end
      func(:dig) do
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
        total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1; total += 1
      end
      func(:swim) do
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
        total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10; total += 10
      end
      func(:fly) { total += 10_000 }
      func(:count) { passes += 1 }
      play_song :tune
      game_loop do
        case level
        when 0 then call :cave
        when 1 then call :sea
        when 2 then call :sky
        end
        level = 1 if passes == 2
        level = 2 if passes == 3
        level = 0 if passes == 4
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  def test_levels_too_big_together_are_each_read_from_the_disc_as_they_start
    program = levels_game(LEVEL_WORDS)
    run = PS1::CheckedRun.new
    rom = run.build(program)

    assert rom.disc, "a game too big to be whole in memory is built as a disc"
    assert_operator LEVEL_WORDS.sum * 4, :>, VBlank::Console::PS1Hardware::RAM_SIZE, "the levels are more than RAM holds"
    assert_operator rom.bytes.bytesize, :<, LEVEL_WORDS.min * 4, "the program holds none of the levels"

    run.run(program, frames: 6)

    assert_equal 6, run[:passes]
    assert_equal self.class.entry(0, LEVEL_WORDS[0] - 3), run[:read]
    assert_equal (4 * (6 + 96)) + (60 + 960) + 10_000, run[:total]
    # The frames a pass's load took are the ones the next pass answers for.
    { 2 => 0, 4 => 1, 5 => 2, 6 => 0 }.each do |pass, level|
      at_double_speed = LEVEL_WORDS[level] * 4 / 2048 * 60 / 150
      assert_operator run.frames_took(pass), :>=, at_double_speed, "pass #{pass} read level #{level}"
    end
    [3, 7].each { |pass| assert_equal 1, run.frames_took(pass), "a pass in the level already in memory reads nothing" }
    # The levels' routines have one address, so a profile cannot say which ran.
    error = assert_raises(VBlank::ProfileError) { VBlank::Diagnostics::PS1Profiler.run(rom) }
    assert_match(/slices/, error.message)
  end

  # The cave starts a song of its own, with a long note on a shaped instrument, and a sound effect,
  # and stops neither. The sea is read over it from the third pass and plays on under them.
  private def sounding_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      cave_map, sea_map = Array.new(2) { |level| table :"map#{level}", Array.new(300_000, level), width: :word }
      instrument :horn, pcm: [60, 20, -60, -20] * 2_000, rate: 8_000, note: :C4, envelope: { release: 0.5 }
      song(:drone) do
        tempo 150
        voice(:lead) { |v| 16.times { |n| v.note n.even? ? :C5 : :G5, :eighth } }
        voice(:held, plays: :horn) { |v| v.note :C4, :whole; v.note :E4, :whole }
      end
      long = VBlank::Audio::Score.new(
        tempo: 150, plays_once: true,
        parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C6, length: 400)])]
      )
      effects = sound_effects :sfx, { long: long }
      level = 0
      passes = 0
      read = 0
      scene :cave do
        read = cave_map[passes]
        play_song :drone if passes == 0
        effects.play :long if passes == 1
        passes += 1
      end
      scene :sea do
        read = sea_map[passes]
        passes += 1
      end
      game_loop do
        case level
        when 0 then call :cave
        when 1 then call :sea
        end
        level = 1 if passes == 2
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The checked run holds the sound chip's voices and the sound log to the interpreter's after every
  # pass, so the song and the effect are heard to go on from memory that stays.
  def test_a_song_and_a_sound_one_level_started_play_on_in_the_next
    program = sounding_game
    run = PS1::CheckedRun.new
    rom = run.build(program)

    assert rom.disc, "two levels too big to be in memory together are read from the disc"
    run.run(program, frames: 60)

    assert_equal 60, run[:passes]
    assert_equal 1, run[:read], "the sea's map is the one read"
  end

  # Two levels too big to be in memory together, and a pause screen of a few instructions, with
  # music and a list of +slots+ numbers. The first pass and the second are the cave, the third the
  # pause, and then the cave again. The sea is never played.
  private def pause_game(slots)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      cave_map = table :map0, Array.new(300_000, 1), width: :word
      sea_map = table :map1, Array.new(300_000, 2), width: :word
      kept = list :kept, capacity: slots
      song(:tune) do
        tempo 150
        voice(:lead) { |v| 8.times { v.note :C5, :sixteenth } }
      end
      mode = 0
      passes = 0
      total = 0
      scene(:cave) do
        total += cave_map[total % 7]
        kept << total if passes == 0
      end
      scene(:sea) { total += sea_map[total % 7] }
      scene(:pause) { total += 100 }
      play_song :tune
      game_loop do
        case mode
        when 0 then call :cave
        when 1 then call :sea
        when 2 then call :pause
        end
        passes += 1
        mode = 2 if passes == 2
        mode = 0 if passes == 3
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_pause_screen_stays_in_memory_so_coming_back_reads_nothing
    program = pause_game(1)
    run = PS1::CheckedRun.new
    rom = run.build(program)
    run.run(program, frames: 6)

    assert rom.disc, "the two big levels are read from the disc"
    assert_equal 1 + 1 + 100 + 3, run[:total]
    # A read is answered for by the pass after the one that made it: the pause's by the fourth,
    # and the cave's, were it read again, by the fifth.
    assert_equal [1, 1, 1], [4, 5, 6].map { |pass| run.frames_took(pass) }
  end

  # The BIOS runs code of its own from 80030000h before it loads a disc's program (psx-spx, "BIOS
  # Memory Map"), and a program that keeps this much has its first instruction among that code. The
  # checked run must take the program's start from the program's own instructions being there.
  def test_a_program_that_starts_where_the_bios_ran_code_is_checked_from_its_own_start
    program = pause_game(32_000)
    run = PS1::CheckedRun.new
    rom = run.build(program)

    assert_operator rom.built.code.fetch("rt_boot") & 0x1F_FFFF, :>=, 0x3_0000, "the program starts among the BIOS's code"
    run.run(program, frames: 4)
    assert_operator frames_to_first_pass(rom), :<, 400, "the emulator finds the program's start after the BIOS's seconds"
  end

  # The frames a reader of +rom+ plays, which count from the program's start, until its first pass
  # has ended, up to 900.
  private def frames_to_first_pass(rom)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 1, vars: rom.var_addresses)
    frames = 1
    frames += 1 while frames < 900 && reader.step.var(:passes).zero?
    frames
  end

  # Pictures of each level of the art game, each PICTURE_SIDE texels square and of more than 256
  # colours, so each takes 32K of video memory: one level's fit beside the screen, not all three
  # levels'.
  PICTURES_PER_LEVEL = 7
  PICTURE_SIDE = 128

  # The colours of picture +number+ of +level+, none the same as another picture's.
  def self.art(level, number)
    Array.new(PICTURE_SIDE * PICTURE_SIDE) { |at| ((at * (level + 2)) + (number * 977)) & 0x7FFF }
  end

  # The same three scenes in the same order, each with a map, a set of tiles and sprites of its own.
  private def art_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      screen :tiled
      maps = %i[red green blue].each_with_index.map do |color, level|
        ManyTiles.declare(self, :"set#{level}", 40, color, from: level * 40)
      end
      3.times do |level|
        PICTURES_PER_LEVEL.times do |number|
          image :"art#{level}_#{number}", width: PICTURE_SIDE, height: PICTURE_SIDE,
                                          data: TestPS1LevelsFromDisc.art(level, number)
        end
      end
      song(:tune) do
        tempo 150
        voice(:lead) { |v| 8.times { v.note :C5, :sixteenth } }
      end
      level = 0
      passes = 0
      scene :cave do
        floor = background :cave_floor, tiles: :set0, map: maps[0]
        floor.set_tile 1, 1, 30 if passes == 0
        PICTURES_PER_LEVEL.times { |n| sprite :"cave#{n}", at: [n * 40, 24 + (n * 20)], image: :"art0_#{n}" }
        passes += 1
      end
      scene :sea do
        background :sea_floor, tiles: :set1, map: maps[1]
        PICTURES_PER_LEVEL.times { |n| sprite :"sea#{n}", at: [n * 40, 24 + (n * 20)], image: :"art1_#{n}" }
        passes += 1
      end
      scene :sky do
        background :sky_floor, tiles: :set2, map: maps[2]
        PICTURES_PER_LEVEL.times { |n| sprite :"sky#{n}", at: [n * 40, 24 + (n * 20)], image: :"art2_#{n}" }
        passes += 1
      end
      play_song :tune
      game_loop do
        case level
        when 0 then call :cave
        when 1 then call :sea
        when 2 then call :sky
        end
        level = 1 if passes == 2
        level = 2 if passes == 3
        level = 0 if passes == 4
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The checked run holds every pass's picture to the interpreter's, so each level's map, tiles and
  # sprites are seen to be read and sent to video memory before the pass that shows them, and the
  # cell the cave changed in its first pass is seen back as declared when the cave starts again.
  def test_each_levels_maps_and_pictures_are_read_with_it
    program = art_game
    run = PS1::CheckedRun.new
    rom = run.build(program)

    assert rom.disc, "levels whose pictures do not all fit in video memory are built as a disc"
    assert_operator rom.bytes.bytesize, :<, 3 * PICTURES_PER_LEVEL * PICTURE_SIDE * PICTURE_SIDE * 2,
                    "the program holds no level's pictures"

    run.run(program, frames: 6)

    assert_equal 6, run[:passes]
    assert_equal 1, run.frames_took(3), "a pass in the level already in memory reads nothing"
    assert_operator run.frames_took(6), :>, 1, "the cave is read again when the game comes back to it"
  end

  # Pictures of each level of a game of two, which do not fit in video memory together.
  PICTURES_PER_SIDE = 11

  # A game of the scenes cave and sea, +screen+ declared as given, each with pictures of its own.
  # The block declares the scenes and the game loop.
  private def two_level_game(*screen, **options, &game)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      screen(*screen, **options)
      2.times do |level|
        PICTURES_PER_SIDE.times do |number|
          image :"art#{level}_#{number}", width: PICTURE_SIDE, height: PICTURE_SIDE,
                                          data: TestPS1LevelsFromDisc.art(level, number)
        end
      end
      instance_exec(&game)
    end
    b.finalize_program
    b.program
  end

  private def assert_plays_from_disc(program, frames:)
    run = PS1::CheckedRun.new
    assert run.build(program).disc, "two levels whose pictures do not fit together are built as a disc"
    run.run(program, frames: frames)
    assert_equal frames, run[:n]
  end

  # A pass places the sprites of the scene its number picked as the pass began, which need not be
  # the scene it ran: the number can change before the case that reads it, and a pass can run no
  # scene. The sea's first sprite has two pictures, so the two levels' tables differ in shape.
  def test_sprites_are_placed_with_their_own_level_read_whatever_the_pass_ran
    program = two_level_game(:tiled) do
      n = 0
      mode = 0
      scene(:cave) { PICTURES_PER_SIDE.times { |k| sprite :"cave#{k}", at: [k * 20, k * 15], image: :"art0_#{k}" } }
      scene(:sea) do
        sprite :flip, at: [100, 100], frames: %i[art1_0 art1_1], rate: 2
        PICTURES_PER_SIDE.times { |k| sprite :"sea#{k}", at: [200 - (k * 20), k * 15], image: :"art1_#{k}" }
      end
      game_loop do
        n += 1
        mode = 1 if n == 3
        if n != 6
          case mode
          when 0 then call :cave
          when 1 then call :sea
          end
        end
        mode = 0 if n == 5
        wait_vblank
      end
    end

    assert_plays_from_disc(program, frames: 8)
  end

  # On a tear-free screen the sprites over the picture are placed as a pass's page is shown, from
  # a number that can already name the next level, and the first pass shows before any other.
  def test_sprites_over_a_tear_free_picture_are_placed_with_their_level_read
    program = two_level_game(:bitmap, tear_free: true) do
      n = 0
      mode = 0
      scene(:cave) do
        clear_screen :black
        7.times { |k| blit :"art0_#{k}", (k % 5) * 40, (k / 5) * 30 }
        sprite :crab, at: [20, 150], image: :art0_7, over_picture: true
      end
      scene(:sea) do
        clear_screen :blue
        7.times { |k| blit :"art1_#{k}", (k % 5) * 40, (k / 5) * 30 }
        sprite :fish, at: [160, 130], image: :art1_7, over_picture: true
      end
      game_loop do
        case mode
        when 0 then call :cave
        when 1 then call :sea
        end
        n += 1
        mode = 1 if n == 3
        wait_vblank
      end
    end

    assert_plays_from_disc(program, frames: 6)
  end

  # A timer's handler runs whichever level is in memory, so the picture it draws stays there, even
  # one a level draws too.
  def test_a_picture_a_timer_and_one_level_draw_stays_in_memory
    program = two_level_game(:bitmap) do
      image :badge, width: 24, height: 24, data: Array.new(24 * 24) { |at| (at * 53) & 0x7FFF }
      n = 0
      mode = 0
      scene(:cave) do
        PICTURES_PER_SIDE.times { |k| blit :"art0_#{k}", (k % 5) * 40, (k / 5) * 30 }
        blit :badge, 200, 10
      end
      scene(:sea) { PICTURES_PER_SIDE.times { |k| blit :"art1_#{k}", (k % 5) * 40, (k / 5) * 30 } }
      beat = timer :beat, per_second: 60
      beat.on_tick { blit :badge, 10, 200 }
      game_loop do
        case mode
        when 0 then call :cave
        when 1 then call :sea
        end
        n += 1
        mode = 1 if n == 3
        wait_vblank
      end
    end

    assert_plays_from_disc(program, frames: 6)
  end

  # Two levels that fit in memory together: nothing of them needs the disc.
  private def small_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      cave_map, sea_map = Array.new(2) { |level| table :"map#{level}", Array.new(1_000, level), width: :word }
      level = 0
      read = 0
      scene(:cave) { read = cave_map[999] }
      scene(:sea) { read = sea_map[999] }
      game_loop do
        case level
        when 0 then call :cave
        when 1 then call :sea
        end
        level = 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_game_that_fits_is_built_whole_with_no_disc
    rom = PS1::CheckedRun.new.build(small_game)

    assert_nil rom.disc
    refute rom.built.code.key?("rt_level_load"), "a program that is whole carries nothing to load levels with"
    assert_operator rom.bytes.bytesize, :>, 2 * 4_000, "the program holds both levels"
  end

  def test_levels_too_big_one_at_a_time_are_refused_counting_one_level
    held = PS1::R3000::Holding.new(what: "the game's tables", fix: "make its tables shorter")
    piece = lambda do |name, bytes|
      asm = PS1::R3000.new(name, holds: held)
      asm.label(name)
      asm.data_bytes(Array.new(bytes, 0))
      asm.section
    end
    levels = [[piece.call("big level", 900_000)], [piece.call("small level", 1_000)]]

    error = assert_raises(PS1::Linker::TooBig) { PS1::Linker.new([piece.call("always", 1_200_000)], levels: levels).link }

    assert_match(/with its biggest level/, error.message)
    assert_match(/2101\d\d\d bytes/, error.message, "what is in memory at once, not every level")
  end
end
