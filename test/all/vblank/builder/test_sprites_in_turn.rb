# frozen_string_literal: true

require "test_helper"

# Sprites hidden and shown behind others that overlap them, on a painted screen. Each remembers the
# pixels of those behind it, so one hidden or shown by itself would leave a piece of one sprite in
# what another remembers, and on the picture for good once they part.
#
# Every game here is played three ways: with no layers, with layers in the order the sprites are
# declared in, and with layers in the opposite order. The green sprite is the back one each time.
class TestSpritesInTurn < Minitest::Test
  include SharedConstants

  PLACES = { green: [54, 53], white: [47, 55], red: [50, 50] }.freeze
  ENDS = { green: [100, 50], white: [100, 80], red: [100, 20] }.freeze
  WHOLE = 8 * 8
  # Where green and red overlap and white is not, and where green alone is.
  OVERLAP = [56, 54].freeze
  GREEN_ALONE = [60, 60].freeze

  # The order the sprites are declared in and the layers, back to front, for +colors+ back to front.
  private def ways(colors)
    { "no layers" => [colors, nil], "layers as declared" => [colors, colors],
      "layers the other way round" => [colors.reverse, colors] }
  end

  # +colors+ are the sprites, back to front. They leave one a pass from pass 8 on. The block is run
  # each pass, with the sprites by colour and the pass.
  private def blobs_program(declared, stack, &each_pass)
    VBlank.game("INTURN", consoles: [game_console]) do
      screen :bitmap
      layers(*stack) if stack
      declared.each { |color| image(:"blob_#{color}", "#" => color) { (["#" * 8] * 8).join("\n") } }
      clear_screen :black # with three sprites, the 4 colours a Color shows in a square
      blobs = declared.to_h do |color|
        [color, stack ? layer(color) { sprite :"blob_#{color}", at: PLACES[color] } : sprite(:"blob_#{color}", at: PLACES[color])]
      end
      pass = 0
      game_loop do
        pass += 1
        instance_exec(blobs, pass, &each_pass)
        blobs.each_with_index { |(color, blob), nth| blob.move_to(*ENDS[color]) if pass == 8 + nth }
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end

  # Play the game each way and hand the block what it played after so many passes, as a reader.
  private def played_each_way(colors, each_pass)
    ways(colors).each do |way, (declared, stack)|
      program = blobs_program(declared, stack, &each_pass)
      yield way, ->(passes) { game_player.run(program, frames: passes).screen }
    end
  end

  private def count(screen, color)
    want = Color.resolve(color)
    240.times.sum { |x| 160.times.count { |y| screen.pixel(x, y) == want } }
  end

  private def assert_shown(screen, wanted, told)
    wanted.each { |color, pixels| assert_equal pixels, count(screen, color), "pixels of #{color}, #{told}" }
  end

  private def assert_color(color, screen, at, told)
    assert_equal Color.resolve(color), screen.pixel(*at), told
  end

  def test_the_back_sprite_hidden_for_good_leaves_nothing_behind
    hide = proc { |blobs, pass| blobs[:green].hide if pass == 3 }
    played_each_way(%i[green red], hide) do |way, after|
      assert_shown after.call(12), { green: 0, red: WHOLE }, way
    end
  end

  def test_the_back_sprite_hidden_and_shown_on_a_later_pass_leaves_nothing_behind
    hide_and_show = proc do |blobs, pass|
      blobs[:green].hide if pass == 3
      blobs[:green].show if pass == 5
    end
    played_each_way(%i[green red], hide_and_show) do |way, after|
      assert_shown after.call(12), { green: WHOLE, red: WHOLE }, way
    end
  end

  # The hide and the show are each on the picture of the pass that says them.
  def test_the_front_sprite_stays_whole_as_the_back_one_goes_and_comes
    hide_and_show = proc do |blobs, pass|
      blobs[:green].hide if pass == 3
      blobs[:green].show if pass == 5
    end
    played_each_way(%i[green red], hide_and_show) do |way, after|
      { 2 => true, 3 => false, 4 => false, 5 => true, 6 => true }.each do |pass, shown|
        screen = after.call(pass)
        told = "#{way}, pass #{pass}"
        assert_shown screen, { red: WHOLE }, told
        assert_color :red, screen, OVERLAP, "the front one is on top, #{told}"
        assert_color(shown ? :green : :black, screen, GREEN_ALONE, "the back one #{shown ? "shows" : "is hidden"}, #{told}")
      end
    end
  end

  def test_the_back_sprite_hidden_and_shown_in_one_pass_stays_behind
    both = proc do |blobs, pass|
      if pass == 3
        blobs[:green].hide
        blobs[:green].show
      end
    end
    played_each_way(%i[green red], both) do |way, after|
      same_pass = after.call(3)
      assert_shown same_pass, { red: WHOLE }, "#{way}, on the pass"
      assert_color :green, same_pass, GREEN_ALONE, "the back one shows, #{way}"
      assert_shown after.call(12), { green: WHOLE, red: WHOLE }, way
    end
  end

  def test_the_middle_one_of_three_hidden_and_shown_leaves_nothing_behind
    hide_and_show = proc do |blobs, pass|
      blobs[:white].hide if pass == 3
      blobs[:white].show if pass == 5
    end
    played_each_way(%i[green white red], hide_and_show) do |way, after|
      before = after.call(2)
      assert_shown after.call(3), { white: 0, red: WHOLE }, "#{way}, hidden"
      again = after.call(5)
      %i[green white red].each { |color| assert_equal count(before, color), count(again, color), "#{color} again, #{way}" }
      assert_shown after.call(13), { green: WHOLE, white: WHOLE, red: WHOLE }, way
    end
  end

  # The front one touches the middle one and not the back one. The middle one has to come off as
  # the back one goes, so the front one, which remembers its pixels, does too.
  def test_a_sprite_that_touches_the_back_one_only_through_another_leaves_nothing_behind
    chain = proc do |blobs, pass|
      blobs[:green].move_to(40, 40) if pass == 1
      blobs[:white].move_to(46, 40) if pass == 1
      blobs[:red].move_to(52, 40) if pass == 1
      blobs[:green].hide if pass == 4
    end
    played_each_way(%i[green white red], chain) do |way, after|
      on_the_pass = after.call(4)
      assert_shown on_the_pass, { green: 0, white: WHOLE - 16, red: WHOLE }, "#{way}, on the pass"
      assert_shown after.call(13), { green: 0, white: WHOLE, red: WHOLE }, way
    end
  end

  # A move and a turn show at the next pass, as they do in a game that hides nothing.
  def test_a_front_sprite_moved_and_turned_as_the_back_one_hides_changes_at_the_next_pass
    program = VBlank.game("TURNLATER", consoles: [game_console]) do
      screen :bitmap
      image(:back, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:one, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:other, "#" => :white) { (["#" * 8] * 8).join("\n") }
      clear_screen :black
      back = sprite :back, at: [54, 53]
      front = sprite :front, at: [50, 50], facing: { left: :one, right: :other }
      pass = 0
      game_loop do
        pass += 1
        front.face :right if pass == 3
        front.x += 40 if pass == 3
        back.hide if pass == 3
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    on_the_pass = game_player.run(program, frames: 3).screen
    assert_shown on_the_pass, { green: 0, red: WHOLE, white: 0 }, "on the pass"
    assert_color :red, on_the_pass, [50, 50], "the front one is where it was"
    assert_shown game_player.run(program, frames: 4).screen, { green: 0, red: 0, white: WHOLE }, "a pass later"
  end

  # What the game paints over a sprite stays until the next pass, and a sprite hidden somewhere else
  # on the screen does not take it off sooner.
  def test_paint_over_a_front_sprite_stays_as_one_that_does_not_touch_it_hides
    program = VBlank.game("PAINTSTAYS", consoles: [game_console]) do
      screen :bitmap
      image(:back, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:front, "#" => :red) { (["#" * 8] * 8).join("\n") }
      clear_screen :black
      back = sprite :back, at: [20, 20]
      sprite :front, at: [50, 50]
      pass = 0
      game_loop do
        pass += 1
        fill_rect 52, 52, 4, 4, :white if pass == 3
        back.hide if pass == 3
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    assert_shown game_player.run(program, frames: 3).screen, { green: 0, white: 4 * 4 }, "on the pass"
  end

  # The back sprite is a scene's own, and the front one every scene shows.
  def test_a_scenes_sprite_hidden_and_shown_behind_one_every_scene_shows
    program = VBlank.game("INSCENE", consoles: [game_console]) do
      screen :bitmap
      layers :back, :front
      image(:green, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:red, "#" => :red) { (["#" * 8] * 8).join("\n") }
      clear_screen :black
      front = layer(:front) { sprite :red, at: [50, 50] }
      pass = 0
      mode = 0
      scene :only do
        back = layer(:back) { sprite :green, at: [54, 53] }
        back.hide if pass == 4
        back.show if pass == 6
        back.move_to(100, 50) if pass == 9
      end
      game_loop do
        pass += 1
        front.move_to(100, 20) if pass == 8
        case mode
        when 0 then call :only
        end
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    [4, 6].each { |pass| assert_shown game_player.run(program, frames: pass).screen, { red: WHOLE }, "pass #{pass}" }
    assert_shown game_player.run(program, frames: 13).screen, { green: WHOLE, red: WHOLE }, "apart"
  end

  # A sprite hidden while painting is held to an area is rubbed out inside it. One in front that
  # reaches out of the area is still whole, and still leaves nothing when it moves.
  def test_a_front_sprite_reaching_out_of_an_area_is_whole_as_one_inside_hides
    program = VBlank.game("INAREA", consoles: [game_console]) do
      screen :bitmap
      image(:green, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:red, "#" => :red) { (["#" * 8] * 8).join("\n") }
      clear_screen :black
      back = sprite :green, at: [50, 50]
      front = sprite :red, at: [54, 53]
      pass = 0
      game_loop do
        pass += 1
        inside(48, 48, 10, 10) { back.hide if pass == 3 }
        front.move_to(100, 20) if pass == 6
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    [3, 5, 9].each do |pass|
      assert_shown game_player.run(program, frames: pass).screen, { green: 0, red: WHOLE }, "pass #{pass}"
    end
  end
end
