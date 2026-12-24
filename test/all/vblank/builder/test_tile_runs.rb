# frozen_string_literal: true

require "test_helper"
require "differential"
require "stringio"

# Tiles whose pixels come from a list the game owns — `tiles :box, from: list, count: n`.
#
# Every other tile a game has is a picture fixed while the cartridge is built. These are the
# ones a game paints as it runs: a name, a count, a message typed a letter at a time, a meter,
# a map drawn from where the player has been. The game writes the pixels into a list and says
# `changed`; the list shows on the next frame.
#
# The list holds the pixels the way the console does: each byte is two pixels, the left one in
# the low four bits, and each of those four bits is a place in the run's colour list — 0 is
# see-through. A tile is 8 rows of 4 bytes, so 32 bytes, and tile 2 starts at byte 32.
class TestTileRuns < Minitest::Test
  RED = VBlank::Graphics::Color.resolve(:red)
  WHITE = VBlank::Graphics::Color.resolve(:white)

  private def pixel(prog, frames, x, y) = game_player.run(prog, frames: frames).screen.pixel(x, y)

  # A scene that takes over again puts its run up from the list as it is then — the scene in
  # between used the same video memory, so the list is the only place the pixels still are.
  # Here the pixel is drawn and shown in the first visit, wiped from the list (unannounced)
  # in the second scene, and gone when the first comes back.
  private def scene_game
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, [:transparent, :white]
      canvas = list :canvas, capacity: 64, width: :byte
      repeat(64) { canvas.push 0 }
      state = 0
      frame = 0
      scene(:talking) do
        box = tiles :box, from: canvas, count: 2, colors: :ink
        background :front, tiles: :box, map: [[1, 2]]
        if frame == 2
          canvas[0] = 0x01
          box.changed
        end
        state = 1 if frame == 5
      end
      scene(:walking) do
        canvas[0] = 0x00 if frame == 7
        state = 0 if frame == 9
      end
      game_loop do
        frame += 1
        call({ 0 => :talking, 1 => :walking }, number: state)
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_scene_taking_over_again_shows_its_list_as_it_is_then
    assert_equal WHITE, pixel(scene_game, 4, 0, 0), "shown in the first visit"
    assert_equal 0, pixel(scene_game, 13, 0, 0), "back again, it shows the list as it is now"
  end

  def test_the_console_agrees_on_what_a_scene_shows_as_it_takes_over_again
    [4, 13].each { |frames| assert_backends_agree(scene_game, frames: frames) }
  end

  # The list declared inside the scene that shows it. The scene puts its run up as it takes
  # over, which is before the scene's own lines have run once — so the list has to be there
  # already, empty, the way every list is from power-on.
  private def list_in_scene_game
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, [:transparent, :white]
      frame = 0
      scene(:talking) do
        canvas = list :canvas, capacity: 64, width: :byte
        repeat(64) { canvas.push 0 }
        box = tiles :box, from: canvas, count: 2, colors: :ink
        background :front, tiles: :box, map: [[1, 2]]
        if frame == 2
          canvas[0] = 0x01
          box.changed
        end
      end
      state = 0
      game_loop do
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        frame += 1
        call({ 0 => :talking }, number: state)
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_list_declared_inside_the_scene_that_shows_it
    prog = list_in_scene_game
    assert_equal WHITE, pixel(prog, 5, 0, 0)
    assert_backends_agree(prog, frames: 5)
  end

  # A scene that does not show the box can still say it changed — the dialogue was updated
  # while the player is on a road — and the box is not on that screen, so nothing is drawn.
  # The road's own floor sits where the box sits in the house, so a copy that went there
  # anyway would paint the box's pixels over the road.
  def test_a_scene_that_does_not_show_the_box_is_left_alone_when_it_changes
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, [:transparent, :white]
      image(:red_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      canvas = list :canvas, capacity: 64, width: :byte
      repeat(64) { canvas.push 0 } # see-through, unlike every pixel of the road's floor
      box = tiles :box, from: canvas, count: 2, colors: :ink
      state = 0
      frame = 0
      scene(:house) do
        background :house_box, tiles: :box, map: [[1, 2]]
        state = 1 if frame == 3
      end
      scene(:road) do
        tiles :road, "#" => :red_tile
        background :road, tiles: :road, map: ["##"]
        box.changed
      end
      game_loop do
        frame += 1
        call({ 0 => :house, 1 => :road }, number: state)
      end
    end
    b.finalize_program

    assert_equal RED, pixel(b.program, 8, 0, 0), "the road shows its own floor"
    assert_backends_agree(b.program, frames: 8)
  end

  include Differential

  # A background walking between areas whose first area shows the run: painted, walked away from
  # and back to, it shows the list as it was when last told changed.
  private def walking_run_game
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, %i[transparent white]
      image(:red_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      canvas = list :canvas, capacity: 64, width: :byte
      repeat(64) { canvas.push 0 }
      box = tiles :box, from: canvas, count: 2, colors: :ink
      tiles :road, "#" => :red_tile
      ground = background :ground, tiles: { house: :box, road: :road },
                                   map: { house: { inside: [[1, 2]] }, road: { outside: ["##"] } }
      frame = 0
      game_loop do
        frame += 1
        if frame == 2
          canvas[0] = 0x01
          box.changed
        end
        ground.show_map :outside if frame == 4
        ground.show_map :inside if frame == 7
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_run_on_a_background_walking_between_areas_keeps_its_picture
    assert_equal RED, pixel(walking_run_game, 6, 0, 0), "the road"
    assert_equal WHITE, pixel(walking_run_game, 10, 0, 0), "the house again, as painted"
  end

  def test_the_console_agrees_on_a_run_walked_away_from_and_back_to
    assert_backends_agree(walking_run_game, frames: 10, name: "RUNWALK")
  end

  # Every byte of both tiles gets a different pattern of places from a four-colour list, so a
  # copy that landed a tile late, a byte off, or with its two pixels swapped draws a different
  # picture somewhere — and the whole screen is compared, console against interpreter.
  private def patterned_game
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, %i[transparent white red blue]
      canvas = list :canvas, capacity: 64, width: :byte
      repeat(64) { |i| canvas.push((i * 7) & 0xFF) }
      box = tiles :box, from: canvas, count: 2, colors: :ink
      background :front, tiles: :box, map: [[1, 2], [2, 1]]
      game_loop { box.changed }
    end
    b.finalize_program
    b.program
  end

  def test_the_console_paints_the_same_tiles_as_the_interpreter
    oracle, console = backend_pictures(patterned_game, frames: 4)

    assert_equal [WHITE, RED, VBlank::Graphics::Color.resolve(:blue)].sort,
                 (oracle.uniq - [0]).sort, "the pattern draws all three colours, so the comparison means something"
    assert_empty mismatched_pixels(oracle, console), "the console paints the run as the interpreter does"
  end

  # A run given a list by name whose first place is a colour, beside a drawn tile of that list and
  # drawn with another list: place 0 is see-through in both tiles, and every other place takes the
  # other list's colour. The Color keeps a background's tiles in lists of its own, and its
  # cartridge is held to the interpreter here.
  private def run_beside_a_tile_of_its_named_list
    b = Builder.new
    b.instance_eval do
      screen :tiled, backdrop: :blue
      colors :ink, %i[red white green]
      colors :other, %i[red yellow cyan]
      image :plain, width: 8, height: 8, colors: :ink, places: Array.new(64) { |at| at.even? ? 2 : 0 }
      canvas = list :canvas, capacity: 32, width: :byte, full_of: 0x10
      box = tiles :box, from: canvas, count: 1, colors: :ink, 2 => :plain
      front = background :front, tiles: :box, map: [[1, 2]]
      front.draw_with :other
      game_loop { box.changed }
    end
    b.finalize_program
    b.program
  end

  def test_a_run_of_a_named_list_whose_first_place_is_a_colour_is_drawn_with_another_list
    program = run_beside_a_tile_of_its_named_list
    picture = game_player.run(program, frames: 4).screen
    blue = VBlank::Graphics::Color.resolve(:blue)

    assert_equal [blue, VBlank::Graphics::Color.resolve(:yellow)], [picture.pixel(0, 0), picture.pixel(1, 0)], "the run"
    assert_equal [VBlank::Graphics::Color.resolve(:cyan), blue], [picture.pixel(8, 0), picture.pixel(9, 0)], "the drawn tile"
    oracle, console = backend_pictures(program, frames: 4)
    assert_empty mismatched_pixels(oracle, console)
  end

  # --- a sprite's picture from a list ---

  # A painted picture given a list by name whose first place is a colour holds that list as every
  # other picture drawn from it does: place 0 see-through. So a sprite showing it beside a picture
  # of that list, drawn with another list, is told what is really wrong: a painted picture is the
  # whole of its sprite.
  def test_a_painted_picture_beside_a_picture_of_its_named_list_is_told_it_must_be_alone
    told = StringIO.new
    assert_raises(VBlank::ROMError) do
      VBlank.build("PAINTED", console: :gba, out: StringIO.new, err: told) do
        screen :tiled
        colors :ink, %i[red white blue]
        colors :other, %i[red yellow cyan]
        canvas = list :canvas, capacity: 32, width: :byte, full_of: 0x11
        painted = image :painted, from: canvas, width: 8, height: 8, colors: :ink
        image :plain, width: 8, height: 8, colors: :ink, places: Array.new(64, 2)
        hero = sprite :hero, at: [40, 20], frames: %i[painted plain], rate: 2
        hero.draw_with :other
        game_loop { painted.changed }
      end
    end

    assert_match(/must be the only picture of its sprite/, told.string)
  end

  # A 16x8 picture is two tiles side by side, so its list is 64 bytes, the left tile first —
  # the order the console keeps a sprite's tiles in. +body+ runs each pass with the list, the
  # picture's handle and a frame counter.
  private def tag_game(&body)
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, [:transparent, :white]
      canvas = list :canvas, capacity: 64, width: :byte
      repeat(64) { canvas.push 0 }
      tag = image :tag, from: canvas, width: 16, height: 8, colors: :ink
      sprite :tag, at: [40, 20]
      frame = 0
      game_loop do
        frame += 1
        instance_exec(canvas, tag, frame, &body)
      end
    end
    b.finalize_program
    b.program
  end

  # A 16x32 picture is eight tiles, two to a row. On a Color told its sprite pieces are 8x16, each
  # tile still comes from its place in the list: the one at the second row's right is the lower
  # half of a tall piece, and the third row's left is the upper half of the next.
  def test_a_painted_sprite_of_tall_pieces_shows_each_tile_from_its_place_in_the_list
    b = Builder.new(options: VBlank::Cartridge::Options.new(sprite_piece_size: { gbc: [8, 16] }))
    b.instance_eval do
      screen :tiled
      colors :ink, [:transparent, :white]
      canvas = list :canvas, capacity: 256, width: :byte
      repeat(256) { canvas.push 0 }
      tag = image :tag, from: canvas, width: 16, height: 32, colors: :ink
      sprite :tag, at: [40, 20]
      frame = 0
      game_loop do
        frame += 1
        if frame == 2
          canvas[32 * 3] = 0x01 # the second row's right tile, its top-left pixel
          canvas[32 * 4] = 0x01 # the third row's left tile
          tag.changed
        end
      end
    end
    b.finalize_program

    assert_equal WHITE, pixel(b.program, 4, 48, 28), "the second row's right tile"
    assert_equal WHITE, pixel(b.program, 4, 40, 36), "the third row's left tile"
    refute_equal WHITE, pixel(b.program, 4, 40, 28), "nothing in the second row's left"
  end

  # A scene class's parts: the list a sprite's picture is painted from, declared in its `initialize` too.
  def test_a_painted_sprite_whose_list_a_scene_class_declares
    program = VBlank.game("TAGS", consoles: [game_console]) do
      screen :tiled
      colors :ink, [:transparent, :white]
      shown = scene TagScene
      game_loop { shown.update }
    end.program

    assert_equal WHITE, pixel(program, 4, 40, 20)
  end

  def test_a_sprite_shows_its_lists_pixels_on_the_frame_after_changed
    prog = tag_game do |canvas, tag, frame|
      if frame == 3
        canvas[32] = 0x01 # the second tile's top-left pixel: 8 across from the sprite's corner
        tag.changed
      end
    end

    shows_on = 3 + framework_drawing_lag
    refute_equal WHITE, pixel(prog, shows_on - 1, 48, 20), "not before the gap's copy"
    assert_equal WHITE, pixel(prog, shows_on, 48, 20), "with the gap's copy, the same as tiles a background shows"
  end

  # A game that says `changed now: true` has the list copied where it said so, inside the
  # frame's own work, the way a cartridge that writes straight into video memory does: the
  # picture shows on the frame it was painted.
  private def tag_changed_now_game
    tag_game do |canvas, tag, frame|
      if frame == 3
        canvas[32] = 0x01
        tag.changed now: true
      end
    end
  end

  def test_a_sprite_changed_now_shows_its_lists_pixels_on_that_frame
    prog = tag_changed_now_game

    refute_equal WHITE, pixel(prog, 2, 48, 20), "not before it was written"
    assert_equal WHITE, pixel(prog, 3, 48, 20), "on the frame it was written"
  end

  def test_the_console_agrees_on_when_a_picture_changed_now_shows
    [2, 3, 4].each { |frames| assert_backends_agree(tag_changed_now_game, frames: frames) }
  end

  # The case it is for: a button read, a letter painted and the sprite moved, all in one pass.
  # The letter is in that pass's picture; the sprite still stands where it was, since where a
  # sprite stands is settled in the gap, and moves on the frame after — as on the cartridge
  # the Minish Cap port was measured against, where the letter is written straight into video
  # memory and the sprite table goes out at the next frame.
  # A sprite drawn with another list of colours shows a painted picture on the same frame as one
  # that is not: the list is chosen as the sprites are placed, and its colours are found for the
  # picture as it stands when it is painted.
  def test_a_letter_typed_on_a_sprite_drawn_with_another_list_shows_on_that_frame
    plain = letter_typed_on_frame_three(other_list: false)
    listed = letter_typed_on_frame_three(other_list: true)
    first_white = lambda do |program|
      (1..6).find { |frames| game_player.run(program, frames: frames).screen.pixel(40, 20) == WHITE }
    end

    assert_equal first_white.call(plain), first_white.call(listed)
    [3, 4].each { |frames| assert_backends_agree(listed, frames: frames) }
  end

  private def letter_typed_on_frame_three(other_list:)
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, %i[transparent white]
      colors :other_ink, %i[transparent white]
      canvas = list :canvas, capacity: 32, width: :byte, full_of: 0
      letter = image :letter, from: canvas, width: 8, height: 8, colors: :ink
      tag = sprite :letter, at: [40, 20]
      frame = 0
      game_loop do
        tag.draw_with :other_ink if other_list
        frame += 1
        if frame == 3
          canvas[0] = 0x01
          letter.changed now: true
        end
      end
    end
    b.finalize_program
    b.program
  end

  # A sprite told to draw with other colours shows its picture on the frame it was painted, as one
  # that is not: what its colours are worked out from is the picture as it now stands.
  private def letter_game(other_ink:)
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, [:transparent, :white]
      colors :other_ink, [:transparent, :white]
      canvas = list :canvas, capacity: 32, width: :byte, full_of: 0
      letter = image :letter, from: canvas, width: 8, height: 8, colors: :ink
      tag = sprite :letter, at: [40, 20]
      frame = 0
      game_loop do
        tag.draw_with :other_ink if other_ink
        frame += 1
        if frame == 3
          canvas[0] = 0x01
          letter.changed now: true
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def first_frame_showing_the_letter(program)
    (1..8).find { |frames| game_player.run(program, frames: frames).screen.pixel(40, 20) == 0x7FFF }
  end

  def test_a_letter_shows_on_its_frame_on_a_sprite_drawn_with_other_colours
    plain = first_frame_showing_the_letter(letter_game(other_ink: false))

    refute_nil plain
    assert_equal plain, first_frame_showing_the_letter(letter_game(other_ink: true))
  end

  def test_a_letter_typed_on_a_press_shows_before_the_sprite_moves
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, [:transparent, :white]
      canvas = list :canvas, capacity: 32, width: :byte, full_of: 0
      letter = image :letter, from: canvas, width: 8, height: 8, colors: :ink
      tag = sprite :letter, at: [40, 20]
      game_loop do
        if pressed(:a)
          canvas[0] = 0x01
          letter.changed now: true
          tag.move_to 80, 20
        end
      end
    end
    b.finalize_program
    shown = ->(frames) { game_player.hold(:a).run(b.program, frames: frames).screen }
    # On the Color the sprite is placed at the end of the pass, so it moves on the letter's own
    # frame (Testing#framework_drawing_lag).
    lag = framework_drawing_lag
    stood = lag == 1 ? 40 : 80

    typed = (1..4).find { |frames| shown.call(frames).pixel(stood, 20) == WHITE }
    refute_nil typed, "the letter shows where the sprite stood"
    assert_equal WHITE, shown.call(typed + lag).pixel(80, 20), "and the sprite moves on the next frame"
    [typed, typed + 1].each { |frames| assert_backends_agree(b.program, frames: frames, keys: [:a]) }
  end

  # Said now and then said plainly in the same pass, each keeps its own timing: the first
  # pixel shows on this frame, and the one written after it with the gap's copy, which is the same
  # frame on a console that places its picture before the wait.
  private def tag_changed_now_then_later_game
    tag_game do |canvas, tag, frame|
      if frame == 3
        canvas[32] = 0x01
        tag.changed now: true
        canvas[0] = 0x01
        tag.changed
      end
    end
  end

  def test_a_plain_changed_after_a_changed_now_still_copies_in_the_gap
    prog = tag_changed_now_then_later_game

    gap = 3 + framework_drawing_lag
    assert_equal WHITE, pixel(prog, 3, 48, 20), "the first pixel, at once"
    assert_equal 0, pixel(prog, gap - 1, 40, 20), "not the second before the gap's copy"
    assert_equal [WHITE, WHITE], [pixel(prog, gap, 48, 20), pixel(prog, gap, 40, 20)], "both, with the gap's copy"
    [3, 4].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  # Tiles a background shows, changed now, show on that frame too.
  def test_tiles_changed_now_show_on_that_frame
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, [:transparent, :white]
      canvas = list :canvas, capacity: 64, width: :byte
      repeat(64) { canvas.push 0 }
      box = tiles :box, from: canvas, count: 2, colors: :ink
      background :front, tiles: :box, map: [[1, 2]]
      frame = 0
      game_loop do
        frame += 1
        if frame == 3
          canvas[32] = 0x01
          box.changed now: true
        end
      end
    end
    b.finalize_program

    assert_equal [0, WHITE], [pixel(b.program, 2, 8, 0), pixel(b.program, 3, 8, 0)]
    [2, 3, 4].each { |frames| assert_backends_agree(b.program, frames: frames) }
  end

  def test_the_console_agrees_on_a_sprites_painted_picture_and_when_it_shows
    prog = tag_game do |canvas, tag, frame|
      if frame == 3
        repeat(64) { |i| canvas[i] = (i * 7) & 0xFF }
        tag.changed
      end
    end
    oracle, console = backend_pictures(prog, frames: 5)

    assert_includes oracle, WHITE, "the pattern shows, so the comparison means something"
    assert_empty mismatched_pixels(oracle, console)
    [3, 4].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  # The sprite side of a scene coming back: its painted picture goes up from the list as it is
  # then, so a pixel wiped from the list while the scene was away is gone on return.
  private def tag_scene_game
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, [:transparent, :white]
      canvas = list :canvas, capacity: 32, width: :byte
      repeat(32) { canvas.push 0 }
      state = 0
      frame = 0
      scene(:talking) do
        tag = image :tag, from: canvas, width: 8, height: 8, colors: :ink
        sprite :tag, at: [0, 0]
        if frame == 2
          canvas[0] = 0x01
          tag.changed
        end
        state = 1 if frame == 5
      end
      scene(:walking) do
        canvas[0] = 0x00 if frame == 7
        state = 0 if frame == 9
      end
      game_loop do
        frame += 1
        call({ 0 => :talking, 1 => :walking }, number: state)
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_painted_sprite_back_with_its_scene_shows_its_list_as_it_is_then
    assert_equal WHITE, pixel(tag_scene_game, 4, 0, 0)
    assert_equal 0, pixel(tag_scene_game, 13, 0, 0)
    [4, 13].each { |frames| assert_backends_agree(tag_scene_game, frames: frames) }
  end

  # One name tag shown by a sprite in two scenes, the second of which has a sprite picture of
  # its own declared first — so the scenes' sprite art lays out differently, and the tag has to
  # show in each and its pixels survive the trip.
  private def shared_tag_game
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, [:transparent, :white]
      image(:coin, "#" => :red) { (["#" * 8] * 8).join("\n") }
      canvas = list :canvas, capacity: 32, width: :byte
      repeat(32) { canvas.push 0 }
      tag = image :tag, from: canvas, width: 8, height: 8, colors: :ink
      state = 0
      frame = 0
      scene(:house) do
        sprite :tag, at: [0, 0]
        if frame == 2
          canvas[0] = 0x01
          tag.changed
        end
        state = 1 if frame == 5
      end
      scene(:shop) do
        sprite :coin, at: [40, 40]
        sprite :tag, at: [0, 0]
        if frame == 8
          canvas[1] = 0x10
          tag.changed
        end
        state = 0 if frame == 11
      end
      game_loop do
        frame += 1
        call({ 0 => :house, 1 => :shop }, number: state)
      end
    end
    b.finalize_program
    b.program
  end

  def test_one_painted_picture_in_two_scenes_shows_its_list_in_each
    prog = shared_tag_game

    assert_equal WHITE, pixel(prog, 4, 0, 0), "painted in the house, shown there"
    assert_equal WHITE, pixel(prog, 7, 0, 0), "the shop puts the tag up from the list as it is"
    assert_equal RED, pixel(prog, 7, 40, 40), "and its own coin beside it"
    assert_equal WHITE, pixel(prog, 10, 3, 0), "painted in the shop, shown there"
    assert_equal WHITE, pixel(prog, 14, 3, 0), "and back in the house"
    [4, 7, 10, 14].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  # Three save slots, each with a name tag of its own: three lists, three pictures.
  private def three_tags
    b = Builder.new
    b.instance_eval do
      screen :tiled
      colors :ink, %i[transparent white red blue]
      tags = (0..2).map do |slot|
        canvas = list :"name_#{slot}", capacity: 32, width: :byte
        repeat(32) { canvas.push slot + 1 } # every left pixel is place slot + 1
        tag = image :"tag_#{slot}", from: canvas, width: 8, height: 8, colors: :ink
        sprite :"tag_#{slot}", at: [slot * 10, 0]
        tag
      end
      game_loop { tags.each(&:changed) }
    end
    b.finalize_program
    b.program
  end

  def test_three_sprites_each_show_their_own_list
    shown = (0..2).map { |slot| pixel(three_tags, 3, slot * 10, 0) }

    assert_equal [WHITE, RED, VBlank::Graphics::Color.resolve(:blue)], shown
  end

  def test_the_console_shows_each_sprites_own_list_too
    assert_backends_agree(three_tags, frames: 3)
  end

  private def refusal(screen_kind: :tiled, &block)
    assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen screen_kind
        colors :ink, [:transparent, :white]
        instance_eval(&block)
      end
    end.message
  end

  def test_mistakes_are_friendly_errors
    assert_match(/use `pixel` or `blit`/,
                 refusal(screen_kind: :bitmap) { tiles :box, from: list(:c, capacity: 64, width: :byte), count: 2, colors: :ink })
    assert_match(/`count:`/, refusal { tiles :box, from: list(:c, capacity: 64, width: :byte), count: 0, colors: :ink })
    assert_match(/must hold bytes/, refusal { tiles :box, from: list(:c, capacity: 64), count: 2, colors: :ink })
    message = refusal { tiles :box, from: list(:c, capacity: 40, width: :byte), count: 2, colors: :ink }
    assert_match(/needs a capacity of 64/, message)
    assert_match(/It has 40/, message)
    assert_match(/no list has that name/, refusal { tiles :box, from: list(:c, capacity: 64, width: :byte), count: 2, colors: :nope })
    assert_match(/2 to 16 colors/, refusal { tiles :box, from: list(:c, capacity: 64, width: :byte), count: 2 })
    assert_match(/use `pixel` or `blit`/,
                 refusal(screen_kind: :bitmap) { image :tag, from: list(:c, capacity: 64, width: :byte), width: 16, height: 8, colors: :ink })
    assert_match(/keys 1 to 2/, refusal do
      image(:w, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :box, from: list(:c, capacity: 64, width: :byte), count: 2, colors: :ink, 2 => :w
    end)
  end

  # Shifting moves where a list's first item lives, so its bytes stop being in the order the
  # tiles read them. Refused while the program is built, so the interpreter and the console
  # cannot draw it two different ways — and from inside a routine too, which is built last.
  def test_a_list_the_game_also_shifts_is_refused_on_both_backends
    message = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :tiled
        colors :ink, [:transparent, :white]
        canvas = list :canvas, capacity: 64, width: :byte
        tiles :box, from: canvas, count: 2, colors: :ink
        background :front, tiles: :box, map: [[1, 2]]
        func(:scroll_text) { canvas.shift }
        game_loop { call :scroll_text }
      end
      b.finalize_program
    end.message

    assert_match(/tiles :box/, message)
    assert_match(/shift/, message)
  end

  # A box's frame drawn from fixed tiles round the run, in one tileset. The run's tiles are
  # 1 and 2; the frame's key is a character.
  def test_fixed_tiles_sit_beside_the_run_in_one_tileset
    b = Builder.new
    b.instance_eval do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      colors :ink, [:transparent, :white]
      canvas = list :canvas, capacity: 64, width: :byte
      tiles :box, from: canvas, count: 2, colors: :ink, "=" => :white_tile
      background :front, tiles: :box, map: [["=", 1, 2]]
      game_loop {}
    end
    b.finalize_program

    assert_equal WHITE, pixel(b.program, 2, 0, 0)
  end

  # --- what painted pictures cost the frame's own code ---

  # A file screen of +count+ painted name tags, each changed every frame, and a play scene.
  private def name_tags(count)
    proc do
      screen :tiled
      scene(:files) do
        count.times do |n|
          canvas = list :"name#{n}", capacity: 64, width: :byte
          tag = image :"tag#{n}", from: canvas, width: 16, height: 8, colors: %i[transparent white]
          sprite :"tag#{n}", at: [n * 8, 0]
          tag.changed
        end
      end
      mode = :files
      game_loop do
        mode = :files if pressed(:a) # a write, so that mode is a name the game keeps
        call mode
      end
    end
  end

  # A picture declared in a second scene keeps its place among the runs, so the thirty-first
  # run still opens the second group of change marks and that group starts at nought.
  def test_a_run_declared_twice_keeps_the_runs_after_it_in_their_groups
    b = Builder.new
    b.instance_eval do
      screen :tiled
      canvases = (0..30).map { |n| list :"name#{n}", capacity: 64, width: :byte }
      scene(:one) do
        30.times { |n| image(:"tag#{n}", from: canvases[n], width: 16, height: 8, colors: %i[transparent white]).changed }
      end
      scene(:two) do
        image(:tag0, from: canvases[0], width: 16, height: 8, colors: %i[transparent white])
        image(:tag30, from: canvases[30], width: 16, height: 8, colors: %i[transparent white]).changed
      end
      mode = :one
      game_loop do
        mode = :two if pressed(:a) # a write, so that mode is a name the game keeps
        call mode
      end
    end
    b.finalize_program

    assert_includes b.variables, :__tile_runs_pending_1, "the second group has a variable of its own"
  end

  # The game loop is every scene's, so what a picture on one screen adds there is paid on all
  # of them — the scene the player plays in included. Twenty painted pictures add nothing to it.
  def test_twenty_painted_pictures_add_nothing_to_the_game_loop
    sizes = [1, 20].map do |count|
      rom = VBlank.build("TAGS#{count}", console: :gba, out: StringIO.new, err: StringIO.new, profile: false, &name_tags(count))
      rom.placement.sizes.fetch(:__frame)
    end

    assert_equal sizes.first, sizes.last
  end

  # The routine that copies them is one walk over a table, so a picture adds a row to the
  # table and a two-instruction step (see GBA BackgroundDrawing#emit_copy_owed_tiles), not a
  # copy of its own.
  def test_twenty_painted_pictures_share_one_copy_routine
    routine = VBlank::Messages::MadeNames.make(:painted_copies)
    sizes = [1, 20].map do |count|
      rom = VBlank.build("COPY#{count}", console: :gba, out: StringIO.new, err: StringIO.new, profile: false, &name_tags(count))
      rom.placement.sizes.fetch(routine)
    end

    # A row of six words and two instructions: 32 bytes a picture, where a copy of its own
    # was over a hundred.
    assert_equal 19 * 32, sizes.last - sizes.first, "#{sizes.inspect}: each picture adds a row and two instructions"
  end
end

# A scene that declares the list a sprite's picture is painted from.
class TagScene < VBlank::Scene
  def initialize
    canvas = list :canvas, capacity: 64, width: :byte, full_of: 0x11
    image :tag, from: canvas, width: 16, height: 8, colors: :ink
    @tag = sprite :tag, at: [40, 20]
  end

  def update
    @tag.x += 0
  end
end
