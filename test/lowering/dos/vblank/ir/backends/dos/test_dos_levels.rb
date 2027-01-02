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
      pass = 0
      mode = 0
      scene :huge do
        huge = background :huge, tiles: :land, map: { one: HUGE_MAP, two: HUGE_MAP.reverse }, held: true
        huge.scroll_to pass * 97, pass * 101
        huge.set_tile 90, 90, "l" if pass == 6
        huge.show_map :two if pass == 5
      end
      scene :small do
        background :small, tiles: :land, map: ["bl", "lb"]
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 8
        mode = 0 if pass == 11
        case mode
        when 0 then call :huge
        when 1 then call :small
        end
      end
    end.program(console: :dos)
  end

  # A level past one segment by itself has its cells read with its tiles, through 32 bits.
  def test_a_level_too_big_by_itself_is_read_and_played
    program = game_of_a_level_too_big_by_itself
    run = slow_run(program)

    assert_equal %i[_scene_huge _scene_small], build_of(program).built.levels

    run.run(program, frames: 120)

    assert_operator run[:pass], :>=, 14, "the run did not come back to the big level"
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

# A game past what a 4 MB PC has above 1 MB keeps each scene's code in its file too, and reads it
# to one place as the scene is called, as the console's games loaded a level's code as an overlay.
# The size that counts as too much is given small, so a small game is built that way.
class TestDOSCodeByLevel < Minitest::Test
  include DOSMovedBuild

  DOS = VBlank::IR::Backends::DOS

  # A slow-DOS checked run of a build that keeps each scene's code in the file.
  class SplitRun < DOS::CheckedRun
    include DOSSlowCalls::Run
    include DOSMovedBuild::MovedCartridge

    def initialize(small_pc_bytes:, **options)
      super(**options)
      @small_pc_bytes = small_pc_bytes
    end

    private def cartridge_builder
      ReadsAnyway.new(conventional_bytes: @conventional_bytes, small_pc_bytes: @small_pc_bytes, kept_scene_bytes: 0)
    end
  end

  # Reads every scene's code by scene however little that saves, for a game too small for it to
  # help.
  class ReadsAnyway < DOS
    private def code_kept_whole?(**) = false
  end

  # More bytes than the padded pause's code takes, and fewer than the padded cave's or sea's.
  PAUSE_AND_NO_MORE = 1000

  # How many frames one read of a scene's code takes on the slow drive here.
  READ_FRAMES = 6

  # Two scenes picked by two lines run in one pass, so a pass reads each one's code. Their
  # sprites' placing stays in the game's loop: in a routine of each scene's own it would read them
  # both a second time, and take twice as long again.
  def test_two_scenes_picked_in_one_pass_are_read_once_each
    program = VBlank.game("DOSTWO", consoles: %i[dos], variants: { dos: :none }) do
      screen :tiled, backdrop: :black
      image(:leaf, "#" => :green, "." => :transparent) { TestDOSLevels::LEAF }
      near = 0
      far = 0
      pass = 0
      scene :cave do
        bat = sprite :leaf, at: [10, 10]
        bat.x += 1
      end
      scene :sea do
        fish = sprite :leaf, at: [40, 40]
        fish.y += 1
      end
      game_loop do
        pass += 1
        case near
        when 0 then call :cave
        end
        case far
        when 0 then call :sea
        end
        # Never reached, but without a line that changes them the two numbers are fixed ones,
        # which only one line may pick by.
        near = 1 if pass == 1000
        far = 1 if pass == 1000
      end
    end.program(console: :dos)
    run = SplitRun.new(conventional_bytes: code_limit(program), small_pc_bytes: 1, halts: TestDOSLevels::THREE_FRAMES)
    run.run(program, frames: 120)

    assert_operator (1..run[:pass]).map { |pass| run.frames_took(pass) }.max, :<, 3 * READ_FRAMES
  end

  # Passes 1 to 4 are the cave, 5 and 6 the pause, 7 to 9 the cave, 10 to 13 the sea, 14 and 15
  # the pause, 16 to 18 the sea and 19 on the cave. The cave and the sea share a routine, the
  # sea alone calls two more, and it waits part way through a pass. The pause has no background,
  # so nothing but its code is read for it. +pause_lines+ and +lines+ are how many more sums the
  # pause, and each of the other two, work out, which is code and nothing else.
  private def code_game(pause_lines: 0, lines: 0)
    VBlank.game("DOSCODE", consoles: %i[dos], variants: { dos: :none }) do
      screen :tiled, backdrop: :black
      image(:brick, "#" => :red, "." => :yellow) { TestDOSLevels::BRICK }
      image(:waves, "#" => :white, "." => :blue) { TestDOSLevels::WAVES }
      image(:leaf, "#" => :green, "." => :transparent) { TestDOSLevels::LEAF }
      tiles :land, "b" => :brick, "l" => :leaf
      tiles :water, "w" => :waves, "l" => :leaf
      pass = 0
      mode = 0
      shared = 0
      cave_sum = 0
      sea_sum = 0
      paused = 0
      func(:count_up) { shared += pass }
      func(:deeper) { sea_sum += shared * 3 }
      func :deep do
        sea_sum += 7
        call :deeper
      end
      scene :cave do
        cave = background :cave, tiles: :land, map: TestDOSLevels::CAVE_MAP
        cave.scroll_to pass * 23, pass * 19
        cave.set_tile pass * 5, 4, "l" if pass == 3
        call :count_up
        cave_sum += pass * 5
        lines.times { |k| cave_sum += pass * k }
      end
      scene :sea do
        sea = background :sea, tiles: :water, map: TestDOSLevels::SEA_MAP
        sea.scroll_to pass * 27, pass * 17
        sea.set_tile 60, 40, "l" if pass == 12
        call :count_up
        call :deep
        wait_vblank if pass == 12
        sea_sum += 1
        lines.times { |k| sea_sum += pass * k }
      end
      scene :pause do
        paused += pass
        pause_lines.times { |k| paused += pass * k }
      end
      game_loop do
        pass += 1
        mode = 2 if pass == 5
        mode = 0 if pass == 7
        mode = 1 if pass == 10
        mode = 2 if pass == 14
        mode = 1 if pass == 16
        mode = 0 if pass == 19
        case mode
        when 0 then call :cave
        when 1 then call :sea
        when 2 then call :pause
        end
      end
    end.program(console: :dos)
  end

  def test_each_scenes_code_is_read_as_it_is_called_where_the_game_is_past_a_small_pc
    program = code_game
    run = split_run(program)
    built = ReadsAnyway.new(conventional_bytes: code_limit(program), small_pc_bytes: 1, kept_scene_bytes: 0).build(program)

    assert_equal %i[_scene_cave _scene_pause _scene_sea], built.built.code_levels.sort

    run.run(program, frames: 150)

    assert_operator run[:pass], :>=, 22, "the run did not come back to the cave"
    # The run counts the setting up as a pass of its own, and the sea's wait in pass 12 as one
    # more. The pauses, and the cave after the first, read nothing but code.
    long = (1..run[:pass]).select { |pass| run.frames_took(pass) > 1 }
    assert_empty [2, 6, 8, 11, 16, 18, 21] - long, "a scene's code was not read as it was called"
    assert_empty long & [3, 4, 5, 7, 9, 10, 12, 17, 19, 20], "a scene's code was read again while it stayed"
  end

  def test_a_small_scenes_code_stays_in_memory_with_no_room_to_spare
    program = code_game(pause_lines: 30, lines: 60)
    limit = whole_build(program).built.extended_bytes - 1
    all_read = split_build(program, small_pc_bytes: limit, kept_scene_bytes: 0).built.extended_bytes

    built = split_build(program, small_pc_bytes: all_read, kept_scene_bytes: PAUSE_AND_NO_MORE)

    assert_equal %i[_scene_cave _scene_sea], built.built.code_levels.sort
  end

  def test_a_game_still_past_a_small_pc_with_every_scene_read_is_kept_whole
    program = code_game(pause_lines: 30, lines: 60)

    built = split_build(program, small_pc_bytes: 1, kept_scene_bytes: 0)

    assert_empty built.built.code_levels
    assert_equal whole_build(program).bytes, built.bytes
  end

  def test_a_game_that_reading_by_scene_would_not_make_smaller_is_kept_whole
    program = code_game
    small = whole_build(program).built.extended_bytes - 1

    built = split_build(program, small_pc_bytes: small, kept_scene_bytes: VBlank::IR::Backends::LevelScenes::MOST_KEPT_SCENE_BYTES)

    assert_empty built.built.code_levels
    assert_equal whole_build(program).bytes, built.bytes
  end

  # Every scene's routine runs from one place, so the time counted there is no one routine's.
  def test_a_profile_of_a_game_read_by_scene_is_refused
    program = code_game
    rom = ReadsAnyway.new(conventional_bytes: code_limit(program), small_pc_bytes: 1, kept_scene_bytes: 0).build(program)

    error = assert_raises(VBlank::ProfileError) { VBlank::Diagnostics::DOSProfiler.run(rom) }

    assert_includes error.message, "`slices:`"
  end

  private def code_limit(program) = limit_for(program, under: TestDOSLevelsMoved::UNDER_SMALL_PLAIN_BYTES)

  private def whole_build(program) = DOS.new(conventional_bytes: code_limit(program)).build(program)

  private def split_build(program, small_pc_bytes:, kept_scene_bytes:)
    DOS.new(conventional_bytes: code_limit(program), small_pc_bytes: small_pc_bytes,
            kept_scene_bytes: kept_scene_bytes).build(program)
  end

  private def split_run(program)
    SplitRun.new(conventional_bytes: code_limit(program), small_pc_bytes: 1, halts: TestDOSLevels::THREE_FRAMES)
  end
end

# The promise of reading a game a level at a time: what it keeps above 1 MB stays nearly the same
# however many levels it has, each with pictures, sprites and code of its own.
class TestDOSLevelGrowth < Minitest::Test
  include DOSMovedBuild

  DOS = VBlank::IR::Backends::DOS

  # What a level here may still add to what stays: the start values of its sprites, the tables
  # that name their pictures and the game's own lines that pick it. The placing of its sprites
  # or a picture of its own is past this where either stays.
  MOST_BYTES_A_LEVEL = 1536

  # A picture of a level's own: a square of +side+ pixels whose dots are where no other level's
  # are.
  def self.portrait(level, side)
    Array.new(side) { |y| Array.new(side) { |x| (x + (y * (level + 2))) % 5 < 2 ? "#" : "." }.join }.join("\n")
  end

  # A game of +count+ levels, a few passes each, with sprites of a level's own picture, which it
  # compares with one of a picture it shares with its neighbour. The first hands over to the second
  # part way through a pass of its own, which still places the first's sprites. With +waits+, the
  # third waits part way through its first pass, which still shows the second's.
  private def many_levels(count, waits: false)
    VBlank.game("DOSGROW", consoles: %i[dos], variants: { dos: :none }) do
      screen :tiled, backdrop: :black
      image(:brick, "#" => :red, "." => :yellow) { TestDOSLevels::BRICK }
      count.times { |k| image(:"hero#{k}", "#" => :green, "." => :transparent) { TestDOSLevelGrowth.portrait(k, 48) } }
      (count / 2.0).ceil.times do |k|
        image(:"friend#{k}", "#" => :white, "." => :transparent) { TestDOSLevelGrowth.portrait(k + 3, 24) }
      end
      tiles :land, "b" => :brick
      mode = :level0
      pass = 0
      total = 0
      hits = 0
      count.times do |k|
        # The second loads first, so the pass that takes it over places its sprites without
        # running it.
        scene :"level#{k}", loads_first: k == 1 do
          background :"ground#{k}", tiles: :land, map: ["bb", "bb"]
          12.times do |n|
            hero = sprite :"hero#{k}", at: [n * 17, (k * 13) + n]
            hero.x += pass
          end
          friend = sprite :"friend#{k / 2}", at: [10, 100]
          friend.x += pass
          probe = sprite :"hero#{k}", at: [12, 60]
          hits += 1 if probe.overlaps?(friend)
          wait_vblank if waits && k == 2 && pass == 10
          total += pass * (k + 1)
          mode = :level1 if k == 0 && pass == 4
        end
      end
      game_loop do
        pass += 1
        count.times { |k| mode = :"level#{k}" if k > 1 && pass / 5 == k }
        call mode
      end
    end.program(console: :dos)
  end

  def test_what_stays_above_1_mb_does_not_grow_with_the_levels
    three, six = [3, 6].map { |count| built_past_a_small_pc(many_levels(count)) }

    assert_equal 6, six.built.code_levels.size
    assert_operator six.built.extended_bytes - three.built.extended_bytes, :<, 3 * MOST_BYTES_A_LEVEL

    program = many_levels(6)
    run = TestDOSCodeByLevel::SplitRun.new(conventional_bytes: code_moved_limit(program), small_pc_bytes: 1,
                                           halts: TestDOSLevels::THREE_FRAMES)
    run.run(program, frames: 250)
    assert_operator run[:pass], :>=, 30, "the run did not reach the last level"
  end

  # A wait part way through a pass can come before the pass places the sprites of the level it
  # has just taken over, and shows those of the level before: their pictures must still be there.
  def test_a_game_that_waits_part_way_through_a_pass_shows_the_last_levels_sprites
    program = many_levels(3, waits: true)
    run = TestDOSCodeByLevel::SplitRun.new(conventional_bytes: code_moved_limit(program), small_pc_bytes: 1,
                                           halts: TestDOSLevels::THREE_FRAMES)
    run.run(program, frames: 120)

    assert_operator run[:pass], :>=, 12, "the run did not reach the level that waits"
  end

  private def built_past_a_small_pc(program)
    TestDOSCodeByLevel::ReadsAnyway.new(conventional_bytes: code_moved_limit(program), small_pc_bytes: 1,
                                        kept_scene_bytes: 0).build(program)
  end

  # A limit below the first megabyte that moves the code above it too: just under what the game
  # takes with its art moved.
  private def code_moved_limit(program)
    art_moved = DOS.new(conventional_bytes: limit_for(program)).build(program)
    loaded_bytes(art_moved) + (art_moved.bytes.unpack1("@10v") * 16) - 2048
  end
end
