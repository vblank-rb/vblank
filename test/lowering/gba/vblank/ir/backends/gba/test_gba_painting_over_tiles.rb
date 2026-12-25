# frozen_string_literal: true

require "test_helper"

# A painted screen keeps its picture in the video memory a tiled one keeps its tile pictures and
# maps in. So what the game loop draws is left out while a scene has a tiled screen up, rather than
# written over the tiles. The interpreter shows that drawing over the tiles, which a tiled screen
# cannot, so these read the cartridge alone.
class TestGBAPaintingOverTiles < Minitest::Test
  VBlank::Testing::InRactors.share_constants(self)

  def test_each_way_the_loop_draws_leaves_the_tile_pictures_whole
    %i[fill clear repeated blit words number run].each do |drawing|
      assert_equal 240 * 160, pixels_of(loop_game(drawing, up: :tiled), :red), drawing.to_s
    end
  end

  def test_the_same_drawing_shows_while_a_painted_screen_is_up
    %i[fill clear repeated blit words number run].each do |drawing|
      assert_operator pixels_of(loop_game(drawing, up: :plain), :blue), :>, 0, drawing.to_s
    end
  end

  def test_the_drawing_shows_again_when_the_painted_screen_is_back
    assert_operator pixels_of(loop_game(:fill, up: :tiled, back_at: 10), :blue), :>, 0
  end

  # The same with no scenes: a painted title, then tiles, so the game loop runs on the tiles.
  def test_the_loop_after_a_painted_title_leaves_the_tile_pictures_whole
    assert_equal 240 * 160, pixels_of(title_then_tiles_game, :red)
  end

  # The same drawn by a routine: one the loop calls, one the title calls too, and one only the
  # setting up calls after the screen has changed. Then lines of the setting up.
  def test_painting_after_a_painted_title_leaves_the_tile_pictures_whole
    %i[loop title_and_loop setup title_and_setup line].each do |from|
      %i[plain tear_free].each do |title|
        game = routine_game(from: from, title: title)

        assert_equal 240 * 160, pixels_of(game, :red), "#{from} after a #{title} title"
      end
    end
  end

  def test_a_routine_the_title_and_the_loop_call_paints_the_title
    %i[plain tear_free].each do |title|
      game = routine_game(from: :title_and_loop, title: title)

      assert_equal 240 * 160, pixels_of(game, :blue, frames: 10), "#{title} title"
    end
  end

  def test_a_background_in_a_routine_the_title_and_the_setting_up_on_tiles_call_shows_on_the_tiles
    %i[plain tear_free].each do |title|
      assert_equal 240 * 160, pixels_of(field_routine_game(title: title), :red), "#{title} title"
    end
  end

  private def field_routine_game(title:)
    VBlank.game("GBAFIELDTWICE", consoles: %i[gba]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "#" => :a
      func(:raise_field) { background :field, tiles: :t, map: ["#" * 30] * 20 }
      screen :bitmap, tear_free: title == :tear_free
      call :raise_field
      20.times { wait_vblank }
      screen :tiled
      call :raise_field
      game_loop {}
    end
  end

  private def routine_game(from:, title:)
    VBlank.game("GBAROUTINE", consoles: %i[gba]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:dot, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "#" => :a
      func(:paint) do
        fill_rect 0, 0, 240, 160, :blue
        pixel 40, 40, :blue
        blit :dot, 60, 60
      end
      screen :bitmap, tear_free: title == :tear_free
      call :paint if %i[title_and_loop title_and_setup].include?(from)
      20.times { wait_vblank }
      screen :tiled
      background :field, tiles: :t, map: ["#" * 30] * 20
      call :paint if %i[setup title_and_setup].include?(from)
      fill_rect 0, 0, 240, 160, :green if from == :line
      game_loop { call :paint if %i[loop title_and_loop].include?(from) }
    end
  end

  # The loop's own line, in a colour the painted screen never draws.
  def test_the_loop_after_a_tear_free_title_builds_and_leaves_the_tile_pictures_whole
    assert_equal 240 * 160, pixels_of(title_then_tiles_game(tear_free: true), :red)
  end

  private def title_then_tiles_game(tear_free: false)
    VBlank.game("GBATITLETILES", consoles: %i[gba]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "#" => :a
      screen :bitmap, tear_free: tear_free
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["#" * 30] * 20
      game_loop { fill_rect 0, 0, 240, 160, :blue }
    end
  end

  # A plain painted game whose loop draws in blue, with a scene of an +up+ screen: a tiled one is
  # covered with red tiles. The scene gives way to one of the game's own screen at pass +back_at+.
  private def loop_game(drawing, up:, back_at: 1000)
    VBlank.game("GBAOVERTILES", consoles: %i[gba]) do
      screen :bitmap
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:dot, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      ("0".."9").each { |digit| image(:"digit_#{digit}", "#" => :blue) { (["#" * 8] * 8).join("\n") } }
      font :numerals, pictures: ("0".."9").to_h { |digit| [digit, :"digit_#{digit}"] }
      tiles :t, "#" => :a
      state = 0
      tick = 0
      scene(:up) do
        screen(up == :tiled ? :tiled : :bitmap)
        background :field, tiles: :t, map: ["#" * 30] * 20 if up == :tiled
      end
      scene(:own) { screen :bitmap }
      game_loop do
        tick += 1
        state = 1 if tick >= back_at
        call({ 0 => :up, 1 => :own }, number: state)
        fill_rect 0, 0, 240, 160, :blue if drawing == :fill
        clear_screen :blue if drawing == :clear
        repeat(20) { |i| fill_rect 0, i * 8, 240, 8, :blue } if drawing == :repeated
        blit :dot, tick & 63, 40 if drawing == :blit
        draw_text "HELLO", 40, 40, :blue if drawing == :words
        draw_number tick, 40, 40, font: :numerals, digits: 3 if drawing == :number
        if drawing == :run
          fill_rect 0, 0, 240, 40, :blue
          pixel tick & 63, 100, :blue
          fill_rect 0, 80, 240, 40, :blue
        end
      end
    end
  end

  private def pixels_of(game, color, frames: 30)
    wanted = Color.resolve(color)
    said = StringIO.new
    reader = VBlank::Diagnostics::Verifier.new(game.build_rom(out: said, err: said, profile: false), frames: frames)
    (0...160).sum { |y| (0...240).count { |x| reader.pixel_gba(x, y) == wanted } }
  end
end
