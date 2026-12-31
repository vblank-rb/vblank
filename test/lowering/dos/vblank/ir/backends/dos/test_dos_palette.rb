# frozen_string_literal: true

require "test_helper"

# Two rooms written as classes, each painting a picture of its own.
class PaletteFirstRoom < VBlank::Scene
  def update
    clear_screen :black
    blit :first_room, 0, 0
  end
end

class PaletteSecondRoom < VBlank::Scene
  def update
    clear_screen :black
    blit :second_room, 0, 0
  end
end

# More colours than the card's palette holds. One scene with more colours than a palette holds
# can never be shown, so the build says so. Scenes that each fit, and are over only together,
# are given a palette each where the build can tell what each shows (TestSceneColorsOnDOS
# plays such games), and are otherwise not made yet, which a test run counts as a skip.
class TestDOSPalette < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # A colour for each number, no two the same.
  private def shade(number) = VBlank::Graphics::Color.rgb(number % 32, (number / 32) % 32, 5)

  private def painting(first, count)
    ->(game) { (first...(first + count)).each { |number| game.fill_rect(number % 300, 0, 1, 1, shade(number)) } }
  end

  # A game of one scene for each of +rooms+, a room being the ranges of colours it paints.
  # +picked+ is how its game loop picks the scene. +clears+ is how each scene clears the
  # screen, false for not at all, and +loads_first+ makes each scene load before it runs.
  private def game_of(rooms, picked: :once, clears: true, loads_first: false)
    paint = rooms.map { |ranges| ranges.map { |range| painting(range.first, range.size) } }
    sync = %i[waits_under_a_test never_waits].include?(picked) ? :manual : :auto
    VBlank.game("DOSGAME", consoles: %i[dos], frame_sync: sync) do
      screen :bitmap
      state = 0
      other = 0
      all = rooms.each_index.to_h { |at| [at, :"room#{at}"] }
      func(:wipe) { clear_screen :black } if clears == :in_func
      paint.each_with_index do |each, at|
        scene(:"room#{at}", loads_first: loads_first) do
          clear_screen :black if clears == true
          clear_screen :black if clears == :in_if && state < 5
          call :wipe if clears == :in_func
          if clears == :after_halt
            halt if state > 50
            clear_screen :black
          end
          each.each { |one| one.call(self) }
          repeat(1) { wait_vblank } if picked == :in_scene_that_waits && at.zero?
        end
      end
      func(:pick) { call all, number: :state } if picked == :in_func
      timer(:beat, per_second: 5).on_tick { call all, number: :state } if picked == :in_timer
      timer(:beat, per_second: 5).on_tick { wait_vblank } if picked == :beside_timer_that_waits
      case picked
      when :twice
        game_loop do
          state += 1 if pressed(:a) # a write, so that state is a number the game keeps
          call all, number: :state
          call all, number: :state
        end
      when :in_if
        game_loop do
          state += 1 if pressed(:a)
          call all, number: :state if pressed(:b)
        end
      when :by_two_numbers
        game_loop do
          state += 1 if pressed(:a)
          other += 1 if pressed(:b)
          call({ 0 => :room0 }, number: :state)
          call({ 1 => :room1 }, number: :other)
        end
      when :from_different_scenes
        game_loop do
          state += 1 if pressed(:a)
          call({ 0 => :room0 }, number: :state)
          call({ 1 => :room1 }, number: :state)
        end
      when :in_second_loop
        game_loop do
          state += 1 if pressed(:a)
          game_loop { call all, number: :state }
        end
      when :waits_under_a_test, :never_waits
        game_loop do
          state += 1 if pressed(:a)
          call all, number: :state
          wait_vblank if picked == :waits_under_a_test && pressed(:b)
        end
      when :twice_in_ifs
        game_loop do
          state += 1 if pressed(:a)
          call all, number: :state if pressed(:b)
          call all, number: :state if pressed(:start)
        end
      when :in_func
        game_loop do
          state += 1 if pressed(:a)
          call :pick
        end
      else
        game_loop do
          state += 1 if pressed(:a)
          call all, number: :state
        end
      end
    end.program(console: :dos)
  end

  # Two scenes of 150 colours, over the palette together and not alone.
  private def build(**) = DOS.new.build(game_of([[0...150], [400...550]], **))

  private def assert_not_made_yet(reason, &build)
    error = assert_raises(DOS::LoweringError, &build)

    assert_kind_of VBlank::IR::Backends::NotMadeYet, error
    assert_match(/colours of all scenes together/, error.part)
    assert_match(reason, error.message)
  end

  def test_one_scene_of_more_colours_than_the_palette_holds_is_refused_for_good
    error = assert_raises(DOS::LoweringError) { DOS.new.build(game_of([[0...300]])) }

    refute_kind_of VBlank::IR::Backends::NotMadeYet, error
    assert_match(/300 colours/, error.message)
  end

  def test_one_scene_over_the_palette_among_others_is_refused_for_good_and_named
    error = assert_raises(DOS::LoweringError) do
      DOS.new.build(game_of([[0...100], [400...700]]))
    end

    refute_kind_of VBlank::IR::Backends::NotMadeYet, error
    assert_match(/scene :room1 paints with 300 colours/, error.message)
  end

  def test_two_scenes_that_each_fit_but_not_together_build
    assert build
  end

  def test_scenes_picked_twice_a_pass_from_the_same_scenes_build
    assert build(picked: :twice)
  end

  def test_scenes_that_leave_each_others_painting_on_the_screen_are_told_to_clear_it
    reason = /write `clear_screen` as a line of its own in each scene/
    [false, :in_if, :in_func, :after_halt].each do |clears|
      assert_not_made_yet(reason) { build(clears: clears) }
    end
  end

  def test_a_scene_that_loads_first_is_told_to_stop_doing_so
    assert_not_made_yet(/loads first.*remove `loads_first: true`/) { build(loads_first: true) }
  end

  def test_a_pick_outside_the_lines_of_the_game_loop_is_not_made_yet
    reason = /in a `func`, in a scene, in a timer's block, or outside the game loop/
    %i[in_func in_second_loop in_timer].each do |picked|
      assert_not_made_yet(reason) { build(picked: picked) }
    end
  end

  def test_picks_the_build_cannot_follow_are_not_made_yet
    %i[in_if twice_in_ifs by_two_numbers from_different_scenes].each do |picked|
      assert_not_made_yet(/in a way that the DOS build cannot follow/) { build(picked: picked) }
    end
  end

  def test_a_class_update_in_the_loop_and_another_under_an_if_is_not_made_yet
    first = (0...150).map { |number| shade(number) }
    second = (400...550).map { |number| shade(number) }
    program = VBlank.game("DOSGAME", consoles: %i[dos]) do
      screen :bitmap
      image :first_room, width: 15, height: 10, data: first
      image :second_room, width: 15, height: 10, data: second
      one = scene PaletteFirstRoom
      two = scene PaletteSecondRoom
      game_loop do
        one.update
        two.update if pressed(:a)
      end
    end.program(console: :dos)

    reason = /in more than one place.*write one `case` straight in the game loop/
    assert_not_made_yet(reason) { DOS.new.build(program) }
  end

  def test_a_game_that_does_not_wait_on_every_pass_is_not_made_yet
    %i[waits_under_a_test never_waits].each do |picked|
      assert_not_made_yet(/does not wait for a frame on every pass/) { build(picked: picked) }
    end
  end

  def test_a_second_wait_in_a_pass_is_not_made_yet
    %i[in_scene_that_waits beside_timer_that_waits].each do |picked|
      assert_not_made_yet(/waits for more than one frame in a pass/) { build(picked: picked) }
    end
  end

  # Each scene shows two of three lots of 100 colours, so no two lots can share a place.
  def test_colours_that_every_two_scenes_share_cannot_all_be_given_a_place
    one = 0...100
    two = 400...500
    three = 800...900

    assert_not_made_yet(/cannot give them all a place/) do
      DOS.new.build(game_of([[one, two], [two, three], [three, one]]))
    end
  end
end
