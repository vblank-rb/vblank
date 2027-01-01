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

  # A scene kept in memory is part of the program's file, which the BIOS reads before the program
  # starts, so only small ones are kept: the third scene here, with a table of 200,000 bytes, is
  # read as it starts, though memory has room for it.
  def test_a_scene_that_is_not_small_is_read_from_the_disc_though_memory_has_room_for_it
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      maps = [300_000, 300_000, 50_000].each_with_index.map do |words, level|
        table :"map#{level}", Array.new(words, level + 1), width: :word
      end
      mode = 0
      total = 0
      3.times { |level| scene(:"level#{level}") { total += maps[level][total % 7] } }
      game_loop do
        case mode
        when 0 then call :level0
        when 1 then call :level1
        when 2 then call :level2
        end
        mode += 1 if mode < 2
        wait_vblank
      end
    end
    b.finalize_program
    program = b.program
    run = PS1::CheckedRun.new
    rom = run.build(program)
    run.run(program, frames: 6)

    assert_equal 3, rom.built.levels.size
    assert_equal 2, run[:mode]
  end

  # Two levels read from the disc, and a program file of more than 1.3 MB, most of it a table
  # both read. With +stuck+, the game loop's first turn never ends.
  private def slow_starting_game(stuck: false)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      every = table :every, Array.new(345_000, 7), width: :word
      maps = Array.new(2) { |level| table :"map#{level}", Array.new(120_000, level + 1), width: :word }
      mode = 0
      total = 0
      2.times { |level| scene(:"level#{level}") { total += maps[level][total % 7] + every[total % 11] } }
      game_loop do
        case mode
        when 0 then call :level0
        when 1 then call :level1
        end
        repeat(2_000_000_000) { total += 1 } if stuck
        mode = 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The BIOS reads a disc's program before it starts, which for a long one is more frames than a
  # pass may take before the game is taken to be stuck. Those frames are no pass's.
  def test_a_program_that_takes_longer_to_start_than_a_pass_may_take_is_checked
    program = slow_starting_game
    run = PS1::CheckedRun.new
    rom = run.build(program)

    assert rom.disc, "the two levels are read from the disc"
    assert_operator rom.bytes.bytesize, :>, 1_300_000, "the program file takes the BIOS a while"
    run.run(program, frames: 4)
    assert_equal 1, run[:mode]
  end

  def test_a_disc_program_stuck_once_it_has_started_is_stopped
    program = slow_starting_game(stuck: true)

    error = assert_raises(VBlank::IR::Backends::RunComparison::StuckPass) { PS1::HeadlessRun.new.run(program, frames: 4) }

    assert_match(/did not end pass 2 in/, error.message)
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

  private def assert_plays_from_disc(program, frames:, passes: frames)
    run = PS1::CheckedRun.new
    assert run.build(program).disc, "two levels whose pictures do not fit together are built as a disc"
    run.run(program, frames: frames)
    assert_equal passes, run[:n]
  end

  # A pass places the sprites of the scene the last `case` to run picked, whatever the number is
  # by the end of the pass, and a pass can run no scene. The sea's first sprite has two pictures,
  # so the two levels' tables differ in shape.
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

  # Two levels that go on the disc for their tables, the first of +pictures+ of each level's
  # sprites, where the second waits for the screen as it starts.
  private def waiting_game(pictures)
    two_level_game(:tiled) do
      tables = Array.new(2) { |level| table :"map#{level}", Array.new(PAIR_WORDS) { |at| TestPS1LevelsFromDisc.entry(level, at) }, width: :word }
      n = 0
      mode = 0
      read = 0
      scene(:cave) do
        pictures.times { |k| sprite :"cave#{k}", at: [k * 20, k * 15], image: :"art0_#{k}" }
        read = tables[0][n]
      end
      scene(:sea) do
        pictures.times { |k| sprite :"sea#{k}", at: [200 - (k * 20), k * 15], image: :"art1_#{k}" }
        read = tables[1][n]
        wait_vblank if n == 3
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
  end

  # A wait in the code of a level that has just been read comes before its sprites are placed,
  # while those of the level before still show. Their pictures are kept, so the checked run,
  # which holds that wait's frame to the interpreter's too, sees them drawn.
  def test_a_level_that_waits_as_it_starts_still_shows_the_sprites_of_the_level_before
    assert_plays_from_disc(waiting_game(3), frames: 8, passes: 7) # the scene's own wait takes a frame
  end

  def test_pictures_that_a_wait_keeps_and_video_memory_cannot_hold_are_refused_naming_the_wait
    error = assert_raises(VBlank::BuildError) { PS1::CheckedRun.new.build(waiting_game(PICTURES_PER_SIDE)) }

    assert_match(/the scene :sea waits for the screen/, error.message)
  end

  # A wait keeps the pictures of the scenes' sprites in memory, and this game has none: its
  # pictures are painted, and the loop paints both scenes' pictures.
  def test_a_wait_is_not_blamed_where_it_keeps_no_sprites_pictures
    program = two_level_game(:bitmap) do
      n = 0
      mode = 0
      scene(:cave) { PICTURES_PER_SIDE.times { |k| blit :"art0_#{k}", k * 20, 0 } }
      scene(:sea) do
        wait_vblank if n == 3
        PICTURES_PER_SIDE.times { |k| blit :"art1_#{k}", k * 20, 0 }
      end
      game_loop do
        case mode
        when 0 then call :cave
        when 1 then call :sea
        end
        2.times { |level| PICTURES_PER_SIDE.times { |k| blit :"art#{level}_#{k}", k * 20, 80 + (level * 60) } }
        n += 1
        mode = 1 if n == 2
        wait_vblank
      end
    end

    error = assert_raises(VBlank::BuildError) { PS1::CheckedRun.new.build(program) }

    refute_match(/waits for the screen/, error.message)
  end

  # A level change reads once where the scene's number changes above the `case`, inside a
  # scene, or after the `case`.
  def test_a_change_of_level_reads_once
    program = two_level_game(:tiled) do
      n = 0
      mode = 0
      scene(:cave) do
        PICTURES_PER_SIDE.times { |k| sprite :"cave#{k}", at: [k * 20, k * 15], image: :"art0_#{k}" }
        mode = 1 if n == 7
      end
      scene(:sea) { PICTURES_PER_SIDE.times { |k| sprite :"sea#{k}", at: [200 - (k * 20), k * 15], image: :"art1_#{k}" } }
      game_loop do
        n += 1
        mode = 1 if n == 3
        case mode
        when 0 then call :cave
        when 1 then call :sea
        end
        mode = 0 if n == 5
        wait_vblank
      end
    end
    assert_one_read_a_change(program)
  end

  # The same where the `case` is inside an `if`.
  def test_a_change_of_level_picked_inside_an_if_reads_once
    program = two_level_game(:tiled) do
      n = 0
      mode = 0
      scene(:cave) do
        PICTURES_PER_SIDE.times { |k| sprite :"cave#{k}", at: [k * 20, k * 15], image: :"art0_#{k}" }
        mode = 1 if n == 7
      end
      scene(:sea) { PICTURES_PER_SIDE.times { |k| sprite :"sea#{k}", at: [200 - (k * 20), k * 15], image: :"art1_#{k}" } }
      game_loop do
        n += 1
        mode = 1 if n == 3
        if n > 0
          case mode
          when 0 then call :cave
          when 1 then call :sea
          end
        end
        mode = 0 if n == 5
        wait_vblank
      end
    end

    assert_one_read_a_change(program)
  end

  # Plays +program+, which goes to the sea, back to the cave and to the sea again.
  private def assert_one_read_a_change(program)
    run = PS1::CheckedRun.new
    run.build(program)
    run.run(program, frames: 10)

    # The read of the level the game starts in counts among the second pass's frames.
    reads = (3..10).map { |pass| run.frames_took(pass) }.select { |frames| frames > 1 }
    assert_equal 3, reads.size, "one read a change, to the sea, back to the cave and to the sea"
    assert_operator reads.max, :<, 2 * reads.min, "no pass reads twice"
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

  # Four levels in two pairs, each pair with a table and pictures of its own. Kept in memory for
  # every level, the two tables are more than RAM holds and the two sets of pictures more than
  # video memory does; with each level holding its pair's, one level's fit.
  PAIR_WORDS = 265_000
  PAIR_PICTURES = 12

  private def paired_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      screen :tiled
      tables = Array.new(2) { |pair| table :"map#{pair}", Array.new(PAIR_WORDS) { |at| TestPS1LevelsFromDisc.entry(pair, at) }, width: :word }
      2.times do |pair|
        PAIR_PICTURES.times do |number|
          image :"art#{pair}_#{number}", width: PICTURE_SIDE, height: PICTURE_SIDE,
                                         data: TestPS1LevelsFromDisc.art(pair, number)
        end
      end
      level = 0
      passes = 0
      read = 0
      4.times do |at|
        pair = at / 2
        scene(:"level#{at}") do
          read = tables[pair][passes + at]
          PAIR_PICTURES.times { |n| sprite :"level#{at}_#{n}", at: [n * 16, 24 + (at * 30)], image: :"art#{pair}_#{n}" }
        end
      end
      game_loop do
        case level
        when 0 then call :level0
        when 1 then call :level1
        when 2 then call :level2
        when 3 then call :level3
        end
        passes += 1
        level = passes % 4
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  def test_what_two_levels_of_four_use_is_read_with_each_of_them
    program = paired_game
    run = PS1::CheckedRun.new
    rom = run.build(program)

    assert rom.disc, "the four levels are read from the disc"
    assert_operator 2 * PAIR_WORDS * 4, :>, VBlank::Console::PS1Hardware::RAM_SIZE, "the two tables are more than RAM holds"
    beside_screen = VBlank::Console::PS1Hardware::VRAM_HEIGHT *
                    (VBlank::Console::PS1Hardware::VRAM_WIDTH - VBlank::Console::PS1Hardware::SCREEN_WIDTH)
    assert_operator 2 * PAIR_PICTURES * PICTURE_SIDE * PICTURE_SIDE, :>, beside_screen,
                    "the two sets of pictures, a halfword a texel, are more than video memory holds"
    run.run(program, frames: 6)

    assert_equal 6, run[:passes]
    assert_equal self.class.entry(0, 6), run[:read], "the first level's table, read from its own copy"
  end

  # Two levels whose sprites meet pixel by pixel: where each picture draws is kept a byte a pixel,
  # which for both levels' pictures and one level's table is more than memory holds.
  MEETING_POSES = 32
  MEETING_WORDS = 220_000

  # Picture +number+ of +level+ as rows of art, each picture drawn at pixels of its own.
  def self.striped(level, number)
    Array.new(PICTURE_SIDE) { |y| Array.new(PICTURE_SIDE) { |x| (x + (y * (level + 2)) + number) % 7 < 3 ? "#" : "." }.join }.join("\n")
  end

  private def meeting_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      screen :tiled
      tables = Array.new(2) { |level| table :"map#{level}", Array.new(MEETING_WORDS) { |at| TestPS1LevelsFromDisc.entry(level, at) }, width: :word }
      poses = Array.new(2) do |level|
        Array.new(MEETING_POSES) do |number|
          image(:"pose#{level}_#{number}", "#" => :red, "." => :transparent) { TestPS1LevelsFromDisc.striped(level, number) }
          :"pose#{level}_#{number}"
        end
      end
      passes = 0
      met = 0
      read = 0
      2.times do |level|
        scene(:"level#{level}") do
          hero = sprite :"hero#{level}", at: [40, 40], frames: poses[level], rate: 1
          foe = sprite :"foe#{level}", at: [150, 40], image: poses[level][1]
          hero.move_to 40 + (passes * 30), 40
          met += 1 if hero.overlaps?(foe)
          read = tables[level][passes]
        end
      end
      level = 0
      game_loop do
        level = 1 if passes == 3
        case level
        when 0 then call :level0
        when 1 then call :level1
        end
        passes += 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  def test_what_tells_whether_pixels_meet_is_read_with_its_level
    program = meeting_game
    run = PS1::CheckedRun.new

    assert run.build(program).disc, "the two levels are read from the disc"
    masks = MEETING_POSES * PICTURE_SIDE * PICTURE_SIDE
    assert_operator (2 * masks) + (MEETING_WORDS * 4) + (masks / 2), :>, VBlank::Console::PS1Hardware::RAM_SIZE,
                    "both levels' masks beside one level's table and pictures are more than RAM holds"
    run.run(program, frames: 6)

    assert_equal 6, run[:passes]
    assert_operator run[:met], :>, 0, "the pictures met"
  end

  # Two rooms with walls of their own, three pictures of 65536 texels each: video memory holds
  # one room's, not both.
  WALL_SIDE = 256
  WALLS = 3

  def self.wall(number) = Array.new(WALL_SIDE * WALL_SIDE) { |at| ((at * 3) + (number * 4099)) & 0x7FFF }

  # Two passes a level, round and round the first +turns+ of three levels; +rooms+ is the room each
  # draws. The level +changed+ changes its room on its first pass, by +change+: :picture shows a
  # wall with another's picture, :light adds light at the corners of the first wall.
  private def walls_game(rooms: [0, 1, 0], turns: 2, change: nil, changed: 0)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      screen :bitmap, tear_free: true
      shading :dim, colors: [0x7FFF, 0x0000], levels: [[1, 1], [0, 1]]
      halls = Array.new(2) do |room|
        WALLS.times do |number|
          image :"wall#{room}_#{number}", width: WALL_SIDE, height: WALL_SIDE,
                                          data: TestPS1LevelsFromDisc.wall((room * WALLS) + number)
        end
        place(:"room#{room}", shading: :dim) do
          WALLS.times do |number|
            left = number - 1.5
            face point(left, 0.5, 0.0), point(left + 0.9, 0.5, 0.0), point(left + 0.9, -0.5, 0.0), point(left, -0.5, 0.0),
                 picture: :"wall#{room}_#{number}", on_picture: [[0, 0], [WALL_SIDE, 0], [WALL_SIDE, WALL_SIDE], [0, WALL_SIDE]],
                 light: 0.2
          end
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, -9.0]
      passes = 0
      rooms.each_with_index do |room, level|
        scene(:"level#{level}") do
          clear_screen :black
          if level == changed && passes == changed * 2
            change_picture :"room#{room}", slot: :"wall#{room}_0", to: :"wall#{room}_2" if change == :picture
            4.times { |corner| halls[room].point_lights[corner] = 0.6 } if change == :light
          end
          draw_place :"room#{room}", seen_by: eye
        end
      end
      level = 0
      game_loop do
        level = (passes / 2) % turns
        case level
        when 0 then call :level0
        when 1 then call :level1
        when 2 then call :level2
        end
        passes += 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The checked run holds every pass's picture to the interpreter's, up to and past the pass the
  # first level is read again on.
  private def assert_rooms_play_from_disc(program, frames:)
    run = PS1::CheckedRun.new

    assert run.build(program).disc, "the two rooms' walls do not fit in video memory together"
    run.run(program, frames: frames)

    assert_equal frames, run[:passes]
  end

  def test_the_pictures_on_a_levels_walls_are_read_with_it
    assert_rooms_play_from_disc(walls_game, frames: 6)
  end

  # A wall's picture is held in the room's records, which go with the level.
  def test_a_wall_whose_picture_the_game_changed_shows_it_when_its_level_is_read_again
    assert_rooms_play_from_disc(walls_game(change: :picture), frames: 6)
  end

  def test_light_the_game_added_is_on_the_walls_when_their_level_is_read_again
    assert_rooms_play_from_disc(walls_game(change: :light), frames: 6)
  end

  # Levels 0 and 1 draw one room, each from records of its own: level 1 changes a wall, and level
  # 0 shows it when it is read again, after level 2's room.
  def test_a_wall_changed_in_one_level_shows_in_another_level_that_draws_the_room
    assert_rooms_play_from_disc(walls_game(rooms: [0, 0, 1], turns: 3, change: :picture, changed: 1), frames: 8)
  end

  # Two levels, each with a wide map of its own that the game changes. Only one is up at a time, and
  # a level goes up with its cells as declared, so one room for the changed copy serves both.
  MAP_COLUMNS = 100
  MAP_ROWS = 64

  def test_the_changed_copies_of_two_levels_maps_take_one_room
    program = two_level_game(:tiled) do
      image(:green_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:red_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :ground, "#" => :green_tile, "r" => :red_tile
      maps = Array.new(2) do |level|
        Array.new(MAP_ROWS) { |row| Array.new(MAP_COLUMNS) { |column| ((column / (level + 1)) + row).even? ? "#" : "r" }.join }
      end
      n = 0
      mode = 0
      scene(:cave) do
        floor = background :cave_floor, tiles: :ground, map: maps[0]
        floor.set_tile n, 2, "r"
        PICTURES_PER_SIDE.times { |k| sprite :"cave#{k}", at: [k * 20, 100], image: :"art0_#{k}" }
      end
      scene(:sea) do
        floor = background :sea_floor, tiles: :ground, map: maps[1]
        floor.set_tile n, 4, "#"
        PICTURES_PER_SIDE.times { |k| sprite :"sea#{k}", at: [k * 20, 100], image: :"art1_#{k}" }
      end
      game_loop do
        case mode
        when 0 then call :cave
        when 1 then call :sea
        end
        n += 1
        mode = 1 if n == 3
        mode = 0 if n == 6
        wait_vblank
      end
    end
    run = PS1::CheckedRun.new
    rom = run.build(program)

    assert rom.disc, "the two levels are read from the disc"
    copies = rom.built.memory_areas.first.claims.select { |claim| claim.name.start_with?("the changed cells") }
    assert_operator copies.sum(&:bytes), :<, 2 * MAP_COLUMNS * MAP_ROWS * 2, "the two copies are not both in memory"
    run.run(program, frames: 9)

    assert_equal 9, run[:n]
  end

  # The code that places a scene's sprites is its level's alone, so memory does not hold more of it
  # for each level more.
  def test_the_code_that_places_a_levels_sprites_is_read_with_it
    program = two_level_game(:tiled) do
      n = 0
      mode = 0
      scene(:cave) { PICTURES_PER_SIDE.times { |k| sprite :"cave#{k}", at: [k * 20, k * 15], image: :"art0_#{k}" } }
      scene(:sea) { PICTURES_PER_SIDE.times { |k| sprite :"sea#{k}", at: [200 - (k * 20), k * 15], image: :"art1_#{k}" } }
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
    run = PS1::CheckedRun.new
    rom = run.build(program)
    first_level_code = rom.built.code.fetch("routine _scene_cave")
    placings = rom.built.code.keys.grep(/\Alevel sprites \d+\z/)

    assert_equal 2, placings.size, "a routine places each level's sprites"
    placings.each { |label| assert_operator rom.built.code.fetch(label), :>=, first_level_code, "#{label} is in a level" }
    run.run(program, frames: 8)
    assert_equal 8, run[:n]
  end

  # A map chosen while a level runs is copied onto its plane by code that stays in memory. The map
  # is still its level's alone, and is read with it.
  def test_a_map_that_code_in_memory_puts_up_is_read_with_its_level
    program = two_level_game(:tiled) do
      image(:green_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:red_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :ground, "#" => :green_tile, "r" => :red_tile
      rooms = Array.new(2) do |level|
        { hall: Array.new(32) { "#r" * 16 }, cellar: Array.new(32) { (level.zero? ? "r###" : "rr##") * 8 } }
      end
      n = 0
      mode = 0
      scene(:cave) do
        floor = background :cave_floor, tiles: :ground, map: rooms[0]
        floor.show_map :cellar if n == 1
        PICTURES_PER_SIDE.times { |k| sprite :"cave#{k}", at: [k * 20, 100], image: :"art0_#{k}" }
      end
      scene(:sea) do
        floor = background :sea_floor, tiles: :ground, map: rooms[1]
        floor.show_map :cellar if n == 4
        PICTURES_PER_SIDE.times { |k| sprite :"sea#{k}", at: [k * 20, 100], image: :"art1_#{k}" }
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
    run = PS1::CheckedRun.new
    rom = run.build(program)

    assert rom.disc, "the two levels are read from the disc"
    first_level_code = rom.built.code.fetch("routine _scene_cave")
    grids = rom.built.code.keys.grep(/\Atiles grid \d+\z/)
    assert_equal 4, grids.size
    grids.each { |grid| assert_operator rom.built.code.fetch(grid), :>, first_level_code, "#{grid} is in the room for levels" }
    run.run(program, frames: 7)

    assert_equal 7, run[:n]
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

  # A recording of +kilobytes+ of sound memory: a square wave +period+ samples long, +height+ high.
  # Its levels are ones the chip's blocks hold exactly, and no two recordings here are alike.
  def self.square_recording(kilobytes, period:, height:)
    Array.new(kilobytes * 1024 / 16 * 28) { |at| at % period < period / 2 ? height : -height }
  end

  # The kilobytes and the shape of the recordings of the game below: more together than the sound
  # chip's 512K holds, and under it with any one level's beside :hum, which loops.
  RECORDINGS = {
    hum: { kilobytes: 150, period: 12, height: 0x60 },
    cave: { kilobytes: 60, period: 4, height: 0x70 },
    sea: { kilobytes: 300, period: 6, height: 0x50 },
    water: { kilobytes: 120, period: 8, height: 0x30 },
    sky: { kilobytes: 50, period: 10, height: 0x10 }
  }.freeze

  # Passes 1 to 3 are the cave, 4 to 7 the sea, 8 to 11 the sky, and from 12 the cave again. Each
  # change of level comes while a recording an earlier level started is still sounding. The cave
  # and the sky both play :water; :cave, :sea and :sky are each one level's.
  private def recordings_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      hum, cave, sea, water, sky = RECORDINGS.map do |name, shape|
        sample name, pcm: TestPS1LevelsFromDisc.square_recording(shape[:kilobytes], period: shape[:period], height: shape[:height]),
                     rate: 44_100
      end
      level = 0
      passes = 0
      scene(:cave) do
        cave.play(pitch: :C5) if passes == 1 || passes == 12
        water.play(pitch: :C5) if passes == 2
      end
      scene(:sea) { sea.play(pitch: :C5) if passes == 5 }
      scene(:sky) do
        water.play(pitch: :C5) if passes == 8
        sky.play(pitch: :C5) if passes == 9
      end
      game_loop do
        hum.play(loop: true) if passes == 0
        case level
        when 0 then call :cave
        when 1 then call :sea
        when 2 then call :sky
        end
        passes += 1
        level = 1 if passes == 3
        level = 2 if passes == 7
        level = 0 if passes == 11
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The chip's sound memory as the recordings it plays were encoded.
  private def encoded_recordings
    RECORDINGS.to_h do |name, shape|
      pcm = self.class.square_recording(shape[:kilobytes], period: shape[:period], height: shape[:height])
      [name, PS1::ADPCM.encode(pcm.map { |sample| sample << 8 }, loop: name == :hum)]
    end
  end

  # Whether some recording's voice is set to start where +sound+ lies in sound memory.
  private def voice_reads?(run, sound)
    registers = run.spu_registers
    memory = run.sound_ram
    PS1::Runtime::Recordings::PLACES.times.any? do |place|
      voice = PS1::Runtime::Recordings::FIRST_VOICE + place
      start = registers.fetch(PS1::SPUWrites.register(voice, VBlank::Console::PS1Hardware::SPU_START)) * 8
      memory.byteslice(start, sound.bytesize) == sound
    end
  end

  # The checked run holds which recordings sound, and how loud, to the interpreter after every
  # pass. Which bytes a voice reads is not in that, so each recording sounding is looked for in the
  # chip's own memory, where a voice starts.
  def test_recordings_too_big_for_sound_memory_are_each_read_with_their_level
    program = recordings_game
    sounds = encoded_recordings
    run = PS1::CheckedRun.new
    rom = run.build(program)
    heard = []
    wrong = []
    run.each_vblank do |_frame|
      run.active_samples.each do |name|
        heard << [run[:passes], name]
        wrong << [run[:passes], name] unless voice_reads?(run, sounds.fetch(name))
      end
    end

    run.run(program, frames: 900)

    assert rom.disc, "sound memory cannot hold every recording, so the levels are read from the disc"
    assert_empty wrong.uniq.first(8), "[pass, recording] sounding from something else in sound memory"
    assert_operator run[:passes], :>, 14
    { 2 => :cave, 3 => :water, 6 => :sea, 9 => :water, 10 => :sky, 13 => :cave }.each do |pass, name|
      assert_includes heard, [pass, name]
    end
    # A level's recordings are written over an earlier level's once those have stopped sounding:
    # the sea's over the cave's and :water, and the sky's over the sea's.
    assert_operator (4..7).sum { |pass| run.frames_took(pass) }, :>=, 100, "the sea waited for :water to end"
    assert_operator (8..11).sum { |pass| run.frames_took(pass) }, :>=, 150, "the sky waited for :sea to end"
  end

  def test_looped_recordings_that_do_not_fit_are_refused_by_name
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      engine = sample :engine, pcm: TestPS1LevelsFromDisc.square_recording(300, period: 4, height: 0x70), rate: 44_100
      rain = sample :rain, pcm: TestPS1LevelsFromDisc.square_recording(200, period: 6, height: 0x50), rate: 44_100
      splash = sample :splash, pcm: TestPS1LevelsFromDisc.square_recording(50, period: 8, height: 0x30), rate: 44_100
      level = 0
      scene(:cave) do
        engine.play(loop: true)
        rain.play(loop: true)
      end
      scene(:sea) { splash.play }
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

    error = assert_raises(PS1::SoundMemory::Full) { PS1::CheckedRun.new.build(b.program) }

    assert_match(/508 KB/, error.message)
    assert_match(/looped recordings :engine \(300 KB\) and :rain \(200 KB\)/, error.message)
    refute_match(/:splash/, error.message)
  end

  # Recordings of the kilobytes and shapes in +shapes+, as the chip's sound memory holds them.
  private def encoded(shapes)
    shapes.to_h do |name, shape|
      pcm = self.class.square_recording(shape[:kilobytes], period: shape[:period], height: shape[:height])
      [name, PS1::ADPCM.encode(pcm.map { |sample| sample << 8 }, loop: false)]
    end
  end

  # Plays +program+, and gives the [pass, recording] pairs sounding and those of them whose voice
  # is not reading that recording's bytes.
  private def run_listening(program, sounds, frames:)
    run = PS1::CheckedRun.new
    rom = run.build(program)
    heard = []
    wrong = []
    run.each_vblank do |_frame|
      run.active_samples.each do |name|
        heard << [run[:passes], name]
        wrong << [run[:passes], name] unless voice_reads?(run, sounds.fetch(name))
      end
    end
    run.run(program, frames: frames)
    assert rom.disc
    assert_empty wrong.uniq.first(8), "[pass, recording] sounding from something else in sound memory"
    [run, heard.uniq]
  end

  # :early and :later are played by scenes the game runs before its loop, :sky and :pit by scenes
  # only the loop runs.
  BEFORE_LOOP = {
    early: { kilobytes: 150, period: 4, height: 0x70 },
    later: { kilobytes: 140, period: 6, height: 0x50 },
    sky: { kilobytes: 130, period: 8, height: 0x30 },
    pit: { kilobytes: 130, period: 10, height: 0x10 }
  }.freeze

  private def before_loop_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      early, later, sky, pit = BEFORE_LOOP.map do |name, shape|
        sample name, pcm: TestPS1LevelsFromDisc.square_recording(shape[:kilobytes], period: shape[:period], height: shape[:height]),
                     rate: 44_100
      end
      level = 0
      passes = 0
      scene(:cave) { early.play(pitch: :C5) if passes == 0 }
      scene(:sea) { later.play(pitch: :C5) if passes == 0 }
      scene(:sky) { sky.play if passes == 3 }
      scene(:pit) { pit.play if passes == 9 }
      repeat(2) do
        case level
        when 0 then call :cave
        when 1 then call :sea
        end
        level += 1
      end
      game_loop do
        case level
        when 2 then call :sky
        when 3 then call :pit
        end
        passes += 1
        level = 3 if passes == 8
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # A scene run before the loop runs before any wait has ended, so nothing can wait for what it
  # played to stop: its recordings are not written over, and stay in memory.
  def test_a_recording_played_before_the_game_loop_stays_in_memory
    _, heard = run_listening(before_loop_game, encoded(BEFORE_LOOP), frames: 700)

    assert_includes heard, [2, :early]
    assert_includes heard, [2, :later]
    assert_includes heard, [5, :sky]
  end

  # :one and :two fit in sound memory together, and not in main memory beside the table.
  TWO_LEVELS = {
    one: { kilobytes: 150, period: 4, height: 0x70 },
    two: { kilobytes: 150, period: 6, height: 0x50 }
  }.freeze

  private def short_of_main_memory_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      one, two = TWO_LEVELS.map do |name, shape|
        sample name, pcm: TestPS1LevelsFromDisc.square_recording(shape[:kilobytes], period: shape[:period], height: shape[:height]),
                     rate: 44_100
      end
      words = table :big, Array.new(840_000) { |i| i & 0x7FFF }, width: :half
      level = 0
      passes = 0
      sum = 0
      scene(:cave) { one.play(pitch: :C5) if passes == 1 }
      scene(:sea) { two.play(pitch: :C5) if passes == 5 }
      game_loop do
        case level
        when 0 then call :cave
        when 1 then call :sea
        end
        sum += words[passes]
        passes += 1
        level = 1 if passes == 3
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # Two levels that follow each other take opposite ends of the room for their recordings, so where
  # both fit the second does not wait for the first's to end.
  def test_two_levels_in_a_row_take_opposite_ends_of_sound_memory
    run, heard = run_listening(short_of_main_memory_game, encoded(TWO_LEVELS), frames: 500)

    assert_includes heard, [6, :one], "still sounding"
    assert_includes heard, [6, :two]
    # :one is six seconds long: the read alone takes a fraction of one.
    assert_operator (4..6).sum { |pass| run.frames_took(pass) }, :<, 150, "the sea did not wait for :one"
  end

  # What a game short of room is told of the recordings that stay: played by the game loop, and,
  # only where they could make up what is short, looped.
  def test_a_refusal_names_what_of_the_recordings_would_make_room
    played_by_loop = refused_game do
      one = sample :one, pcm: TestPS1LevelsFromDisc.square_recording(300, period: 4, height: 0x70), rate: 44_100
      two = sample :two, pcm: TestPS1LevelsFromDisc.square_recording(250, period: 6, height: 0x50), rate: 44_100
      level = 0
      scene(:cave) { clear_screen :black }
      scene(:sea) { clear_screen :blue }
      game_loop do
        case level
        when 0 then call :cave
        when 1 then call :sea
        end
        one.play
        two.play
        wait_vblank
      end
    end
    assert_match(/The game loop plays the recordings :one \(300 KB\) and :two \(250 KB\)\./, played_by_loop.message)

    too_big_anyway = refused_game do
      hum = sample :hum, pcm: TestPS1LevelsFromDisc.square_recording(8, period: 4, height: 0x70), rate: 44_100
      words = table :big, Array.new(600_000) { |i| i & 0xFFFF }, width: :word
      level = 0
      sum = 0
      scene(:cave) { hum.play(loop: true) }
      scene(:sea) { clear_screen :blue }
      game_loop do
        case level
        when 0 then call :cave
        when 1 then call :sea
        end
        sum += words[sum & 7]
        wait_vblank
      end
    end
    assert_match(/does not fit/, too_big_anyway.message)
    refute_match(/looped/, too_big_anyway.message)
  end

  # Where the sound is played from is what keeps it in memory, so the refusal names that place.
  def test_a_refusal_names_the_timer_or_shared_routine_that_keeps_a_recording
    refusal = refused_game do
      one = sample :one, pcm: TestPS1LevelsFromDisc.square_recording(300, period: 4, height: 0x70), rate: 44_100
      two = sample :two, pcm: TestPS1LevelsFromDisc.square_recording(250, period: 6, height: 0x50), rate: 44_100
      level = 0
      beat = timer :beat, per_second: 2
      beat.on_tick { one.play }
      func(:splash) { two.play }
      scene(:cave) { call :splash }
      scene(:sea) { call :splash }
      game_loop do
        case level
        when 0 then call :cave
        when 1 then call :sea
        end
        wait_vblank
      end
    end

    assert_match(/A timer plays the recording :one \(300 KB\)\./, refusal.message)
    assert_match(/A routine that every scene calls plays the recording :two \(250 KB\)\./, refusal.message)
    refute_match(/game loop plays/, refusal.message)
  end

  private def refused_game(&game)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval(&game)
    b.finalize_program
    assert_raises(PS1::LoweringError) { PS1::CheckedRun.new.build(b.program) }
  end

  # :long lasts longer than a pass may take, and the sea's recordings are written where it lies,
  # so the read of the sea waits for it to end.
  private def long_sound_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      long = sample :long, pcm: Array.new(32_000 * 11) { |i| i % 16 < 8 ? 90 : -90 }, rate: 32_000
      deep = sample :deep, pcm: TestPS1LevelsFromDisc.square_recording(200, period: 4, height: 0x70), rate: 44_100
      high = sample :high, pcm: TestPS1LevelsFromDisc.square_recording(150, period: 6, height: 0x50), rate: 44_100
      level = 0
      passes = 0
      scene(:cave) { long.play(pitch: :C4) if passes == 1 }
      scene(:sea) do
        deep.play if passes == 6
        high.play if passes == 7
      end
      game_loop do
        case level
        when 0 then call :cave
        when 1 then call :sea
        end
        passes += 1
        level = 1 if passes == 3
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The wait is the sound's own length, so the run does not take it for a stuck pass.
  def test_a_level_read_that_waits_for_a_long_sound_is_not_taken_for_a_stuck_game
    run = PS1::CheckedRun.new
    run.run(long_sound_game, frames: 12)

    assert run.rom.disc
    assert_operator (1..12).map { |pass| run.frames_took(pass) }.max, :>, PS1::CheckedRun::LONGEST_PASS_FRAMES
  end

  # A checked run whose sound memory reads as all nought, as one written over would.
  class WrittenOverSoundMemory < PS1::CheckedRun
    def sound_ram = "\0".b * super.bytesize
  end

  def test_the_check_fails_a_voice_reading_sound_memory_that_holds_something_else
    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      WrittenOverSoundMemory.new.run(recordings_game, frames: 100)
    end
    assert_match(/holds :hum/, error.message)
  end

  # :deep and :high are too big for sound memory together, so each is read with its level, and
  # neither is played. :pip is played by the sea on pass +pip_at+ of the game: its third is the
  # pass that reads the sea.
  private def arrival_game(pip_at, looped_from: nil, beeps: [])
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      hum = sample :hum, pcm: TestPS1LevelsFromDisc.square_recording(6, period: 18, height: 0x40), rate: 44_100
      deep = sample :deep, pcm: TestPS1LevelsFromDisc.square_recording(300, period: 4, height: 0x70), rate: 44_100
      high = sample :high, pcm: TestPS1LevelsFromDisc.square_recording(250, period: 6, height: 0x50), rate: 44_100
      pip = sample :pip, pcm: TestPS1LevelsFromDisc.square_recording(8, period: 8, height: 0x30), rate: 44_100
      level = 0
      passes = 0
      scene(:cave) { deep.play if passes == 100 }
      scene(:sea) do
        pip.play if passes == pip_at
        beeps.each { |hertz| beep hertz if passes == pip_at }
        high.play if passes == 100
      end
      game_loop do
        hum.play(loop: true) if passes == looped_from
        case level
        when 0 then call :cave
        when 1 then call :sea
        end
        passes += 1
        level = 1 if passes == 3
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The console starts a sound asked for after a level's read once the read is done, frames into
  # the pass; the interpreter's run of the pass starts it at the top, so the check has it wait.
  def test_a_sound_played_on_the_pass_that_reads_its_level_agrees
    run = PS1::CheckedRun.new
    run.run(arrival_game(3), frames: 120)

    assert run.rom.disc
    assert_operator run.frames_took(5), :>, 20, "the read takes longer than :pip lasts"
  end

  # A looped sound comes round as the frames go by, so its entries reach the log while the level
  # is read, ahead of the sound the pass asks for after.
  def test_a_sound_after_a_level_read_that_a_looped_sound_came_round_in_agrees
    run = PS1::CheckedRun.new
    run.run(arrival_game(3, looped_from: 1), frames: 120)

    assert run.rom.disc
    assert_operator run.frames_took(5), :>, 20, "the looped sound comes round during the read"
  end

  # In the pass that reads a level the check lets a sound that came round be logged on either
  # side of the sounds the game asked for, and nothing else: those stay in their order.
  def test_the_check_fails_two_sounds_of_that_pass_in_the_other_order
    run = PS1::CheckedRun.new
    run.use_program_for_interpreter(arrival_game(3, looped_from: 1, beeps: [880, 440]))

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run.run(arrival_game(3, looped_from: 1, beeps: [440, 880]), frames: 120)
    end
    assert_match(/of the sound log/, error.message)
  end

  def test_the_check_fails_that_sound_a_pass_late
    run = PS1::CheckedRun.new.use_program_for_interpreter(arrival_game(3, looped_from: 1))

    assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { run.run(arrival_game(4, looped_from: 1), frames: 120) }
  end
end
