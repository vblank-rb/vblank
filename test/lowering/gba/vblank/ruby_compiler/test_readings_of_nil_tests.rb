# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "stringio"
require "tmpdir"

# A game that tests a sprite for nil is read again with the test played, once it has settled with
# the build's own answer. Each reading runs the whole game, so a build takes only a few more than
# it did without, however many sprites the game has, and none where the game has a mistake of its
# author's.
class TestReadingsOfNilTests < Minitest::Test
  runs_on_the_main_ractor! # sets the logger for the whole process

  # The most readings a build takes to play its nil tests (RubyCompiler::HandleTrial::READINGS).
  MOST_MORE = 3

  def setup
    @readings = File.join(Dir.tmpdir, "readings-of-nil-tests-#{Process.pid}-#{object_id}")
    @said = StringIO.new
    @saved_logger = VBlank.logger
    VBlank.logger = VBlank::Logger.new(@said, level: :info)
  end

  def teardown
    VBlank.logger = @saved_logger
    FileUtils.rm_f(@readings)
  end

  # A game of eight sprites, each made by a line of its own. The first two are asked for nil, and
  # where +sprites+ is more, all are, but none where +tested+ is false. The other side of the first
  # +refused+ tests holds a line no build makes. Where +mistaken+, a line draws in a way this screen
  # cannot.
  def game_testing(sprites, refused: 0, tested: true, mistaken: false)
    readings = @readings
    VBlank.game("TESTS", consoles: %i[gba]) do
      File.write(readings, "x", mode: "a") # setup's own variables are put back before each reading
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      s0 = s1 = s2 = s3 = s4 = s5 = s6 = s7 = nil
      func(:make0) { s0 = sprite :dot, at: [0, 4] }
      func(:make1) { s1 = sprite :dot, at: [9, 4] }
      func(:make2) { s2 = sprite :dot, at: [18, 4] }
      func(:make3) { s3 = sprite :dot, at: [27, 4] }
      func(:make4) { s4 = sprite :dot, at: [36, 4] }
      func(:make5) { s5 = sprite :dot, at: [45, 4] }
      func(:make6) { s6 = sprite :dot, at: [54, 4] }
      func(:make7) { s7 = sprite :dot, at: [63, 4] }
      func :look do
        if s0
          s0.x += 1
        else
          seen += refused > 0 ? File.read("none").size : 1
        end
        if s1
          s1.x += 1
        else
          seen += refused > 1 ? File.read("none").size : 1
        end
        seen += 1 if sprites > 2 && s2
        seen += 1 if sprites > 2 && s3
        seen += 1 if sprites > 2 && s4
        seen += 1 if sprites > 2 && s5
        seen += 1 if sprites > 2 && s6
        seen += 1 if sprites > 2 && s7
      end
      game_loop do
        pass += 1
        fill_rect 0, 0, 8, 8, :white if mistaken
        call :look if tested
        call :make0 if pass == 2
        call :make1 if pass == 3
        call :make2 if pass == 4
        call :make3 if pass == 5
        call :make4 if pass == 6
        call :make5 if pass == 7
        call :make6 if pass == 8
        call :make7 if pass == 9
      end
    end
  end

  # How many times +game+ is read in a build from nothing, and the error that ended it, or nil.
  def readings_of(game)
    FileUtils.rm_f(@readings)
    said = StringIO.new
    stopped = begin
      game.build_rom(console: :gba, from_cache: false, out: StringIO.new, err: said)
      nil
    rescue VBlank::BuildError => e
      "#{said.string}\n#{e.message}"
    end
    [File.size(@readings), stopped]
  end

  def test_a_game_none_of_whose_tests_is_refused_takes_two_readings_more
    without, = readings_of(game_testing(8, tested: false))
    with, = readings_of(game_testing(8))

    assert_operator with, :<=, without + 2
  end

  def test_a_refused_test_costs_the_same_few_readings_whatever_the_number_of_sprites
    without, = readings_of(game_testing(8, tested: false))
    [[2, 1], [8, 1], [8, 2]].each do |sprites, refused|
      with, stopped = readings_of(game_testing(sprites, refused: refused))

      assert_nil stopped
      assert_operator with, :<=, without + MOST_MORE, "#{sprites} sprites, #{refused} refused"
    end
  end

  # A game whose `look` compares one sprite with another, as +compared+ says: two setup made that
  # are in no place that starts nil (:named), one of those and one in a place that starts nil
  # (:one_place), or places that start nil, which a `func` each gives a sprite it makes (:made) or
  # one of setup's (:given). It compares none for :none.
  def game_comparing(compared)
    readings = @readings
    VBlank.game("COMPARES", consoles: %i[gba]) do
      File.write(readings, "x", mode: "a")
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      near = sprite :dot, at: [0, 4]
      far = sprite :dot, at: [9, 4]
      me = foe = held = nil
      func(:make_me) { me = sprite :dot, at: [18, 4] }
      func(:make_foe) { foe = sprite :dot, at: [27, 4] }
      func(:take) { held = near }
      func :look do
        seen += 1 if compared == :named && near == far
        seen += 1 if compared == :one_place && far == me
        seen += 1 if compared == :made && me == foe
        seen += 1 if compared == :given && held == near
      end
      game_loop do
        pass += 1
        call :look
        call :make_me if pass == 2
        call :make_foe if pass == 3
        call :take if pass == 4
      end
    end
  end

  # Two sprites are equal while both places hold nil, so one such place settles nothing.
  def test_a_compare_of_sprites_that_no_two_places_hold_nil_for_takes_no_reading_more
    without, = readings_of(game_comparing(:none))
    %i[named one_place].each do |compared|
      with, = readings_of(game_comparing(compared))

      assert_equal without, with, compared.to_s
    end
  end

  def test_a_compare_of_places_that_start_nil_takes_the_few_readings_of_a_nil_test
    without, = readings_of(game_comparing(:none))
    %i[made given].each do |compared|
      with, stopped = readings_of(game_comparing(compared))

      assert_nil stopped
      assert_operator with, :<=, without + MOST_MORE, compared.to_s
    end
  end

  # A game whose `look` tests a place that is given a sprite another `func` made (:given), one of
  # two such in turn (:chosen), or no place (:none). It holds one of several sprites or nil.
  def game_handing_on(tested)
    readings = @readings
    VBlank.game("HANDS", consoles: %i[gba]) do
      File.write(readings, "x", mode: "a")
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      me = you = held = nil
      func(:make_me) { me = sprite :dot, at: [18, 4] }
      func(:make_you) { you = sprite :dot, at: [27, 4] }
      func(:take_me) { held = me }
      func(:take_you) { held = you }
      func :look do
        seen += held ? held.x : 1 if tested == :chosen
        seen += 1 if tested == :given && held.nil?
      end
      game_loop do
        pass += 1
        call :look
        call :make_me if pass == 2
        call :make_you if pass == 3
        call :take_me if pass == 4
        call :take_you if pass == 5
      end
    end
  end

  def test_a_place_given_what_other_bodies_made_takes_the_few_readings_of_a_nil_test
    without, = readings_of(game_handing_on(:none))
    %i[given chosen].each do |tested|
      with, stopped = readings_of(game_handing_on(tested))

      assert_nil stopped
      assert_operator with, :<=, without + MOST_MORE, tested.to_s
      refute_match(/handle tests/, @said.string)
    end
  end

  # A game of six places, each given a sprite another `func` made. Where +tested+, one line asks for
  # them all, with a call no build makes on its other side, so they are given up one at a time.
  def game_of_refused_places(tested)
    readings = @readings
    VBlank.game("REFUSED", consoles: %i[gba]) do
      File.write(readings, "x", mode: "a")
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      me = h0 = h1 = h2 = h3 = h4 = h5 = nil
      func(:make) { me = sprite :dot, at: [18, 4] }
      func(:take) { h0 = h1 = h2 = h3 = h4 = h5 = me }
      func :look do
        next unless tested

        seen += h0 && h1 && h2 && h3 && h4 && h5 ? 1 : File.read("none").size
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 2
        call :take if pass == 4
      end
    end
  end

  # Leaving out the places takes the few readings, and the tests of the lines the same few after.
  def test_refused_places_cost_twice_the_few_readings_however_many_there_are
    without, = readings_of(game_of_refused_places(false))
    with, stopped = readings_of(game_of_refused_places(true))

    assert_nil stopped
    assert_operator with, :<=, without + (2 * MOST_MORE)
  end

  # A game whose `look` tests, where +tested+, a place that two bodies each give one of setup's.
  def game_of_two_givers(tested)
    readings = @readings
    VBlank.game("GIVERS", consoles: %i[gba]) do
      File.write(readings, "x", mode: "a")
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      near = sprite :dot, at: [0, 4]
      far = sprite :dot, at: [9, 4]
      held = nil
      func(:take_near) { held = near }
      func(:take_far) { held = far }
      func(:look) { seen += held ? held.x : 1 if tested }
      game_loop do
        pass += 1
        call :look
        call :take_near if pass == 2
        call :take_far if pass == 4
      end
    end
  end

  # The reading that finds the place holds one of several finds that it can hold nil too.
  def test_a_place_two_bodies_give_a_sprite_of_setups_takes_no_reading_more
    without, = readings_of(game_of_two_givers(false))
    with, = readings_of(game_of_two_givers(true))

    assert_equal without, with
  end

  # The mistake is told as it is, before any test of a sprite is played.
  def test_a_mistake_of_the_authors_is_told_with_no_reading_more
    without, = readings_of(game_testing(8, tested: false, mistaken: true))
    with, told = readings_of(game_testing(8, refused: 1, mistaken: true))

    assert_match(/1 problem about this game:\s+`fill_rect` cannot draw on a tiled screen/, told)
    assert_equal without, with
    refute_match(/nil test/, @said.string)
  end

  # A read past an Array's end stops the game until a last reading tries to give nil there. The nil
  # tests are played before that, on the game that stops.
  def test_a_nil_test_is_played_in_a_game_that_also_reads_past_the_end_of_an_array
    game = VBlank.game("TESTS", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      items = [1, 2, 3]
      pass = missing = total = 0
      me = nil
      func(:make) { me = sprite :dot, at: [0, 4] }
      func :look do
        if me
          me.x += 1
        else
          missing += 1
        end
      end
      game_loop do
        pass += 1
        call :look
        items[0] = pass & 3
        last = items[pass & 7]
        (0..last).each { |n| total += n } if (pass & 7) < 3
        call :make if pass == 2
        draw_number missing + total, 10, 10, :white
      end
    end
    played = VBlank::IR::Backends::Reference.new
    played.run(game.program, frames: 2)

    assert_equal 2, played[:missing]
  end

  def test_the_log_names_what_a_refused_test_met
    readings_of(game_testing(2, refused: 1))

    assert_match(/handle tests.*refused.*File/, @said.string)
  end
end
