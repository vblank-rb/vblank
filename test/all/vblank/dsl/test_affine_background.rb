# frozen_string_literal: true

require "test_helper"
require "differential"

# The maps these tests draw, shared with the Advance cartridge's own tests of a turning background
# (test/lowering/gba/vblank/dsl/test_affine_background_cartridge.rb).
module AffineBackgroundGames
  # The build moves a turn, a scroll and a status bar's place to the frame boundary, and each
  # write there keeps the line of the game it stands for, so a problem with it names that line.
  def test_a_write_moved_to_the_frame_boundary_keeps_the_line_the_game_wrote
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    source = File.readlines(__FILE__, encoding: "UTF-8").map(&:strip)
    lines = { affine_background: "sun.rotate!(sun.angle + 1)", scroll_background: "sea.scroll_to(1, 0)",
              place_bar: "bar.move_to(8)" }.transform_values { |written| source.index(written) + 1 }
    b.instance_eval do
      screen :tiled
      image(:wall, "#" => :red) { Minitest::Test::SOLID_TILE }
      tiles :set, "#" => :wall
      sun = background :sun, tiles: :set, map: ["####", "####"]
      sea = background :sea, tiles: :set, map: ["####", "####"]
      bar = status_bar :score, tiles: :set, map: ["####"], top: 0
      game_loop do
        sun.rotate!(sun.angle + 1)
        sea.scroll_to(1, 0)
        bar.move_to(8)
      end
    end
    b.finalize_program

    lines.each do |kind, line|
      sources = b.program.walk.select { |node| node.kind == kind }.map(&:source)
      assert_equal ["#{__FILE__}:#{line}"], sources.uniq, kind.to_s
    end
    said = VBlank::IR::Guardrails::Checks::ConsoleAnswers.new.detect(b.program).map(&:full_message)
    turned = said.grep(/turns or resizes a background/)
    assert_equal 1, turned.length, said.inspect
    assert_match(/\(at \S*test_affine_background\.rb:#{lines[:affine_background]}\)\z/, turned.first)

    # A program handed straight to a lowering is refused in the same words and with the same line.
    error = assert_raises(VBlank::BuildError) { VBlank::IR::Backends::GBC.new.build(b.program) }
    assert_equal turned.first, error.message
  end

  # A 32x32 map, blank except the given (col, row) => character marks, so a
  # transform is judged by which mark lands under a fixed screen point rather than
  # by re-deriving the matrix math in the test itself.
  private def marked_map(marks)
    Array.new(32) { Array.new(32, " ") }.tap do |rows|
      marks.each { |(col, row), ch| rows[row][col] = ch }
    end.map(&:join)
  end

  COLORS = %i[red green blue yellow cyan magenta white orange].freeze

  # 32x32 cells of eight colors, stepping on by one after every row and every eight columns, so a
  # map a few pixels out of place is another picture.
  PATCHWORK = Array.new(32) { |row| Array.new(32) { |col| ((col + (col / 8) + (row * 3) + (row / 8)) % 8).to_s }.join }.freeze

  # A game of the patchwork on a background declared under `screen screen_kind`, whose pass is the
  # block, handed the background and how many passes have gone. +placed+ is what the background is
  # told of where it turns (`turns_around`), or nil.
  private def patchwork_game(screen_kind = :tiled, placed: nil, &pass)
    patchwork_program do
      screen screen_kind
      COLORS.each_with_index { |color, i| image(:"patch_#{i}", "#" => color) { "########\n" * 8 } }
      tiles :patches, COLORS.each_index.to_h { |i| [i.to_s, :"patch_#{i}"] }
      board = background :board, tiles: :patches, map: PATCHWORK
      board.turns_around(*placed[:around], map_point: placed[:map_point]) if placed
      tick = 0
      game_loop do
        tick += 1
        pass.call(board, tick)
      end
    end
  end

  # A game of two scenes that take turns: :turned, up for three frames on the +turned+ kind of
  # screen, and :away, up for two on the +away+ kind. The patchwork of :turned is moved as +move+
  # says, a :same turn each visit and no change of it among them, and :away has a background of
  # its own on a screen of tiles, turned by +away_turn+. +shared+ declares the patchwork outside
  # the scenes, and +first+ is the scene the game starts in.
  private def takeover_game(turned, away, move: :turn, first: :turned, away_turn: nil, shared: false, tear_free: nil)
    patchwork_program do
      screen turned
      COLORS.each_with_index { |color, i| image(:"patch_#{i}", "#" => color) { "########\n" * 8 } }
      tiles :patches, COLORS.each_index.to_h { |i| [i.to_s, :"patch_#{i}"] }
      board = nil
      board = background :board, tiles: :patches, map: PATCHWORK if shared
      state = first == :turned ? 0 : 1
      waiting = 3

      scene :turned do
        screen turned
        board = background :board, tiles: :patches, map: PATCHWORK unless shared
        board.turns_around(60, 40, map_point: [128, 100]) if move == :placed
        board.rotate!(board.angle + 5) if move == :turn
        board.rotate!(30) if %i[same scroll placed].include?(move)
        board.scale = board.scale.approach(2.0, 0.125) if move == :size
        board.scroll_by(3, 1) if move == :scroll
        waiting -= 1
        state = 1 if waiting == 0
        waiting = 2 if state == 1
      end

      scene :away do
        if away == :bitmap
          screen :bitmap, tear_free: tear_free
          clear_screen :green
        else
          screen away
          other = background :other, tiles: :patches, map: PATCHWORK.map(&:reverse)
          other.rotate!(away_turn) if away_turn
        end
        waiting -= 1
        state = 0 if waiting == 0
        waiting = 3 if state == 0
      end

      game_loop { call({ 0 => :turned, 1 => :away }, number: state) }
    end
  end

  # The same, with the patchwork put up by a routine the scene calls on every pass.
  private def patchwork_put_up_by_a_routine
    patchwork_program do
      screen :tiled
      COLORS.each_with_index { |color, i| image(:"patch_#{i}", "#" => color) { "########\n" * 8 } }
      tiles :patches, COLORS.each_index.to_h { |i| [i.to_s, :"patch_#{i}"] }
      state = 0
      waiting = 6
      board = nil
      func(:put_up) do
        board = background :board, tiles: :patches, map: PATCHWORK
        board.rotate! 30
      end
      scene :turned do
        screen :tiled
        call :put_up
        waiting -= 1
        state = 1 if waiting == 0
      end
      scene :painted do
        screen :bitmap
        clear_screen :green
        state = 0
        waiting = 6
      end
      game_loop { call({ 0 => :turned, 1 => :painted }, number: state) }
    end
  end

  # A game of one kind of screen whose scenes take turns, three frames each: :first turns :one,
  # :second resizes :two, and with +third+ a scene more shows :three, turned (:turned) or not
  # (:still), or a painted screen (:painted) is up one time after :second's second visit, so that
  # :first follows :second both straight and by way of another kind of screen. +scrolled+ scrolls
  # :one and :two too. +moving+ has all of it change while a scene is up. +by_routine+ has :one put
  # up by a routine the scene calls on every pass, and +shared+ has every scene show :one, declared
  # outside them.
  private def scenes_that_turn(kind = :tiled, scrolled: true, moving: false, third: nil, by_routine: false, shared: false)
    patchwork_program do
      screen kind
      COLORS.each_with_index { |color, i| image(:"patch_#{i}", "#" => color) { "########\n" * 8 } }
      tiles :patches, COLORS.each_index.to_h { |i| [i.to_s, :"patch_#{i}"] }
      last = third ? 2 : 1
      state = 0
      waiting = 3
      one = nil
      visits = 0
      one = background :one, tiles: :patches, map: PATCHWORK if shared
      if by_routine
        func(:put_up) do
          one = background :one, tiles: :patches, map: PATCHWORK
          one.rotate! 30
          one.scroll_to 33, 11 if scrolled
        end
      end

      scene :first do
        call :put_up if by_routine
        one = background :one, tiles: :patches, map: PATCHWORK unless shared || by_routine
        one.rotate!(moving ? one.angle + 5 : 30) unless by_routine
        one.scroll_to 33, 11 if scrolled && !moving && !by_routine
        one.scroll_by 3, 1 if scrolled && moving
        waiting -= 1
        state = 1 if waiting == 0
        waiting = 3 if state == 1
      end

      scene :second do
        two = shared ? one : background(:two, tiles: :patches, map: PATCHWORK.map(&:reverse))
        two.scale 2.0 unless moving
        two.scale = two.scale.approach(2.0, 0.125) if moving
        two.scroll_to 5, 99 if scrolled && !moving
        two.scroll_by 1, 7 if scrolled && moving
        waiting -= 1
        visits += 1 if waiting == 0
        state = last == 2 && (third != :painted || visits == 2) ? 2 : 0 if waiting == 0
        waiting = 3 if state != 1
      end

      if third == :painted
        scene :third do
          screen :bitmap
          clear_screen :green
          waiting -= 1
          state = 0 if waiting == 0
          waiting = 3 if state == 0
        end
      elsif third
        scene :third do
          three = background :three, tiles: :patches, map: PATCHWORK.reverse
          three.rotate! 75 if third == :turned
          waiting -= 1
          state = 0 if waiting == 0
          waiting = 3 if state == 0
        end
      end

      if third
        game_loop { call({ 0 => :first, 1 => :second, 2 => :third }, number: state) }
      else
        game_loop { call({ 0 => :first, 1 => :second }, number: state) }
      end
    end
  end

  # Two scenes that take turns, three frames each: :first shows :one and :second shows :two, at
  # twice the size. Only the game loop turns :one, a little more on every pass.
  private def loop_that_turns_a_scene_background(kind)
    patchwork_program do
      screen kind
      COLORS.each_with_index { |color, i| image(:"patch_#{i}", "#" => color) { "########\n" * 8 } }
      tiles :patches, COLORS.each_index.to_h { |i| [i.to_s, :"patch_#{i}"] }
      state = 0
      waiting = 3
      one = nil

      scene :first do
        one = background :one, tiles: :patches, map: PATCHWORK
        waiting -= 1
        state = 1 if waiting == 0
        waiting = 3 if state == 1
      end

      scene :second do
        two = background :two, tiles: :patches, map: PATCHWORK.map(&:reverse)
        two.scale 2.0
        waiting -= 1
        state = 0 if waiting == 0
        waiting = 3 if state == 0
      end

      game_loop do
        call({ 0 => :first, 1 => :second }, number: state)
        one.rotate!(one.angle + 40)
      end
    end
  end

  BACK_AGAIN = 6 # the frame :turned first shows on when it has taken over from :away
  KINDS_OF_SCREEN = [%i[tiled bitmap], %i[rotozoom bitmap], %i[tiled rotozoom], %i[rotozoom tiled]].freeze

  # The program of a game's lines, built for the console the run plays as.
  private def patchwork_program(&)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: VBlank::Testing.console))
    builder.instance_eval(&)
    builder.finalize_program
    builder.program
  end
end

# Affine backgrounds: `screen :rotozoom` gives a background handle `rotate`/`scale`,
# the same names and units a hardware sprite's `face_angle`/`scale` already use,
# applied to a whole tiled layer instead of one picture. What a turned or resized picture
# looks like on the Advance's cartridge is in
# test/lowering/gba/vblank/dsl/test_affine_background_cartridge.rb; here are a turned background
# that scrolls, on every build, and the friendly errors for a turn a game cannot have.
class TestAffineBackground < Minitest::Test
  include AffineBackgroundGames
  include Differential

  # --- a background that turns or resizes scrolls too ---

  # Every pixel, at frames far enough apart that a map a pass behind is another picture. A
  # console that cannot turn a background refuses each game for the turn, never for the scroll.
  def test_a_turned_background_scrolls_steadily
    assert_turned_picture_agrees(patchwork_game { |board, _| board.rotate!(30); board.scroll_by(2, 0) })
  end

  def test_a_background_scrolls_as_its_angle_and_its_size_change
    program = patchwork_game do |board, _|
      board.rotate!(board.angle + 7)
      board.scale = board.scale.approach(2.0, 0.125)
      board.scroll_by 3, 1
    end

    assert_turned_picture_agrees(program)
  end

  def test_a_turned_background_scrolls_back_past_its_corner
    assert_turned_picture_agrees(patchwork_game { |board, _| board.rotate!(200); board.scroll_by(-3, -2) })
  end

  # 256 pixels a side, gone round in five passes one way and the other.
  def test_a_resized_background_scrolls_past_the_edge_of_its_map
    assert_turned_picture_agrees(patchwork_game { |board, _| board.scale(1.5); board.scroll_by(61, -53) })
  end

  def test_a_turned_background_scrolls_to_a_place_worked_out
    assert_turned_picture_agrees(patchwork_game { |board, tick| board.rotate!(45); board.scroll_to(tick * 5, 300 - tick) })
  end

  # The other order: the background is one that scrolls until its next line turns it.
  def test_a_background_scrolled_on_the_line_before_it_is_turned_does_both
    assert_turned_picture_agrees(patchwork_game { |board, _| board.scroll_by(2, 1); board.rotate!(30) })
  end

  # A picture that has moved and stopped shows where it stopped.
  def test_a_turned_background_scrolls_and_stops
    program = patchwork_game { |board, tick| board.rotate!(30); board.scroll_by(4, 3) if tick < 5 }

    assert_turned_picture_agrees(program, frames: [3, 6, 12])
  end

  # `map_point:` says where the map lies before anything moves it, and the scroll goes on from
  # there.
  def test_a_background_placed_by_a_point_of_its_map_scrolls_from_there
    program = patchwork_game(placed: { around: [60, 40], map_point: [128, 100] }) do |board, _|
      board.scale(1.5)
      board.rotate!(board.angle + 5)
      board.scroll_by 1, 2
    end

    assert_turned_picture_agrees(program)
  end

  # A `screen :rotozoom` background is of the kind that turns before anything turns it.
  def test_a_background_of_the_turning_screen_scrolls_before_it_is_turned
    assert_turned_picture_agrees(patchwork_game(:rotozoom) { |board, _| board.scroll_by(3, 2) })
  end

  # A game with no loop has no gap between frames to write either in, so each is written where the
  # game says it, and the last picture has both.
  def test_a_turning_background_scrolls_in_a_game_with_no_loop
    [->(board) { board.rotate!(30); board.scroll_by 9, 4 }, ->(board) { board.scroll_by 9, 4; board.rotate!(30) }].each do |lines|
      program = patchwork_program do
        screen :tiled
        COLORS.each_with_index { |color, i| image(:"patch_#{i}", "#" => color) { "########\n" * 8 } }
        tiles :patches, COLORS.each_index.to_h { |i| [i.to_s, :"patch_#{i}"] }
        board = background(:board, tiles: :patches, map: PATCHWORK).turns_around(60, 40, map_point: [128, 100])
        lines.call(board)
        halt
      end

      assert_turned_picture_agrees(program, frames: [4])
    end
  end

  # What moves, and which way, said of one mark. Turned a quarter clockwise about (120, 80), the
  # screen point 80 pixels right of there shows the map 80 pixels above it: column 15 of row 0. The
  # numbers are pixels of the map, so 40 across shows column 20 of that row there instead.
  def test_a_scroll_moves_a_turned_picture_along_its_own_map
    played = turned_picture_of(marks_turned_a_quarter { |board| board.scroll_to 40, 0 }) or return

    assert_equal Color.resolve(:red), played.pixel(200, 80)
  end

  # Placed with the map's (128, 128) at the screen's (60, 40), the view's corner upright is at the
  # map's (68, 88). A scroll of nothing leaves it, and a scroll to that corner is where it is.
  def test_a_scroll_counts_from_where_a_point_of_the_map_was_put
    [->(board) { board.scroll_by 0, 0 }, ->(board) { board.scroll_to 68, 88 }].each do |scroll|
      map = marked_map({ [16, 16] => "$" })
      program = marked_program(map) do |board|
        scroll.call(board.turns_around(60, 40, map_point: [128, 128]).scale(2.0))
      end
      played = turned_picture_of(program) or return

      assert_equal Color.resolve(:red), played.pixel(60, 40)
      refute_equal Color.resolve(:red), played.pixel(59, 40)
    end
  end

  # --- a turned background's scene takes over from another kind of screen ---

  # The scene shows its background turned from its first frame back, as it was when it left.
  def test_a_turn_is_there_on_the_first_frame_its_scene_is_back
    KINDS_OF_SCREEN.each { |turned, away| assert_takeover_agrees(takeover_game(turned, away, move: :same), stays: true) }
  end

  def test_a_turn_a_size_and_a_scroll_that_change_go_on_from_where_they_were
    %i[turn size scroll].each { |move| assert_takeover_agrees(takeover_game(:tiled, :bitmap, move: move)) }
  end

  # Two screens that turn a background of their own by the same angle.
  def test_two_kinds_of_screen_with_the_same_turn_take_turns
    assert_takeover_agrees(takeover_game(:tiled, :rotozoom, move: :same, away_turn: 30), stays: true)
  end

  # --- scenes of one kind of screen that each turn a background of their own ---

  def test_a_scene_shows_its_own_turn_when_it_comes_back
    [true, false].each { |scrolled| assert_scenes_take_turns(scenes_that_turn(scrolled: scrolled), stays: true) }
  end

  def test_scenes_that_go_on_turning_take_turns
    assert_scenes_take_turns(scenes_that_turn(moving: true))
  end

  def test_three_scenes_take_turns
    assert_scenes_take_turns(scenes_that_turn(third: :turned), stays: true, scenes: 3)
  end

  def test_a_scene_nothing_turns_takes_turns_with_two_that_turn
    assert_scenes_take_turns(scenes_that_turn(third: :still), stays: true, scenes: 3)
  end

  def test_a_background_a_routine_puts_up_takes_turns_with_a_scene_that_turns
    assert_scenes_take_turns(scenes_that_turn(:rotozoom, by_routine: true)) if console_turns_backgrounds?
  end

  def test_a_routine_background_comes_back_turned_in_a_game_with_a_painted_screen
    assert_scenes_take_turns(scenes_that_turn(:rotozoom, by_routine: true, third: :painted)) if console_turns_backgrounds?
  end

  def test_two_scenes_turn_one_background_declared_outside_them
    assert_scenes_take_turns(scenes_that_turn(shared: true))
  end

  # The loop's turn of a scene's background is that scene's alone, as the background is.
  def test_a_turn_by_the_loop_stays_off_another_scenes_background
    %i[tiled rotozoom].each do |kind|
      assert_scenes_take_turns(loop_that_turns_a_scene_background(kind)) if console_turns_backgrounds?
    end
  end

  # Three visits of the first scene, of three frames each. +stays+ where the game never changes
  # the turn, so the scene comes back as it left.
  private def assert_scenes_take_turns(program, stays: false, scenes: 2)
    return assert_refused_for_turning(program) unless console_turns_backgrounds?

    away = 3 * (scenes - 1)
    left, back = [3, 3 + away + 1].map { |frame| game_player.run(program, frames: frame).screen.shown }
    assert_operator left.uniq.size, :>=, COLORS.size
    assert_equal left, back if stays
    game_player.run(program, frames: (3 * 3) + (2 * away))
  end

  # Played for two visits on a build checked against the interpreter, which is every picture on
  # the way there. +stays+ where the game never changes the turn.
  private def assert_takeover_agrees(program, stays: false)
    unless console_turns_backgrounds?
      return assert_raises(VBlank::IR::Guardrails::ValidationError) { game_player.run(program, frames: 4) }
    end

    before, back = [BACK_AGAIN - 3, BACK_AGAIN].map { |frame| game_player.run(program, frames: frame).screen.shown }
    assert_operator before.uniq.size, :>=, COLORS.size
    assert_equal before, back if stays
    game_player.run(program, frames: (2 * BACK_AGAIN) + 1)
  end

  private def marks_turned_a_quarter(&)
    marked_program(marked_map({ [15, 0] => "#", [20, 0] => "$" })) do |board|
      board.turns_around(120, 80).rotate!(90)
      yield board
    end
  end

  private def marked_program(map)
    patchwork_program do
      screen :tiled
      image(:white, "#" => :white) { "########\n" * 8 }
      image(:red, "#" => :red) { "########\n" * 8 }
      tiles :t, "#" => :white, "$" => :red
      yield background(:board, tiles: :t, map: map)
      game_loop {}
    end
  end

  private def console_turns_backgrounds?
    kit = VBlank::Console.for(VBlank::Testing.console)
    kit.description.turns_backgrounds? && kit.answers.answer(:background).limit(:turning_background)&.verdict != :refused
  end

  # The screen after a few frames of +program+, or nil where the console refuses it for turning.
  private def turned_picture_of(program)
    return game_player.run(program, frames: 4).screen if console_turns_backgrounds?

    assert_refused_for_turning(program)
    nil
  end

  private def assert_turned_picture_agrees(program, frames: [3, 6, 9])
    return assert_refused_for_turning(program) unless console_turns_backgrounds?

    assert_backends_agree(program, frames: frames)
  end

  private def assert_refused_for_turning(program)
    err = assert_raises(VBlank::IR::Guardrails::ValidationError) { game_player.run(program, frames: 4) }
    assert_match(/turns or resizes a background/, err.message)
  end

  # The point is settled while the program is written. A pivot the game worked out as it
  # ran would be its own effect — a picture that turns around something that moves — and
  # saying so plainly beats half-doing it.
  def test_a_pivot_the_game_works_out_is_a_friendly_error
    map = marked_map({})
    err = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        screen :rotozoom
        image :white, "#" => :white do "########\n" * 8 end
        tiles :t, "#" => :white
        aim = var :aim, 40 # `var`: a number the game keeps, which the refusal is about
        background(:board, tiles: :t, map: map).turns_around(aim, 80)
      end
    end

    assert_match(/turns_around/, err.message)
    assert_match(/whole number/, err.message, "it says what to write instead")
  end

  # --- guardrails: the two footguns this feature makes plain-language errors ---

  def test_rotating_a_bitmap_background_is_a_friendly_error
    map = marked_map({})
    err = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        screen :bitmap
        image :white, "#" => :white do "########\n" * 8 end
        tiles :t, "#" => :white
        board = background :board, tiles: :t, map: map
        board.rotate!(45)
      end
    end
    # A tile screen is what this needs, and there are two of those — a bitmap screen is
    # the one that cannot turn a background at all, because it has none to turn.
    assert_match(/has no background layer/, err.message)
    assert_match(/screen :bitmap/, err.message, "it names the screen the program is actually on")
  end
end
