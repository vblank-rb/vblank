# frozen_string_literal: true

require "test_helper"
require "scene_tile_set_games"

# Which PlayStation builds copy a scene's tiles in as it starts, and what is said of a game whose
# tiles cannot fit that way either.
class TestPS1SceneTiles < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # Frames enough for every change of scene in SceneTileSetGames.three_scenes, the last at its
  # twelfth pass.
  FRAMES = 40

  # The most picture lines a copy of 900 tiles may take. It keeps well inside this in the 16-word
  # blocks psx-spx gives for the graphics chip (DMA Channels), and a word a block takes about five
  # times as long.
  MOST_COPY_LINES = 30

  # A game whose tiles all fit at once copies them at power-on and carries none of the copying.
  def test_a_game_whose_tiles_fit_together_copies_no_scene_in
    refute build(SceneTileSetGames.three_scenes(each: 500)).built.code.key?("rt_scene_tiles")
    assert build(SceneTileSetGames.three_scenes(each: 900)).built.code.key?("rt_scene_tiles")
  end

  # :sea has the most tiles of its own, :land sharing a few of its with the background every
  # screen shows, so it is the one named.
  def test_a_scene_whose_own_tiles_do_not_fit_is_refused_by_name
    error = assert_raises(PS1::LoweringError) { build(SceneTileSetGames.three_scenes(each: 1600)) }

    assert_match(/the scene :sea/, error.message)
    assert_match(/fewer different tiles/, error.message)
  end

  def test_scenes_picked_by_two_variables_cannot_take_turns
    program = SceneTileSetGames.two_scenes(land: 900, sea: 900, variables: 2)
    error = assert_raises(PS1::LoweringError) { build(program) }

    assert_match(/`first` and `second`/, error.message)
    assert_match(/one variable/, error.message)
  end

  # The pictures are what do not fit, and copying each scene's few tiles in does not change that,
  # so the refusal is of the pictures, however the scenes are picked.
  def test_a_game_whose_pictures_do_not_fit_is_told_of_its_pictures
    [1, 2].each do |variables|
      program = SceneTileSetGames.two_scenes(land: 3, sea: 5, pictures: 14, variables: variables)
      error = assert_raises(PS1::TextureMemory::Full) { build(program) }

      assert_match(/pictures and words/, error.message)
      refute_match(/scene/, error.message)
    end
  end

  def test_tiles_every_screen_shows_that_do_not_fit_are_named
    error = assert_raises(PS1::TextureMemory::Full) { build(SceneTileSetGames.two_scenes(land: 3, sea: 5, sky: 1900)) }

    assert_match(/backgrounds that every screen shows/, error.message)
    refute_match(/in that scene/, error.message)
  end

  # :land's tiles stay in while :title, which has none of its own, is shown, so the way back copies
  # nothing. :land at the start, :sea, and :land again after :sea are the three copies.
  def test_a_scene_whose_tiles_are_still_in_is_not_copied_again
    assert_equal 3, copy_lines(SceneTileSetGames.three_scenes(each: 900)).length
  end

  def test_a_scenes_tiles_are_copied_in_few_lines
    longest = copy_lines(SceneTileSetGames.three_scenes(each: 900)).max

    assert_operator longest, :<=, MOST_COPY_LINES, "a copy took #{longest.round} picture lines"
  end

  # The picture lines each copy of a scene's tiles takes in +program+'s PlayStation build, in the
  # order made, over FRAMES frames.
  private def copy_lines(program)
    rom = build(program)
    places = %w[rt_scene_tiles rt_scene_tiles_end].map { |name| rom.built.code.fetch(name) & 0x1FFF_FFFF }
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "scenes.exe") do |core|
      core.watch_arrivals(places)
      FRAMES.times { core.run_frame }
      core.take_arrivals.last.each_slice(2).map do |(_, started), (_, ended)|
        (ended - started).fdiv(VBlank::Diagnostics::PS1Profiler::LINE_CYCLES)
      end
    end
  end

  private def build(program) = PS1.new.build(program)
end
