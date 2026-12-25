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
      picture_number: "draw_number", menu: "menu" }.each do |lines, verb|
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

  def test_drawing_that_shows_is_not_warned_of
    [{ own: :plain, up: :tear_free, from: :scene }, { own: :tear_free, up: :plain, from: :scene },
     { own: :plain, up: :plain }, { own: :tear_free, up: :tear_free }, { own: :tiled, up: :plain },
     { own: :plain, up: :plain, console: :gbc }].each do |settings|
      refute_includes said(**settings), "The game loop can draw", settings.inspect
    end
  end
end
