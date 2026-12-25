# frozen_string_literal: true

require "test_helper"

# A Game Boy Advance builds what the game loop draws for the game's own screen. A scene can put up
# a screen of another kind, where that drawing does not show, so the build warns of each such line.
class TestIRGuardrailLoopDrawingOnAnotherScreen < Minitest::Test
  VBlank::Testing::InRactors.share_constants(self)

  # A game whose own screen is +own+, with a scene that puts up +up+ (:plain, :tear_free or
  # :tiled). The game loop draws, or the scene does with +from+ :scene.
  private def pair_game(own:, up:, from: :loop, console: :gba)
    VBlank.game("LOOPDRAW", consoles: [console]) do
      screen(own == :tiled ? :tiled : :bitmap, **(own == :tear_free ? { tear_free: true } : {}))
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      func(:paint) do
        fill_rect 0, 0, 16, 16, :red
        blit :a, 40, 40
        pixel 60, 60, :red
      end
      # A tiled screen's text is declared once, above the loop, so a game of tiles draws none here.
      if own == :tiled
        func(:words) { pixel 61, 61, :red }
      else
        func(:words) { draw_text "HI", 80, 40, :red }
      end
      state = 0
      scene(:up) do
        screen(up == :tiled ? :tiled : :bitmap, **(up == :tear_free ? { tear_free: true } : {}))
        if from == :scene
          call :paint
          call :words
        end
      end
      game_loop do
        call({ 0 => :up }, number: state)
        if from == :loop
          call :paint
          call :words
        end
      end
    end
  end

  private def said(**settings)
    out = StringIO.new
    pair_game(**settings).build_rom(console: settings.fetch(:console, :gba), out: out, err: out, profile: false)
    out.string.gsub(/\s+/, " ")
  end

  def test_each_thing_the_loop_draws_is_warned_of_under_the_other_painted_screen
    text = said(own: :plain, up: :tear_free)

    %w[fill_rect blit draw_text pixel].each { |verb| assert_includes text, "this `#{verb}` while a tear-free screen" }
    assert_includes said(own: :tear_free, up: :plain), "this `fill_rect` while a plain painted screen"
    assert_includes said(own: :tiled, up: :tear_free), "this `fill_rect` while a tear-free screen"
  end

  # A painted title, then tiles, and no scenes: the game loop runs on the tiles.
  def test_a_loop_on_tiles_after_a_painted_title_is_warned_of
    out = StringIO.new
    title_game.build_rom(console: :gba, out: out, err: out, profile: false)
    text = out.string.gsub(/\s+/, " ")

    assert_includes text, "this `fill_rect` while a tiled screen"
    assert_includes text, "this `sprite` while a tiled screen"
    assert_includes text, "declare it after the `screen :tiled` line"
    refute_includes text, "Draw it from the scene of the painted screen"
  end

  # What a routine draws is judged as the loop's own lines are, so it builds with the same warning.
  def test_a_routine_the_loop_calls_after_a_painted_title_is_warned_of_as_the_loop_is
    text = warned_of(routine_game(from: :loop))

    %w[fill_rect pixel blit].each { |verb| assert_includes text, "this `#{verb}` while a tiled screen" }
  end

  def test_a_routine_a_tiled_scene_calls_is_still_refused
    out = StringIO.new

    assert_raises(VBlank::StoppedByChecks) do
      routine_game(from: :scene).build_rom(console: :gba, out: out, err: out, profile: false)
    end
    assert_includes out.string.gsub(/\s+/, " "), "`fill_rect` cannot draw on a tiled screen"
  end

  def test_painting_in_the_setting_up_after_the_screen_changes_to_tiles_is_warned_of
    %i[setup line].each do |from|
      assert_includes warned_of(routine_game(from: from)), "This `fill_rect` runs after `screen :tiled`", from.to_s
    end
  end

  def test_a_setting_up_that_ends_back_on_the_painted_screen_is_not_warned_of
    game = VBlank.game("BACKTOPAINTED", consoles: %i[gba]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["aa"] * 2
      wait_vblank
      screen :bitmap
      game_loop { fill_rect 0, 0, 16, 16, :blue }
    end

    refute_includes warned_of(game), "tiled screen"
  end

  def test_a_routine_the_loop_calls_on_a_painted_screen_after_a_tiled_one_builds
    game = VBlank.game("TILEDFIRST", consoles: %i[gba]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :tiled
      background :field, tiles: :t, map: ["aa"] * 2
      wait_vblank
      screen :bitmap
      func(:paint) { fill_rect 0, 0, 16, 16, :blue }
      game_loop { call :paint }
    end

    refute_includes warned_of(game), "tiled screen"
  end

  def test_a_routine_the_title_and_the_setting_up_on_tiles_call_is_warned_of
    text = warned_of(routine_game(from: :title_and_setup))

    assert_includes text, "This `fill_rect` runs after `screen :tiled`"
  end

  # The loop runs on the screen the setting up ends on, so its call decides what the routine is
  # built for, ahead of a call the setting up made on tiles.
  def test_a_routine_the_loop_and_a_setting_up_on_tiles_call_builds_for_the_loops_screen
    game = VBlank.game("TILEDANDLOOP", consoles: %i[gba]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :tiled
      background :field, tiles: :t, map: ["aa"] * 2
      func(:paint) { fill_rect 0, 0, 16, 16, :blue }
      call :paint
      wait_vblank
      screen :bitmap
      game_loop { call :paint }
    end

    assert warned_of(game)
  end

  private def warned_of(game, console: :gba)
    out = StringIO.new
    game.build_rom(console: console, out: out, err: out, profile: false)
    out.string.gsub(/\s+/, " ")
  end

  # A Game Boy Color paints each painted screen, plain or tear-free, and nothing over tiles.
  def test_a_color_build_warns_of_each_line_a_tiled_screen_loses
    %i[loop setup line title_and_setup].each do |from|
      said_on_each = %i[gba gbc].map do |console|
        warned_of(routine_game(from: from, console: console), console: console)
          .scan(/(?:this|This) `\w+`[^.]*?(?:tiled screen is up|`screen :tiled`)/)
      end

      refute_empty said_on_each.first, from.to_s
      assert_equal said_on_each.first, said_on_each.last, from.to_s
    end
    text = said(own: :plain, up: :tiled, console: :gbc)
    %w[fill_rect blit draw_text pixel].each { |verb| assert_includes text, "this `#{verb}` while a tiled screen" }
    assert_includes text, "so a Game Boy Color does not show this drawing there"
  end

  # Its sprites are the console's own, so a painted screen's one shows over tiles too.
  def test_a_color_build_says_nothing_of_a_sprite_over_tiles
    text = warned_of(title_game(console: :gbc), console: :gbc)

    assert_includes text, "this `fill_rect` while a tiled screen"
    refute_includes text, "this `sprite`"
  end

  def test_a_color_build_says_nothing_of_the_other_painted_screen
    [%i[plain tear_free], %i[tear_free plain]].each do |own, up|
      refute_includes said(own: own, up: up, console: :gbc), "The game loop can", "own #{own}"
    end
  end

  # A painted title, then tiles. +from+ says who draws: the game loop's routine, a tiled scene's, a
  # routine the setting up calls, or a line of the setting up.
  private def routine_game(from:, console: :gba)
    both = from == :title_and_setup
    sky = both && console == :gba # a Game Boy Color shows one background at a time
    VBlank.game("TITLEROUTINE", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      func(:paint) do
        fill_rect 0, 0, 16, 16, :blue
        pixel 40, 40, :blue
        blit :a, 60, 60
      end
      func(:raise_sky) { background :sky, tiles: :t, map: ["aa"] * 2 }
      screen :bitmap
      call :paint if both
      call :raise_sky if sky
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["aa"] * 2
      call :paint if from == :setup || both
      call :raise_sky if sky
      fill_rect 0, 0, 16, 16, :blue if from == :line
      state = 0
      scene(:room) { call :paint if from == :scene }
      game_loop do
        case state
        when 0 then call :room
        end
        call :paint if from == :loop
      end
    end
  end

  private def title_game(console: :gba)
    VBlank.game("TITLEDRAW", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      hero = sprite(:a, at: [100, 100])
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["aa"] * 2
      game_loop do
        hero.x += 1
        fill_rect 0, 0, 16, 16, :blue
      end
    end
  end

  def test_drawing_from_the_loop_over_a_tiled_screen_is_warned_of
    %i[plain tear_free].each do |own|
      assert_includes said(own: own, up: :tiled), "this `fill_rect` while a tiled screen", "own #{own}"
    end
  end

  # A game whose own screen is plain painted, with a tear-free scene, a tiled scene where +tiled+,
  # and +loop_lines+ and +scene_lines+ run in its game loop.
  private def drawing_game(loop_lines:, own: :plain, up: :tear_free)
    VBlank.game("LOOPVERB", consoles: %i[gba]) do
      screen(own == :tiled ? :tiled : :bitmap)
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      ("0".."9").each { |digit| image(:"digit_#{digit}", "#" => :red) { (["#" * 8] * 8).join("\n") } }
      font :numerals, pictures: ("0".."9").to_h { |digit| [digit, :"digit_#{digit}"] }
      tiles :t, "#" => :a
      func(:raise_field) { background :field, tiles: :t, map: ["##"] }
      sprite :ball, at: [20, 20], image: :a if loop_lines == :sprite
      state = 0
      scene(:up) do
        screen(up == :tiled ? :tiled : :bitmap, **(up == :tear_free ? { tear_free: true } : {}))
        sprite :ball, at: [20, 20], image: :a if loop_lines == :scene_sprite
      end
      game_loop do
        call({ 0 => :up }, number: state)
        state = 1 if pressed(:select)
        call :raise_field if loop_lines == :background
        blit [:a, :b], 8, 8, showing: state if loop_lines == :blit_showing
        draw_text "12", 40, 40, font: :numerals if loop_lines == :picture_text
        draw_number state, 60, 60, font: :numerals, digits: 2 if loop_lines == :picture_number
        draw_number 42, 60, 80, :red if loop_lines == :fixed_number
        draw_number state, 60, 100, :red if loop_lines == :number
        menu(:pick, at: [40, 80]) { |m| m.item("GO") { state = 1 } } if loop_lines == :menu
      end
    end
  end

  private def said_of(**settings)
    out = StringIO.new
    drawing_game(**settings).build_rom(console: :gba, out: out, err: out, profile: false)
    out.string.gsub(/\s+/, " ")
  end

  def test_each_line_is_named_by_the_verb_the_game_wrote_and_warned_of_one_time
    { sprite: "sprite", scene_sprite: "sprite", blit_showing: "blit", picture_text: "draw_text",
      picture_number: "draw_number", fixed_number: "draw_number", number: "draw_number",
      menu: "menu" }.each do |lines, verb|
      text = said_of(loop_lines: lines)

      assert_includes text, "this `#{verb}` while a tear-free screen", lines.to_s
      assert_equal 1, text.scan("The game loop can").length, "#{lines}: #{text}"
      assert_match(/\(at [^)]*#{File.basename(__FILE__)}:\d+\)/, text, "#{lines}: the line of the game")
    end
  end

  def test_a_background_line_of_a_painted_game_is_warned_of_one_time
    text = said_of(loop_lines: :background)

    assert_includes text, "this `background` line of :field while a tear-free screen"
    assert_equal 1, text.scan("The game loop can").length + text.scan("line of :field can run").length, text
    refute_includes said_of(loop_lines: :background, up: :tiled), "The game loop can"
  end

  def test_a_background_line_of_a_tiled_game_stays_with_the_other_warning
    text = said_of(loop_lines: :background, own: :tiled)

    assert_includes text, "The `background` line of :field can run while a painted screen is up"
    refute_includes text, "The game loop can"
  end

  # A sprite waits for a painted screen, so a tiled one is never painted over.
  def test_a_sprite_beside_a_tiled_screen_is_not_warned_of
    refute_includes said_of(loop_lines: :sprite, up: :tiled), "The game loop can"
  end

  # A game of a tiled room, scene 0, and two painted scenes, 1 and 2, whose loop draws under the
  # test +line+ names. With +press+, the loop picks the menu at a press, above the call.
  private def guarded_game(line, own: :plain, up: :plain, press: true)
    VBlank.game("LOOPGUARD", consoles: %i[gba]) do
      screen(own == :tiled ? :tiled : :bitmap)
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      ("0".."9").each { |digit| image(:"digit_#{digit}", "#" => :red) { (["#" * 8] * 8).join("\n") } }
      font :numerals, pictures: ("0".."9").to_h { |digit| [digit, :"digit_#{digit}"] }
      state = 0
      other = 0
      blink = false
      func(:leave) { state = 0 }
      scene(:room) { screen :tiled }
      scene(:menu) { screen :bitmap, **(up == :tear_free ? { tear_free: true } : {}) }
      scene(:over) { screen :bitmap }
      game_loop do
        state = 1 if pressed(:start) if press
        other += 1
        blink = !blink
        fill_rect 0, 0, 8, 8, :red if state == 1 if line == :above_call
        call({ 0 => :room, 1 => :menu, 2 => :over }, number: state)
        if line == :after_call
          fill_rect 0, 0, 8, 8, :red if state == 1
          blit :a, 40, 40 if 1 == state
        end
        if line == :words
          draw_text "HI", 80, 40, :red if state == 1
          draw_number other, 80, 60, :red, digits: 3 if state == 1
          draw_number other, 80, 80, font: :numerals, digits: 3 if state == 1
        end
        if line == :case
          case state
          when 1 then fill_rect 0, 0, 8, 8, :red
          when 2 then pixel 1, 1, :red
          end
        end
        if line == :case_two
          case state
          when 1, 2 then fill_rect 0, 0, 8, 8, :red
          end
        end
        if line == :test_inside && state == 1
          fill_rect 0, 0, 8, 8, :red if other > 3
          state = 0 if pressed(:b)
        end
        fill_rect 0, 0, 8, 8, :red if state == 1 && blink if line == :and
        fill_rect 0, 0, 8, 8, :red if blink && state == 1 && (state == 0 || state == 1) if line == :and_both
        fill_rect 0, 0, 8, 8, :red if state == 0 && blink if line == :and_tiled
        fill_rect 0, 0, 8, 8, :red if blink && other == 1 if line == :and_other
        fill_rect 0, 0, 8, 8, :red if other == 1 if line == :other_variable
        fill_rect 0, 0, 8, 8, :red if state == 0 if line == :tiled_scene
        fill_rect 0, 0, 8, 8, :red if state == 9 if line == :no_scene
        fill_rect 0, 0, 8, 8, :red unless state == 1 if line == :unless
        if line == :case_tiled
          case state
          when 0, 1 then fill_rect 0, 0, 8, 8, :red
          end
        end
        if line == :else
          case state
          when 1 then other = 0
          else fill_rect 0, 0, 8, 8, :red
          end
        end
        if line == :written_between
          state = 1 if pressed(:a)
          fill_rect 0, 0, 8, 8, :red if state == 1
        end
        if line == :routine_between
          call :leave if pressed(:b)
          fill_rect 0, 0, 8, 8, :red if state == 1
        end
      end
    end
  end

  private def guarded_said(line, **settings)
    out = StringIO.new
    guarded_game(line, **settings).build_rom(console: :gba, out: out, err: out, profile: false)
    out.string.gsub(/\s+/, " ")
  end

  def test_a_line_under_a_test_that_lets_only_scenes_that_show_it_through_is_not_warned_of
    [[:after_call, {}], [:words, {}], [:case, {}], [:case_two, {}], [:test_inside, {}],
     [:after_call, { own: :tiled }], [:case, { own: :tiled }], [:above_call, { press: false }],
     [:and, {}], [:and_both, {}]].each do |line, settings|
      refute_includes guarded_said(line, **settings), "The game loop can", "#{line} #{settings}"
    end
  end

  def test_a_test_that_does_not_keep_the_line_to_its_screen_is_warned_of
    [[:other_variable, {}], [:and_tiled, {}], [:and_other, {}], [:tiled_scene, {}], [:case_tiled, {}], [:else, {}], [:unless, {}], [:no_scene, {}],
     [:after_call, { up: :tear_free }]].each do |line, settings|
      assert_includes guarded_said(line, **settings), "The game loop can draw", "#{line} #{settings}"
    end
  end

  def test_a_number_the_loop_changes_between_the_call_and_the_test_is_warned_of
    %i[written_between routine_between above_call].each do |line|
      assert_includes guarded_said(line), "The game loop can draw", line.to_s
    end
  end

  def test_drawing_that_shows_is_not_warned_of
    [{ own: :plain, up: :tear_free, from: :scene }, { own: :tear_free, up: :plain, from: :scene },
     { own: :plain, up: :plain }, { own: :tear_free, up: :tear_free }, { own: :tiled, up: :plain },
     { own: :plain, up: :plain, console: :gbc }].each do |settings|
      refute_includes said(**settings), "The game loop can draw", settings.inspect
    end
  end
end
