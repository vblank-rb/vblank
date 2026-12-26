# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "dsl_verbs"

# The games these cases play, for this file and test_names_picked_on_the_advance.rb.
module PickedNameGames
  # The passes each pair of games is run for: some that end where the first name is picked and
  # some where the second is, early and late in what an effect of some frames does.
  PASS_COUNTS = [3, 5, 13, 15].freeze

  # The cases of test_names_picked_on_the_advance.rb, each title starting with its verb.
  ADVANCE_TITLES = ["fade, under", "draw_place", "change_picture, to", "screen_spot"].freeze

  # What a player sees, with the console's fades and tints.
  private def pictures_of(game)
    program = built_program(:compiled, &game)
    PASS_COUNTS.map do |passes|
      player = game_player
      player.run(program, frames: passes)
      player.screen.shown
    end
  end

  # The game +game+ makes of a pick plays as the one it makes with each name written out, and the
  # case can tell the two names apart: it does not pass where a verb takes the first one alone.
  private def assert_picks_as_written(one, two, &game)
    written = pictures_of(game.call(one, two, false))

    refute_equal pictures_of(game.call(one, one, false)), written, "this case cannot tell the two names apart"
    assert_equal written, pictures_of(game.call(one, two, true))
  end

  private def showing(line, one, two, picked:)
    proc do
      screen :tiled
      layers :world, :ui
      colors :hurt, %i[transparent red]
      colors :cold, %i[transparent blue]
      colors :lime, %i[transparent green]
      image(:warm_ship, "#" => :red, colors: :hurt) { "########\n" * 8 }
      image(:cold_ship, "#" => :blue, colors: :cold) { "########\n" * 8 }
      layer(:world) { sprite :warm, image: :warm_ship, at: [16, 16], draw_with: :hurt }
      layer(:ui) { sprite :cool, image: :cold_ship, at: [40, 16], draw_with: :cold }
      n = 0
      game_loop do
        n += 1
        up = n % 4 < 2
        if picked
          instance_exec(up ? one : two, &line)
        elsif up
          instance_exec(one, &line)
        else
          instance_exec(two, &line)
        end
      end
    end
  end
end

# A name the game picks while it runs (`flash_screen(up ? :red : :white)`, or `key` after it was
# set to :a or :b) and hands to a verb. The verb does what it does in the same game with an `if`
# that writes each name out, which is the answer key of every case here.
class TestNamesPickedWhileTheGameRuns < Minitest::Test
  include RubyAnswers
  include PickedNameGames
  include DslVerbs

  # Each verb that takes a name, with two names it takes and a line that gives it one. The line is
  # walked with a pick of the two, and with each written out. In a method: a block held in a
  # constant is shared between Ractors, and game code cannot be.
  private def picture_case(title) = picture_cases.fetch(title)

  private def picture_cases = {
    "draw_text, color" => [:red, :white, proc { |name| draw_text "HI", 8, 8, name }],
    "draw_text, font" => [:default, :tiny, proc { |name| draw_text "12", 8, 20, :white, font: name }],
    "draw_number" => [:red, :white, proc { |name| draw_number 12, 8, 8, name }],
    "clear_screen" => [:red, :blue, proc { |name| clear_screen name }],
    "fill_rect" => [:red, :white, proc { |name| fill_rect 40, 8, 4, 4, name }],
    "draw_rect_at" => [:red, :white, proc { |name| draw_rect_at 50, 8, 4, 4, name }],
    "pixel" => [:red, :white, proc { |name| pixel 60, 8, name }],
    "blit" => [:dot, :bar, proc { |name| blit name, 70, 8 }],
    "text_width" => [:default, :tiny, proc { |name| draw_rect_at 8, 40, text_width("12345", font: name), 4, :white }],
    "text_height" => [:default, :tiny, proc { |name| draw_rect_at 8, 50, 4, text_height(font: name), :white }],
    "fade" => [:white, :black, proc { |name| fade name, 50 }],
    "tint" => [:red, :blue, proc { |name| tint name, 50 }],
    "fade_out" => [:red, :black, proc { |name| fade_out name, frames: 4 }],
    # It brings the screen back from a fade, so one is made before each of the two it is given.
    "fade_in" => [:red, :black, proc { |name, n|
      fade_out :white, frames: 1 if n == 1 || n == 11
      fade_in name, frames: 30 if n == 2 || n == 12
    }],
    "flash_screen" => [:red, :white, proc { |name| flash_screen name, frames: 6 }],
    "color" => [:red, :white, proc { |name| draw_rect_at 90, 8, 4, 4, color(name) }],
    "call" => [:red_box, :white_box, proc { |name| call name }],
    "draw_column_at" => [:dot, :bar, proc { |name| draw_column_at name, slice: 0, x: 120, top: 8, height: 12 }],
    "draw_rect_at, a number by its name" => [:low, :high, proc { |name| draw_rect_at name, 60, 4, 4, :white }]
  }

  PICTURE_TITLES = ["draw_text, color", "draw_text, font", "draw_number", "clear_screen", "fill_rect",
                    "draw_rect_at", "pixel", "blit", "text_width", "text_height", "fade", "tint", "fade_out", "fade_in",
                    "flash_screen", "color", "call", "draw_column_at", "draw_rect_at, a number by its name"].freeze

  private def painting(line, one, two, picked:)
    proc do
      screen :bitmap
      image(:dot, "#" => :red) { "##\n##\n" }
      image(:bar, "#" => :white) { "####\n####\n" }
      func(:red_box) { draw_rect_at 100, 8, 4, 4, :red }
      func(:white_box) { draw_rect_at 100, 8, 4, 4, :white }
      low = 100
      high = 140
      n = 0
      game_loop do
        n += 1
        up = n % 4 < 2
        clear_screen :black
        draw_rect_at 0, 0, 240, 4, :green
        if picked
          instance_exec(up ? one : two, n, &line)
        elsif up
          instance_exec(one, n, &line)
        else
          instance_exec(two, n, &line)
        end
      end
    end
  end

  # The same, for the verbs that need a tiled screen: lists of colors and layers.
  private def tiled_cases = {
    "recolor, list" => [:hurt, :cold, proc { |name|
      recolor :hurt, :own
      recolor :cold, :own
      recolor name, :lime
    }],
    "recolor, colors" => [:cold, :own, proc { |name| recolor :hurt, name }],
    "colors_name_of" => [:warm_ship, :cold_ship, proc { |name| recolor :hurt, colors_name_of(name) }]
  }

  TILED_TITLES = ["recolor, list", "recolor, colors", "colors_name_of"].freeze

  def test_every_tiled_case_has_a_title = assert_equal(TILED_TITLES, tiled_cases.keys)

  TILED_TITLES.each do |title|
    define_method(:"test_#{title.tr(" ,", '_')}_given_a_name_picked_while_the_game_runs") do
      one, two, line = tiled_cases.fetch(title)

      assert_picks_as_written(one, two) { |first, second, picked| showing(line, first, second, picked: picked) }
    end
  end

  Sign = Struct.new(:face)

  # A font kept in a thing of an Array, where the build cannot say which names it holds. The game
  # names a state that is no font too, which the line is never given.
  def test_a_name_kept_in_a_thing_of_an_array_given_to_a_verb
    reading = lambda do |picked|
      proc do
        screen :bitmap
        signs = [Sign.new(:default)]
        mode = :title
        n = 0
        game_loop do
          mode = :play if n > 3
          n += 1
          signs.each { |sign| sign.face = :tiny if n > 14 }
          signs.each do |sign|
            if picked
              draw_text "12", 8, 8, :white, font: sign.face
            elsif sign.face == :tiny
              draw_text "12", 8, 8, :white, font: :tiny
            else
              draw_text "12", 8, 8, :white, font: :default
            end
          end
          draw_rect_at 8, 20, 4, 4, :red if mode == :play
        end
      end
    end

    assert_equal pictures_of(reading.call(false)), pictures_of(reading.call(true))
  end

  # A part's name picked: which of two counts is put back.
  def test_start_over_given_a_part_picked_while_the_game_runs
    counting = lambda do |picked|
      proc do
        screen :bitmap
        n = 0
        part :left
        left = 10
        part :right
        right = 100
        part :screen
        game_loop do
          n += 1
          up = n % 4 < 2
          left += 1
          right += 1
          if n % 5 == 0
            if picked
              start_over(up ? :left : :right)
            elsif up
              start_over :left
            else
              start_over :right
            end
          end
          draw_rect_at left, 8, 1, 1, :white
          draw_rect_at right, 12, 1, 1, :red
        end
      end
    end

    assert_equal pictures_of(counting.call(false)), pictures_of(counting.call(true))
  end

  # --- a method of what a verb gives back ---

  # A sprite with a picture for each way it faces and a background with two maps.
  private def things(line, one, two, picked:)
    proc do
      screen :tiled
      colors :warm, %i[transparent red green]
      colors :cold, %i[transparent blue yellow]
      colors :lime, %i[transparent white orange]
      image(:east, "#" => :red, colors: :warm) { "########\n" * 8 }
      image(:west, "#" => :green, colors: :warm) { "########\n" * 8 }
      image(:brick, "#" => :white) { "########\n" * 8 }
      image(:floor, "#" => :yellow) { "########\n" * 8 }
      tiles :set, "#" => :brick, "." => :floor
      rooms = background :rooms, tiles: :set, map: { hall: ["#" * 30] * 20, cave: ["." * 30] * 20 }
      hero = sprite :hero, facing: { left: :west, right: :east }, at: [100, 60]
      n = 0
      game_loop do
        n += 1
        up = n % 4 < 2
        if picked
          instance_exec(up ? one : two, hero, rooms, &line)
        elsif up
          instance_exec(one, hero, rooms, &line)
        else
          instance_exec(two, hero, rooms, &line)
        end
      end
    end
  end

  private def thing_cases = {
    "a sprite's face" => [:left, :right, proc { |name, hero, _rooms| hero.face name }],
    "a sprite's move" => [:left, :up, proc { |name, hero, _rooms| hero.move name, by: 2 }],
    "a sprite's draw_with" => [:cold, :lime, proc { |name, hero, _rooms| hero.draw_with name }],
    "a background's show_map" => [:hall, :cave, proc { |name, _hero, rooms| rooms.show_map name }]
  }

  THING_TITLES = ["a sprite's face", "a sprite's move", "a sprite's draw_with", "a background's show_map"].freeze

  def test_every_thing_case_has_a_title = assert_equal(THING_TITLES, thing_cases.keys)

  THING_TITLES.each do |title|
    define_method(:"test_#{title.tr(" '", '_')}_given_a_name_picked_while_the_game_runs") do
      one, two, line = thing_cases.fetch(title)

      assert_picks_as_written(one, two) { |first, second, picked| things(line, first, second, picked: picked) }
    end
  end

  # --- a name no line can be given ---

  # A thing holds a name it was given. A place nothing was put in is read by no walk, so what the
  # console keeps there is no name the line can be given, though its number is that of :title,
  # the first name of the game.
  private def signs_game(picked:, names: %i[a b], &line)
    proc do
      screen :bitmap
      signs = []
      n = 0
      mode = :title
      game_loop do
        n += 1
        mode = :play if n > 8
        signs << Sign.new(n.even? ? names.first : names.last) if signs.size < 3
        signs.each { |sign| instance_exec(sign, n, picked, &line) }
        draw_rect_at 1, 1, 1, 1, :white if mode == :play
      end
    end
  end

  def test_a_name_no_thing_was_given_does_not_refuse_the_line
    line = proc do |sign, n, picked|
      if picked
        draw_rect_at n, 8, 1, 1, :white if held(sign.face)
      elsif sign.face == :a
        draw_rect_at n, 8, 1, 1, :white if held(:a)
      elsif held(:b)
        draw_rect_at n, 8, 1, 1, :white
      end
    end

    assert_equal answers_of(signs_game(picked: false, &line)), answers_of(signs_game(picked: true, &line))
  end

  # Raw instructions can write anything, so a test of the game's own proves nothing past them.
  def test_raw_instructions_can_write_the_name_a_test_asked_about
    build = VBlank::IR::Build
    program = build.program(build.raw("\x00\x00\x00\x00".b))
    writes = VBlank::RubyCompiler::NameWrites.new(program)

    assert writes.can_write?(program.children.first, [:sound])
  end

  def test_a_name_no_thing_was_given_is_not_warned_of
    game = signs_game(picked: true, names: %i[high low]) { |sign, _n, _picked| beep sign.face }

    assert_equal [], names_warned_of(&game)
  end

  # A start a line reads is a name the variable holds: :none is in the Array until the game puts
  # :red in it.
  def test_a_start_a_line_reads_is_a_name_the_line_can_be_given
    game = proc do
      screen :bitmap
      n = 0
      a = Array.new(4, :none)
      game_loop do
        n += 1
        a[n % 4] = :red if n > 20
        draw_text "HI", 9, 9, a[3] if n > 9
      end
    end

    assert_equal [":none"], names_warned_of(&game)
  end

  # --- nil among the names ---

  def test_nil_a_line_tests_for_is_given_to_no_verb
    line = proc do |button, n|
      draw_rect_at n, 8, 1, 1, :white if button && held(button)
    end
    game = lambda do |picked|
      proc do
        screen :bitmap
        n = 0
        game_loop do
          n += 1
          up = n % 4 < 2
          if picked
            instance_exec(up ? :a : nil, n, &line)
          elsif up
            instance_exec(:a, n, &line)
          end
        end
      end
    end

    assert_equal answers_of(game.call(false)), answers_of(game.call(true))
  end

  def test_nil_that_can_reach_a_verb_stops_the_game_as_it_comes
    game = proc do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        draw_rect_at n, 8, 1, 1, :white if held(n < 4 ? :a : nil)
      end
    end

    assert_equal ["nil"], names_warned_of(&game)
    error = assert_raises(VBlank::IR::ProgramError) { game_player.run(built_program(:compiled, &game), frames: 8) }
    assert_match(/`held` was given nil, which it does not take/, error.message)
  end

  # A game whose names the build cannot follow gives `blit` every name it has, the ones that are no
  # picture among them.
  def test_a_picture_or_nil_picked_where_the_names_cannot_be_followed
    game = lambda do |picked|
      proc do
        screen :bitmap
        image(:dot, "#" => :red) { "########\n" * 8 }
        signs = [Sign.new(:dot)]
        mode = :title
        n = 0
        game_loop do
          n += 1
          mode = :play if n > 8
          face = signs.first.face
          if picked
            blit(n.even? ? face : nil, 8, 8) if n.even?
          elsif n.even?
            blit :dot, 8, 8
          end
          draw_rect_at 1, 1, 1, 1, :white if mode == :play
        end
      end
    end

    assert_equal answers_of(game.call(false)), answers_of(game.call(true))
  end

  def test_a_button_read_from_an_array_by_a_loop_s_count
    game = lambda do |picked|
      proc do
        screen :bitmap
        game_loop do
          if picked
            4.times { |i| draw_rect_at i, 8, 1, 1, :white if held(%i[a b right left][i]) }
          else
            draw_rect_at 0, 8, 1, 1, :white if held(:a)
            draw_rect_at 1, 8, 1, 1, :white if held(:b)
            draw_rect_at 2, 8, 1, 1, :white if held(:right)
            draw_rect_at 3, 8, 1, 1, :white if held(:left)
          end
        end
      end
    end

    assert_equal answers_of(game.call(false)), answers_of(game.call(true))
  end

  # --- a name a verb does not take ---

  # Every verb that paints in a color names the wrong one, as each other verb names its wrong name.
  def test_a_color_that_is_none_is_refused_by_its_name
    { "clear_screen" => proc { |ink| clear_screen ink },
      "fill_rect" => proc { |ink| fill_rect 0, 0, 4, 4, ink },
      "draw_rect_at" => proc { |ink| draw_rect_at 0, 0, 4, 4, ink },
      "pixel" => proc { |ink| pixel 0, 0, ink },
      "draw_text" => proc { |ink| draw_text "A", 0, 0, ink } }.each do |verb, line|
      game = proc do
        screen :bitmap
        n = 0
        game_loop do
          n += 1
          instance_exec(n > 3 ? :boop : :red, &line)
        end
      end

      error = assert_raises(VBlank::RubyCompiler::Refused, verb) { built_program(:compiled, &game) }
      assert_match(/`#{verb}` can be given :boop, which it does not take.*unknown color: boop/m, error.message)
    end
  end

  def test_a_color_that_is_none_and_is_tested_for_stops_nothing
    game = proc do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        ink = n > 3 ? :none : :red
        clear_screen ink unless ink == :none
        fill_rect 0, 0, 4, 4, ink unless ink == :none
        draw_text "A", 8, 8, ink unless ink == :none
      end
    end

    assert_equal [], names_warned_of(&game)
    game_player.run(built_program(:compiled, &game), frames: 8)
  end

  # Is a pixel of the corner where the next games draw their number red in the picture of the
  # seventh pass? They draw it on odd passes.
  private def red_number_drawn?(&game)
    player = game_player
    player.run(built_program(:compiled, &game), frames: 7 + framework_drawing_lag)
    red = VBlank::Graphics::Color.resolve(:red)
    (16...40).any? { |x| (16...32).any? { |y| player.screen.pixel(x, y) == red } }
  end

  # Where the line is walked no color has been put in the Array: the line that does is not read yet.
  def test_a_color_only_a_line_below_writes_is_drawn_in
    drawn = red_number_drawn? do
      screen :tiled
      inks = %i[none none]
      at = n = 0
      game_loop do
        n += 1
        at = n % 2
        draw_text "1", 20, 20, inks[at] if inks[at] != :none
        inks[1] = :red
      end
    end

    assert drawn
  end

  # The same of a line with two picks: the font's names are learnt though the line with them was
  # taken back with the color that could not be painted.
  def test_a_color_and_a_font_only_lines_below_write_are_drawn_in
    drawn = red_number_drawn? do
      screen :tiled
      inks = %i[none none]
      fonts = %i[none none]
      n = 0
      game_loop do
        n += 1
        draw_text "1", 20, 20, inks[n % 2], font: fonts[n % 2] if inks[n % 2] != :none && fonts[n % 2] != :none
        inks[1] = :red
        fonts[1] = :tiny
      end
    end

    assert drawn
  end

  def test_a_written_name_that_is_no_color_is_refused_at_its_line
    { "draw_text" => proc { draw_text "A", 0, 0, :boop },
      "draw_number" => proc { draw_number 1, 0, 0, :boop } }.each do |verb, line|
      game = proc do
        screen :bitmap
        game_loop { instance_exec(&line) }
      end

      error = assert_raises(ArgumentError, verb) { built_program(:compiled, &game) }
      assert_match(/unknown color: boop/, error.message)
    end
  end

  def test_nil_given_to_a_button_is_named_in_what_is_said
    game = proc do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        draw_rect_at n, 8, 1, 1, :white if held(n < 4 ? :a : nil)
      end
    end

    said = warnings_of(&game).join

    assert_match(/With nil written out: nil is not a known button/, said)
  end

  def test_a_name_of_a_block_picked_while_the_game_runs_is_refused
    game = proc do
      screen :tiled
      layers :world, :ui
      n = 0
      game_loop do
        n += 1
        layer(n > 3 ? :ui : :world) { draw_rect_at 1, 1, 1, 1, :white }
      end
    end

    error = assert_raises(VBlank::RubyCompiler::Refused) { built_program(:compiled, &game) }
    assert_match(/`layer` is given a name the game picks/, error.message)
  end

  # The warnings of +game+ about a name a verb does not take.
  private def warnings_of(&game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game))
    findings = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    assert_empty findings.errors.map(&:message)
    findings.warnings.select { |each| each.check == VBlank::IR::Guardrails::Checks::NameNoVerbTakes::NAME }.map(&:message)
  end

  # The names each line of +game+ is warned of.
  private def names_warned_of(&game) = warnings_of(&game).map { |said| said[/can be given `?(.*?)`?, which/, 1] }

  # The verbs held by test_sound_picked_by_a_name.rb and, on the Advance, by
  # test_sound_clock_picked_by_a_name.rb.
  VERBS_HELD_BY_SOUND_TESTS = %i[beep noise play_song sound_driver_clock wave].freeze

  # The verbs that take a number the game picks, held by test_values_picked_while_the_game_runs.rb.
  VERBS_HELD_BY_VALUE_TESTS = %i[after every rand rgb rgb8].freeze

  def test_the_value_tests_name_each_verb_held_to_them
    held = File.read(VBlank.root.join("test/all/vblank/ruby_compiler/test_values_picked_while_the_game_runs.rb").to_s)

    assert_equal [], VERBS_HELD_BY_VALUE_TESTS.reject { |verb| held.match?(/\b#{verb}\(/) }
  end

  # The verbs the cases here and on the Advance hold, read from the title of each, and
  # start_over, which has a test of its own.
  private def verbs_held_by_cases
    (PICTURE_TITLES + QUESTION_TITLES + TILED_TITLES + ADVANCE_TITLES).map { |title| title[/\A\w+/].to_sym }.uniq << :start_over
  end

  def test_the_sound_tests_name_each_verb_held_to_them
    held = Dir[VBlank.root.join("test/**/test_sound*picked_by_a_name.rb").to_s].map { |file| File.read(file) }.join

    assert_equal [], VERBS_HELD_BY_SOUND_TESTS.reject { |verb| held.match?(/\b#{verb}\b/) }
  end

  # Every other verb, under the reason no name is picked for it.
  EXCEPTIONS = {
    "takes no name" => %i[
      box built_for_computer? camera camera_follows chance clock console debug_halt fade_level
      fade_music_in fade_music_out frames_since_power_on halt hide_sprites hold_frame hold_music inside
      iris_in iris_out iris_shut? legacy_sound max_players music_volume pixelate_in pixelate_size
      players_connected pulse random_numbers randomize release_music rumble save_list
      screen_height screen_width seed shake_screen stop_music stop_wave wait_vblank
    ],
    "declares a thing under the name, which the build makes one time" => %i[
      adlib_effect adlib_song background canvas colors data_pack define_sound font grid image instrument
      layers menu mirror part picture_groups place roll sample save_var shading song songs sound_driver
      sound_effects sprite sprite_tiles status_bar table_groups tile_pictures tiles timer upside_down
      uses viewer
    ],
    "holds a block, which the build walks one time" => %i[
      border drawing_for_local_player each_pass entry func game_loop layer once_a_frame
      redraw_on_change repeat save_data scene shell_screen
    ],
    "is answered or settled while the game is built" => %i[
      built_for? computer_gamepad computer_keys dump_func feature? saves_keep_everything screen setting
    ],
    "a game has one, in one place of the stack or with one kind of outside" => %i[
      pixelate pixelate_out spotlight
    ],
    "puts one mark over one sprite, made where the line is" => %i[mark],
    "takes the names of a set written in an Array; showing: picks which set" => %i[colors_in_use],
    "an order is made one time for the things in it" => %i[draw_in_order],
    "declares lists named after the name, and gives back those names" => %i[color_walk]
  }.freeze

  def test_every_published_verb_is_held_to_a_picked_name_or_has_a_reason_not_to_be
    listed = verbs_held_by_cases + VERBS_HELD_BY_SOUND_TESTS + VERBS_HELD_BY_VALUE_TESTS + EXCEPTIONS.values.flatten

    assert_equal [], published_verbs - listed, "give each a case with a picked name, or a reason it takes none"
    assert_equal [], listed - published_verbs, "these are not verbs"
    assert_equal listed.size, listed.uniq.size, "a verb is in one list only"
  end

  def test_every_picture_case_has_a_title = assert_equal(PICTURE_TITLES, picture_cases.keys)

  PICTURE_TITLES.each do |title|
    define_method(:"test_#{title.tr(" ,", '_')}_given_a_name_picked_while_the_game_runs") do
      one, two, line = picture_case(title)

      assert_picks_as_written(one, two) { |first, second, picked| painting(line, first, second, picked: picked) }
    end
  end

  # The buttons a verb that gives a value back is asked about, with the line that asks.
  private def question_cases = {
    "held, in an if" => proc { |button, n| draw_rect_at n, 8, 1, 1, :white if held(button) },
    "held, in an unless" => proc { |button, n| draw_rect_at n, 8, 1, 1, :white unless held(button) },
    "pressed, with &&" => proc { |button, n| draw_rect_at n, 8, 1, 1, :white if pressed(button) && n < 9 },
    "pressed, in a ternary" => proc { |button, n| draw_rect_at n, 8, 1, 1, pressed(button) ? :white : :red },
    "held, kept in a local" => proc { |button, n|
      down = held(button)
      draw_rect_at n, 8, 1, 1, :white if down
    },
    "pulled" => proc { |button, n| draw_rect_at n, 8, 1, 1, :white if pulled(button) > 0 }
  }

  QUESTION_TITLES = ["held, in an if", "held, in an unless", "pressed, with &&", "pressed, in a ternary",
                     "held, kept in a local", "pulled"].freeze

  def test_every_question_has_a_title = assert_equal(QUESTION_TITLES, question_cases.keys)

  private def asking(line, one, two, picked:)
    proc do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        up = n % 4 < 2
        clear_screen :black
        if picked
          instance_exec(up ? one : two, n, &line)
        elsif up
          instance_exec(one, n, &line)
        else
          instance_exec(two, n, &line)
        end
      end
    end
  end

  private def answers_of(game)
    program = built_program(:compiled, &game)
    PASS_COUNTS.map do |passes|
      player = game_player.input_each_frame { |frame| frame.odd? ? %i[a right] : %i[b right] }
      player.run(program, frames: passes)
      player.screen.shown
    end
  end

  QUESTION_TITLES.each do |title|
    define_method(:"test_#{title.tr(' &,', '_')}_given_a_button_picked_while_the_game_runs") do
      line = question_cases.fetch(title)
      one, two = title == "pulled" ? %i[right left] : %i[a b]
      written = answers_of(asking(line, one, two, picked: false))

      refute_equal answers_of(asking(line, one, one, picked: false)), written, "this case cannot tell the two names apart"
      assert_equal written, answers_of(asking(line, one, two, picked: true))
    end
  end
end
