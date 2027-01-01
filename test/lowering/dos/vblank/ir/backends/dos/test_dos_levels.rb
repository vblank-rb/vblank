# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "dos_moved_build"
require "dos_slow_calls"

# A DOS game whose levels' maps are more than the 64K a place of 16 bits reaches
# (DOS::Lowering::Levels). Each level's maps and tiles are kept in the file and
# read over the last level's as its scene starts, as the console's games read a level as it
# began. Held to the interpreter on every pass, with DOS made slow so that a read takes many
# frames and a song must play on through it.
class TestDOSLevels < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # A checked run whose DOS waits three frames at each call.
  class SlowRun < DOS::CheckedRun
    include DOSSlowCalls::Run
  end

  THREE_FRAMES = 24

  # A map of 105 cells by 105 is 22,050 bytes, and its cells as declared are kept beside it, so
  # two are more than one segment and either alone is not.
  SIDE = 105

  # A note on the chip's first channel, given its loudness, a new pitch and its key again each 35
  # ticks of 700 a second: three or four frames apart at the screen's 70 a second.
  STEADY = [*[[0x20, 0x21], [0x23, 0x21], [0x40, 0x10], [0x60, 0xf0], [0x63, 0xf0],
              [0x80, 0x0f], [0x83, 0x0f]].map { |register, value| [register, value, 0] },
            *Array.new(120) { |n| [[0x43, 0x00, 0], [0xa0, 0x20 + (n % 64), 0], [0xb0, 0x31, 35]] }.flatten(1)].freeze

  BRICK = ("####.###\n" * 3 + "........\n" + "#.######\n" * 3 + "........\n").freeze
  WAVES = ("..##....\n.#..#...\n#....#..\n......##\n" * 2).freeze
  LEAF = ("...##...\n..####..\n.######.\n########\n" * 2).freeze

  def self.map_of(ground, other, by, side: SIDE)
    Array.new(side) { |r| Array.new(side) { |c| (((r * by) + (c * c)) % 7).zero? ? other : ground }.join }
  end

  CAVE_MAP = map_of("b", "l", 3)
  SEA_MAP = map_of("w", "l", 5)
  # Alone past one segment: its cells and its map as declared are 72,200 bytes.
  HUGE_MAP = map_of("b", "l", 3, side: 190)

  # Passes 1 to 9 are the cave, 10 to 17 the sea, and 18 on the cave again, read a second time.
  # The cave's cells are written while it is up, and from the game's own lines while it is down,
  # which changes nothing. Its changes are held for the frame's end, and one is asked for on the
  # pass that leaves it, so it is still waiting as the sea is read.
  # +song+ plays one of the console's songs, over and over, beside the rest.
  private def levels_game(song: false)
    VBlank.game("DOSLEVELS", consoles: %i[dos], variants: { dos: :none }) do
      screen :tiled, backdrop: :black
      image(:brick, "#" => :red, "." => :yellow) { BRICK }
      image(:waves, "#" => :white, "." => :blue) { WAVES }
      image(:leaf, "#" => :green, "." => :transparent) { LEAF }
      tiles :land, "b" => :brick, "l" => :leaf
      tiles :water, "w" => :waves, "l" => :leaf
      tiles :marks, "l" => :leaf
      background :marks, tiles: :marks, map: ["l l l", " l l "]
      tune = chip_song :tune, chip: :adlib, writes: STEADY, ticks_per_second: 700
      drone = sample :drone, pcm: ([90] * 8 + [-90] * 8) * 100, rate: 8000
      click = sample :click, pcm: ([60] * 4 + [-60] * 4) * 50, rate: 11_025
      if song
        song(:held) do
          tempo 40
          voice(:lead) { note :C4, :whole }
        end
      end
      pass = 0
      mode = 0
      cave = nil
      scene :cave do
        cave = background :cave, tiles: :land, map: CAVE_MAP, held: true
        cave.scroll_to pass * 23, pass * 19
        cave.set_tile pass * 5, 4, "l" if pass == 3
      end
      scene :sea do
        sea = background :sea, tiles: :water, map: SEA_MAP
        sea.scroll_to pass * 27, pass * 17
        sea.set_tile 60, 40, "l" if pass == 12
      end
      game_loop do
        pass += 1
        if song
          play_song :held if pass == 2
        else
          tune.play if pass == 2
          drone.play(loop: true) if pass == 2
        end
        click.play if pass == 10 || pass == 18
        cave.set_tile 50, 30, "l" if pass == 10
        cave.set_tile 60, 35, "l" if pass == 14
        mode = 1 if pass == 10
        mode = 0 if pass == 18
        case mode
        when 0 then call :cave
        when 1 then call :sea
        end
      end
    end.program(console: :dos)
  end

  def test_levels_whose_maps_do_not_fit_together_are_each_read_as_they_start
    program = levels_game
    run = slow_run(program)

    assert_equal %i[_scene_cave _scene_sea], build_of(program).built.levels

    run.run(program, frames: 260)

    assert_operator run[:pass], :>=, 22, "the run did not come back to the cave"
    # The run counts the setting up as a pass of its own, so the three reads are in the passes it
    # counts as 2, 11 and 19, and no other pass takes more than a frame.
    long = (1..run[:pass]).select { |pass| run.frames_took(pass) > 1 }
    assert_equal [2, 11, 19], long, "a level is read as its scene starts, and only then"
    notes = run.opl_writes.filter_map { |frame, register, _| frame if register == 0xa0 }
    apart = notes.each_cons(2).map { |before, after| after - before }
    assert_operator notes.size, :>, 40, "the song did not go on"
    assert_includes 2..5, apart.min, "writes that came due during a read were made in a bunch: #{apart.inspect}"
    assert_includes 2..5, apart.max, "the song stopped during a read: #{apart.inspect}"
  end
  # The file is cut short once the first level is in, as a bad disk would leave the next. What is
  # sounding by then stops with the game: a recording that loops and a log of the chip's writes,
  # or a song the timer plays.
  def test_a_level_that_cannot_be_read_stops_the_game_and_its_sound_in_words
    [levels_game, levels_game(song: true)].each do |program|
      probe_of(build_of(program)) do |probe|
        probe.step(8)
        assert_operator loudest(probe), :>, 0, "the sound is on before the level fails"
        File.truncate(probe.program_file, 4096)
        probe.step(60)
        shown = probe.text_screen

        assert_includes shown, "could not read a level from its own file"
        assert_match(/GAME\.EXE/i, shown)
        probe.step(60)
        assert_equal 0, loudest(probe), "the card and the chip are silent"
      end
    end
  end

  # A copy that lost its end reads every level from the wrong place, so the start says so.
  def test_a_file_copied_short_is_told_before_the_game_starts
    exe = build_of(levels_game)
    [2, 500, 9000].each do |short|
      probe_of(exe, short_by: short) do |probe|
        probe.step(60)

        assert_includes probe.text_screen, "could not read all of its own file", "cut short by #{short}"
      end
    end
  end

  private def probe_of(exe, short_by: 0)
    Dir.mktmpdir("dos-levels-cut") do |dir|
      path = File.join(dir, "GAME.EXE")
      exe.write(path)
      File.truncate(path, File.size(path) - short_by)
      probe = VBlank::Diagnostics::DOSProbe.new(path)
      begin
        yield probe
      ensure
        probe.close
      end
    end
  end

  # The loudest sample of the last step.
  private def loudest(probe) = probe.audio_by_frame.flat_map { |frame| frame.unpack("s<*") }.map(&:abs).max.to_i

  private def game_of_a_level_too_big_by_itself
    VBlank.game("DOSHUGE", consoles: %i[dos], variants: { dos: :none }) do
      screen :tiled, backdrop: :black
      image(:brick, "#" => :red, "." => :yellow) { BRICK }
      image(:leaf, "#" => :green, "." => :transparent) { LEAF }
      tiles :land, "b" => :brick, "l" => :leaf
      mode = 0
      scene :huge do
        background :huge, tiles: :land, map: HUGE_MAP, held: true
      end
      scene :small do
        background :small, tiles: :land, map: ["bl", "lb"]
      end
      game_loop do
        case mode
        when 0 then call :huge
        when 1 then call :small
        end
      end
    end.program(console: :dos)
  end

  def test_a_level_too_big_by_itself_is_refused_saying_what_the_figure_counts
    error = assert_raises(DOS::LoweringError) { DOS.new.build(game_of_a_level_too_big_by_itself) }

    assert_match(/maps, backgrounds and music are \d+ bytes/, error.message)
    assert_includes error.message, "what all the scenes share and the biggest scene's own"
  end

  private def build_of(program) = DOS.new.build(program)

  private def slow_run(_program) = SlowRun.new(halts: THREE_FRAMES)
end

# The same with the code above 1 MB too, as a game of many levels has it, where a level is read by
# the copy of the code up there.
class TestDOSLevelsMoved < TestDOSLevels
  include DOSMovedBuild

  # A slow-DOS checked run of a moved build.
  class SlowMovedRun < SlowRun
    include DOSMovedBuild::MovedCartridge
  end

  # This game has little code past the low part, so the limit is put only just under what it
  # takes built plain.
  UNDER_SMALL_PLAIN_BYTES = 512

  private def build_of(program) = moved_build(program, limit: limit_for(program, under: UNDER_SMALL_PLAIN_BYTES))

  private def slow_run(program)
    SlowMovedRun.new(conventional_bytes: limit_for(program, under: UNDER_SMALL_PLAIN_BYTES), halts: THREE_FRAMES)
  end
end
