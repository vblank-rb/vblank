# frozen_string_literal: true

require "test_helper"
require "dos_moved_build"

# A LIGHT THAT LEAVES FULL BLACK OUTSIDE IT, ON A PC, in DOSBox, held to the interpreter on
# every pass (DOS::CheckedRun): every pixel of the picture the player is shown, and the game's
# numbers. The processor darkens the picture as it is shown, a row at a time, so these are the
# places a row can be left dark or left as it was: rows that open and close, sprites and text
# over them, a fade or a tint on the colours, and a circle that runs past the screen's edges.
class TestDOSLight < Minitest::Test
  include DOSMovedBuild

  Build = VBlank::IR::Build

  private def program_of(&game)
    VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)
  end

  private def checked(frames:, &game) = run_of(program_of(&game), frames: frames)
  private def run_of(program, frames:) = DOS::CheckedRun.new.run(program, frames: frames)
  private def colors(*names) = names.map { |name| VBlank::Graphics::Color.resolve(name) }
  private def shown(run, *places) = places.map { |x, y| run.screen.pixel(x, y) }

  # A screen of tiles striped red and green, over a blue backdrop, with +play+ on top.
  private def room(&play)
    proc do
      screen :tiled, backdrop: :blue
      image(:stripe, "#" => :red, "." => :green) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      background :field, tiles: :ground, map: ["#" * 64] * 64
      instance_exec(&play)
    end
  end

  # Runs +steps+ in a game loop, with the pass's number, counted from 1.
  private def each_pass_of(&steps)
    proc do
      pass = 0
      game_loop do
        pass += 1
        instance_exec(pass, &steps)
      end
    end
  end

  def test_an_iris_closes_a_still_screen_to_black
    game = room(&each_pass_of { |pass| iris_out at: [160, 100], frames: 12 if pass == 2 })
    half = checked(frames: 8, &game)
    shut = checked(frames: 24, &game)

    assert_equal colors(:black, :black), shown(half, [0, 0], [319, 199])
    refute_equal colors(:black), shown(half, [161, 100])
    assert_equal colors(:black, :black, :black), shown(shut, [0, 0], [160, 100], [319, 199])
  end

  def test_an_iris_opens_again_and_every_row_is_drawn_afresh
    play = each_pass_of do |pass|
      iris_out at: [100, 60], frames: 6 if pass == 2
      iris_in frames: 6 if pass == 14
    end
    run = checked(frames: 32, &room(&play))
    plain = checked(frames: 32, &room(&each_pass_of { |_| nil }))

    assert_equal plain.screen.shown, run.screen.shown
  end

  def test_an_iris_over_a_screen_that_scrolls
    checked(frames: 45) do
      screen :tiled
      image(:stripe, "#" => :red, "." => :green) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      field = background :field, tiles: :ground, map: ["#" * 64] * 64
      pass = 0
      game_loop do
        pass += 1
        field.scroll_to pass * 3, pass
        iris_out at: [160, 100], frames: 20 if pass == 3
        iris_in frames: 10 if pass == 30
      end
    end
  end

  def test_an_iris_over_sprites_that_move_and_stand_and_over_blocks
    play = proc do
      image(:ship, "#" => :white, "." => :yellow) { (["########........"] * 16).join("\n") }
      mover = sprite :ship, at: [0, 40]
      sprite :ship, at: [150, 90]
      sprite :ship, at: [300, 190]
      pass = 0
      game_loop do
        pass += 1
        mover.x = pass * 6
        iris_out at: [160, 100], frames: 24 if pass == 3
        pixelate 4 if pass == 12
        pixelate 1 if pass == 16
        iris_in frames: 12 if pass == 34
      end
    end

    checked(frames: 50, &room(&play))
  end

  # Sprites that stay where they are, over a circle that stands still, while the game paints
  # under the circle's dark part: nothing of a sprite may come back into the dark.
  def test_still_sprites_outside_a_still_circle_while_the_game_paints
    play = proc do
      image(:ship, "#" => :white, "." => :yellow) { (["########........"] * 16).join("\n") }
      sprite :ship, at: [10, 10]
      sprite :ship, at: [150, 90]
      spotlight at: [160, 100], radius: 40, dark: 100
      pass = 0
      game_loop do
        pass += 1
        draw_rect_at pass * 4, 120, 8, 8, :white
      end
    end
    run = checked(frames: 20, &room(&play))

    assert_equal colors(:black, :white), shown(run, [12, 12], [152, 92])
  end

  def test_a_circle_that_runs_past_the_edges_of_the_screen
    play = each_pass_of do |pass|
      light = spotlight
      light.dark = 100
      case pass % 7
      when 0 then light.move_to(-40, 100)
      when 1 then light.move_to(400, 260)
      when 2 then light.move_to(2, 2)
      when 3 then light.move_to(319, 0)
      when 4 then light.move_to(160, -30)
      when 5 then light.move_to(-500, -500)
      else light.move_to(160, 100)
      end
      light.radius = pass * 9
    end

    checked(frames: 40, &room(&play))
  end

  # A row whose left edge is past its right one is lit from the left edge to the screen's right
  # edge, and from the screen's left edge to the right one.
  def test_a_shape_whose_edges_come_round_the_screen
    play = proc do
      light = spotlight at: [0, 0], radius: 10, dark: 100
      light.shape { |row| [250 - row, 40 + row] }
      game_loop {}
    end
    run = checked(frames: 6, &room(&play))

    assert_equal colors(:black), shown(run, [100, 10])
    refute_includes shown(run, [10, 10], [300, 10]), colors(:black).first
  end

  def test_a_fade_to_white_and_a_tint_while_the_iris_is_half_shut
    play = each_pass_of do |pass|
      iris_out at: [160, 100], frames: 120 if pass == 2
      fade :white, 50 if pass == 20
      fade :white, 0 if pass == 30
      tint :red, 40 if pass == 40
      fade_out 20 if pass == 50
    end
    faded = checked(frames: 26, &room(&play))

    assert_equal colors(:black), shown(faded, [0, 0])
    refute_includes colors(:red, :green, :black), shown(faded, [160, 100]).first
    checked(frames: 80, &room(&play))
  end

  # Two scenes that each paint more colours than the card shows at once between them, so the
  # card is given each scene's colours as it takes over.
  def test_a_scene_with_colours_of_its_own_while_the_iris_closes
    rgb = ->(red, green) { VBlank::Graphics::Color.rgb(red, green, 7) }
    many = ->(from) { Array.new(64) { |at| rgb.call((from + at) % 32, (from + at) / 32) } }

    checked(frames: 36) do
      screen :tiled
      image :a1, width: 8, height: 8, data: many.call(0)
      image :a2, width: 8, height: 8, data: many.call(64)
      image :b1, width: 8, height: 8, data: many.call(200)
      image :b2, width: 8, height: 8, data: many.call(264)
      tiles :first, "1" => :a1, "2" => :a2
      tiles :second, "1" => :b1, "2" => :b2
      mode = 0
      pass = 0
      scene(:one) { background :one, tiles: :first, map: ["12" * 20] * 25 }
      scene(:two) { background :two, tiles: :second, map: ["21" * 20] * 25 }
      game_loop do
        pass += 1
        iris_out at: [160, 100], frames: 30 if pass == 3
        mode = 1 if pass == 16
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_a_light_that_shows_nothing_outside_shows_the_backdrop_there
    play = proc do
      spotlight at: [160, 100], radius: 50, outside: :nothing
      pass = 0
      game_loop do
        pass += 1
        iris_out at: [160, 100], frames: 60 if pass == 2
        fade :white, 50 if pass == 20
        fade :white, 0 if pass == 30
        tint :red, 50 if pass == 34
      end
    end

    assert_equal colors(:blue), shown(checked(frames: 16, &room(&play)), [0, 0])
    corner = shown(checked(frames: 26, &room(&play)), [0, 0]).first
    refute_includes colors(:blue, :black), corner
    checked(frames: 40, &room(&play))
  end

  def test_words_a_status_bar_and_a_menu_under_the_light
    play = proc do
      image(:solid, "#" => :yellow) { (["########"] * 8).join("\n") }
      tiles :bar, "#" => :solid
      status_bar :hud, tiles: :bar, map: ["#" * 32], top: screen_height - 8
      pass = 0
      game_loop do
        pass += 1
        draw_text "SCORE", 4, 4, :white
        menu(:choose, at: [120, 90]) do |m|
          m.item("GO") { nil }
          m.item("STOP") { nil }
        end
        iris_out at: [160, 100], frames: 30 if pass == 4
      end
    end

    checked(frames: 22, &room(&play))
  end

  def test_scenes_that_turn_the_light_off_and_on_again
    play = proc do
      mode = 0
      pass = 0
      spotlight at: [160, 100], radius: 40, dark: 100
      scene(:night) { spotlight.dark = 100 }
      scene(:day) { spotlight.dark = 0 }
      game_loop do
        pass += 1
        mode = 1 if pass == 6
        mode = 0 if pass == 10
        case mode
        when 0 then call :night
        when 1 then call :day
        end
      end
    end

    assert_equal colors(:black), shown(checked(frames: 5, &room(&play)), [0, 0])
    refute_equal colors(:black), shown(checked(frames: 9, &room(&play)), [0, 0])
    assert_equal colors(:black), shown(checked(frames: 16, &room(&play)), [0, 0])
  end

  # A light switched off by the scene that runs goes out with that scene's own pass, a picture
  # sooner than a change of its numbers (IR::LightScenes). The DOS build refuses every game
  # that has a scene of that kind, so the program says it by hand: a switch set on as the game
  # starts and by each pass, on for the first five and off from the sixth, and a darkness that
  # is that much of the light's. The rows and the darkness the wait before it worked out are
  # still those of a light that is on, so only the switch takes the light off that picture.
  def test_the_switch_a_scene_sets_takes_the_light_off_on_its_own_pass
    made = program_of(&room do
      spotlight at: [160, 100], radius: 40, dark: 100
      pass = 0
      switched = 0
      game_loop do
        pass += 1
        switched = pass < 6 ? 1 : 0
      end
    end)
    program = made.copy.tap { |copy| copy.console = made.console }
    on = VBlank::IR::LightScenes::ON
    body = program.walk.find { |node| node.kind == :loop }
    light = program.walk.find { |node| node.kind == :shade_outside }
    switched = program.walk.select { |node| node.kind == :set }.map(&:var).find { |name| name.to_s.end_with?("switched") }
    start = Build.set(on, Build.int(1))
    program.children.unshift(start)
    start.parent = program
    of_pass = Build.set(on, Build.var_ref(switched))
    body.children.push(of_pass)
    of_pass.parent = body
    light.amount = Build.binop(:*, light.amount, Build.var_ref(on))

    refute_equal colors(:black), shown(run_of(program, frames: 12), [0, 0])
  end

  # The rows are worked out again only where a number they are worked out from has changed. The
  # screen moves the count of frames on, and a timer's handler changes a number, with no line of
  # the game loop that writes either, and the light still moves with both.
  def test_a_shape_that_reads_the_count_of_frames_moves_with_it
    play = proc do
      light = spotlight at: [160, 100], radius: 40, dark: 100
      light.shape { |_row| [80, 100 + (frames_since_power_on & 63)] }
      game_loop {}
    end

    assert_the_light_moves(&room(&play))
  end

  def test_a_shape_that_reads_a_number_a_timer_changes_moves_with_it
    play = proc do
      light = spotlight at: [160, 100], radius: 40, dark: 100
      ticked = 0
      timer(:beat, per_second: 20).on_tick { ticked += 8 }
      light.shape { |_row| [80, 100 + (ticked & 63)] }
      game_loop {}
    end

    assert_the_light_moves(&room(&play))
  end

  # The same number changed by a routine the handler calls.
  def test_a_radius_a_routine_of_a_timer_changes_moves_the_circle
    play = proc do
      light = spotlight at: [160, 100], radius: 20, dark: 100
      func(:widen) { light.radius += 5 }
      timer(:beat, per_second: 20).on_tick { call :widen }
      game_loop {}
    end

    assert_the_light_moves(&room(&play))
  end

  # Rows are not worked out while the light is off, so a light that moved while it was off has
  # them worked out as it comes on, and one that comes on again where it was keeps them.
  def test_a_light_that_moves_while_it_is_off_comes_on_where_it_is
    play = each_pass_of do |pass|
      light = spotlight at: [60, 60], radius: 30, dark: 100
      case pass
      when 4, 16 then light.dark = 0
      when 6 then light.move_to(220, 140)
      when 8 then light.radius = 50
      when 10, 18 then light.dark = 100
      end
    end

    assert_equal colors(:black), shown(checked(frames: 14, &room(&play)), [60, 60])
    checked(frames: 24, &room(&play))
  end

  # The picture at one pass and at a later one, each held to the interpreter, and not the same.
  private def assert_the_light_moves(&game)
    early = checked(frames: 8, &game)
    late = checked(frames: 14, &game)

    refute_equal early.screen.shown, late.screen.shown
  end

  def test_a_light_worked_out_again_in_the_pass_shows_on_that_pass
    play = each_pass_of do |pass|
      light = spotlight at: [40, 40], radius: 30, dark: 100
      light.move_to pass * 20, 100
      light.show_now if pass > 3
    end

    checked(frames: 12, &room(&play))
  end

  # A game with a light and much code, whose code the build moves above the first megabyte.
  # A circle of light keeps a table of half widths with the pictures, about 32K, and moving
  # that alone must not be enough: so the limit is set further under than most. Only the
  # 32-bit program moves its code, so the game is built as that one in every run.
  def test_a_game_with_a_light_and_code_above_1_mb_runs_the_same
    game = VBlank.game("LITMOVED", consoles: %i[dos]) do
      screen :tiled, backdrop: :blue
      spotlight at: [160, 100], radius: 40, dark: 100
      routines = Array.new(120) do |n|
        func(:"mark#{n}") { draw_rect_at n * 2, n, 3, 3, :white }
        :"mark#{n}"
      end
      pass = 0
      game_loop do
        pass += 1
        call routines, number: pass
        spotlight.move_to 100 + (pass * 5), 100
      end
    end
    program = game.program(console: :dos, variant: :none)
    limit = limit_for(program, under: 35_000)
    moved_build(program, limit: limit)

    MovedRun.new(conventional_bytes: limit).run(program, frames: 8)
  end

  # A light works from power-on wherever it is first written, so one a running routine moves
  # is made though the routine that first wrote it is never called.
  def test_a_light_first_written_in_a_routine_nothing_calls_and_moved_by_one_called
    play = proc do
      func(:never) { spotlight at: [160, 100], radius: 40, dark: 100 }
      func(:used) { spotlight.radius = 20 }
      game_loop { call :used }
    end

    assert_equal colors(:black), shown(checked(frames: 6, &room(&play)), [0, 0])
  end

  # --- what is refused ---

  private def refusal_of(&play)
    program = program_of(&room(&play))
    assert_raises(DOS::Lowering::NotMadeYet) { DOS.new.build(program) }
  end

  private def squished(error) = error.message.split.join(" ")

  def test_a_partly_dark_light_is_refused_saying_100_works
    [
      proc { spotlight at: [160, 100], radius: 40, dark: 75; game_loop {} },
      proc { spotlight at: [160, 100], radius: 40; game_loop {} },
      proc { game_loop { iris_in dark: 50 } },
    ].each do |play|
      words = squished(refusal_of(&play))

      assert_includes words, "partly dark"
      assert_includes words, "`dark: 100`"
    end
  end

  def test_a_darkness_the_build_cannot_tell_is_refused_at_its_line
    line = __LINE__ + 6
    words = squished(refusal_of do
      level = 30
      light = spotlight
      game_loop do
        level += 1
        light.dark = level
      end
    end)

    assert_includes words, "test_dos_light.rb:#{line}:"
    assert_includes words, "0 or 100"
  end

  def test_a_darkness_worked_out_in_a_sum_is_refused
    words = squished(refusal_of do
      level = 0
      light = spotlight
      game_loop do
        level = 1 if pressed(:a)
        light.dark = level + 100
      end
    end)

    assert_includes words, "0 or 100"
  end

  def test_a_darkness_that_is_a_copy_of_0_or_100_builds
    program = program_of(&room do
      level = 0
      other = 100
      light = spotlight
      game_loop do
        level = other
        other = 0 if pressed(:a)
        light.dark = level
        iris_in dark: other
      end
    end)

    DOS.new.build(program)
  end

  # --- the colour the light keeps ---

  # A game that paints +colours+ colours besides black, then runs +play+.
  private def painted_in(colours, &play)
    program_of do
      screen :tiled
      ramp = Array.new(colours) { |at| VBlank::Graphics::Color.rgb(at % 32, at / 32, 9) }
      image :ramp, width: colours, height: 1, data: ramp
      blit :ramp, 0, 0
      instance_exec(&play)
    end
  end

  def test_a_light_keeps_one_of_the_cards_colours
    dark = proc { spotlight at: [160, 100], radius: 40, dark: 100; game_loop {} }
    DOS.new.build(painted_in(254) { game_loop {} })
    DOS.new.build(painted_in(253, &dark))
    error = assert_raises(DOS::LoweringError) { DOS.new.build(painted_in(254, &dark)) }

    assert_includes squished(error), "DOS shows 253"
    DOS.new.build(painted_in(254) do
      spotlight at: [160, 100], radius: 40, outside: :nothing
      game_loop {}
    end)
  end
end
