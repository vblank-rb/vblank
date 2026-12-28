# frozen_string_literal: true

require "test_helper"

# A viewer told what to look at, circled round a spot and glided from one view to another, asked
# as a game asks it: where the points of a place land on the screen (`screen_spot`). The turns and
# moves a viewer makes by itself are in test_viewer.rb.
#
# The place is a few marks round the middle of a board at [0, 0, 0]: the middle itself, a point
# one whole above it, and one a whole to each side, nearer and further. A viewer that looks at the
# middle with a level horizon puts it in the middle of the screen and the point above it straight
# above, wherever it stands.
class TestViewerViews < Minitest::Test
  MIDDLE = 0
  TOP = 1
  EAST = 2
  SOUTH = 3
  NORTH = 4

  # A pixel either way: a point's landing is rounded to a pixel.
  PIXEL = 1

  # A game of the marks, seen by a viewer standing above and in front of them, not yet turned to
  # them. The block writes the game, handed the viewer. After every frame, where the middle and the
  # point above it then land is kept in mx, my, tx and ty, with the lowest and highest of each.
  # The middle of the screen is in half_width and half_height.
  #
  # A glide steps once a frame, and a slow console's pass takes many, so glides are watched by the
  # frame too. glided counts the frames a glide was on its way, early_x is where the viewer stood
  # a tenth of the way through 60 frames, half_x, half_y and half_z half way, and biggest_move and
  # biggest_turn the furthest it went and the way it faces changed between two frames of a glide.
  private def game(&block)
    builder = VBlank::Builder.new
    builder.instance_eval do
      image :tile, width: 1, height: 1, data: [rgb(31, 31, 31)]
      place :marks do
        point 0.0, 0.0, 0.0
        point 0.0, 1.0, 0.0
        point 1.0, 0.0, 0.0
        point 0.0, 0.0, -1.0
        point 0.0, 0.0, 1.0
        face 0, 1, 2, picture: :tile, on_picture: [[0, 0], [1, 0], [1, 1]]
      end
      eye = viewer :eye, at: [0.0, 6.0, -7.0]
      var :half_width, screen_width / 2
      var :half_height, screen_height / 2
      mx = 0
      my = 0
      tx = 0
      ty = 0
      mx_low = 9999
      mx_high = -9999
      my_low = 9999
      my_high = -9999
      tx_low = 9999
      tx_high = -9999
      ty_low = 9999
      ty_high = -9999
      frames_measured = 0
      glided = 0
      early_x = 0.0
      half_x = 0.0
      half_y = 0.0
      half_z = 0.0
      was_x = 0.0
      was_y = 6.0
      was_z = -7.0
      was_side = 0.0
      was_up = 0.0
      was_ahead = 1.0
      was_gliding = 0
      biggest_move = 0.0
      biggest_turn = 0.0
      once_a_frame do
        middle = screen_spot(:marks, MIDDLE, seen_by: eye)
        top = screen_spot(:marks, TOP, seen_by: eye)
        mx = middle.x
        my = middle.y
        tx = top.x
        ty = top.y
        # The first frame ends before the game's own first line has turned the viewer.
        if frames_measured > 0
          mx_low = mx if mx < mx_low
          mx_high = mx if mx > mx_high
          my_low = my if my < my_low
          my_high = my if my > my_high
          tx_low = tx if tx < tx_low
          tx_high = tx if tx > tx_high
          ty_low = ty if ty < ty_low
          ty_high = ty if ty > ty_high
        end
        frames_measured += 1

        # Before this frame's step: a glide seen on its way for the nth time has taken n - 1.
        glided += 1 if eye.gliding?
        early_x = eye.spot[0] if glided == 7
        if glided == 31
          half_x = eye.spot[0]
          half_y = eye.spot[1]
          half_z = eye.spot[2]
        end
        moved_x = eye.spot[0] - was_x
        moved_y = eye.spot[1] - was_y
        moved_z = eye.spot[2] - was_z
        was_x = eye.spot[0]
        was_y = eye.spot[1]
        was_z = eye.spot[2]
        turned_side = eye.ahead_arrow[0] - was_side
        turned_up = eye.ahead_arrow[1] - was_up
        turned_ahead = eye.ahead_arrow[2] - was_ahead
        was_side = eye.ahead_arrow[0]
        was_up = eye.ahead_arrow[1]
        was_ahead = eye.ahead_arrow[2]
        # Only what a glide did: the frame before this one saw it on its way.
        if was_gliding == 1
          biggest_move = moved_x.abs if moved_x.abs > biggest_move
          biggest_move = moved_y.abs if moved_y.abs > biggest_move
          biggest_move = moved_z.abs if moved_z.abs > biggest_move
          biggest_turn = turned_side.abs if turned_side.abs > biggest_turn
          biggest_turn = turned_up.abs if turned_up.abs > biggest_turn
          biggest_turn = turned_ahead.abs if turned_ahead.abs > biggest_turn
        end
        was_gliding = 0
        was_gliding = 1 if eye.gliding?
      end
      instance_exec(eye, &block)
    end
    builder.finalize_program
    builder.program
  end

  private def play_game(frames, &block) = game_player.run(game(&block), frames: frames)

  # A game whose loop is the block, handed the viewer and how many passes went before.
  private def play(frames, &each_pass)
    play_game(frames) do |eye|
      passes = 0
      game_loop do
        instance_exec(eye, passes, &each_pass)
        passes += 1
      end
    end
  end

  private def part(name) = VBlank::Messages::MadeNames.make(:viewer_part, viewer: :eye, part: name)

  private def spot(played) = %i[x y z].map { |name| played[part(name)] }

  private def arrow(played, which) = %i[x y z].map { |axis| played[part(:"#{which}_#{axis}")] }

  private def assert_spot(expected, played, within: 0.01)
    expected.zip(spot(played), %w[across up ahead]).each do |want, got, name|
      assert_in_delta want, got, within, "the viewer stands #{name}"
    end
  end

  private def assert_in_the_middle(played)
    assert_in_delta played[:half_width], played[:mx], PIXEL, "the middle of the board lands across"
    assert_in_delta played[:half_height], played[:my], PIXEL, "the middle of the board lands down"
  end

  # After every frame: the middle of the board stayed in the middle of the screen, the
  # point above it straight above, and neither moved up or down, so nothing tipped, drifted or
  # came nearer.
  private def assert_looked_at_the_middle_throughout(played)
    across = [played[:mx_low], played[:mx_high], played[:tx_low], played[:tx_high]]
    across.each { |x| assert_in_delta played[:half_width], x, PIXEL, "across: #{across.inspect}" }
    assert_in_delta played[:half_height], played[:my_low], PIXEL
    assert_in_delta played[:half_height], played[:my_high], PIXEL
    assert_operator played[:ty_high], :<, played[:half_height], "the point above stays above"
  end

  # --- look_at ---

  def test_looking_at_a_spot_puts_it_in_the_middle_with_up_above
    played = play(3) { |eye| eye.look_at [0.0, 0.0, 0.0] }

    assert_in_the_middle(played)
    assert_in_delta played[:half_width], played[:tx], PIXEL
    assert_operator played[:ty], :<, played[:my]
    assert_equal 0, played[part(:right_y)], "the horizon is level"
    assert_spot [0, 6, -7], played, within: 0
  end

  def test_looking_at_a_spot_given_as_three_numbers
    played = play(3) { |eye| eye.look_at 0.0, 0.0, 0.0 }

    assert_in_the_middle(played)
  end

  def test_looking_at_a_spot_the_game_works_out_follows_it
    played = play(8) do |eye, passes|
      across = passes - 3
      eye.look_at [across, 0, 0]
    end

    # The viewer turned to a spot east of the board, so the middle of the board is to the west.
    assert_operator played[:mx], :<, played[:half_width] - 8
  end

  # --- a spot picked while the game runs ---

  # A game that looks at the board's middle, or at the mark east of it, as the game picks.
  private def game_picking_spot(last)
    play_game(8) do |eye|
      middle = [0.0, 0.0, 0.0]
      east = [1.0, 0.0, 0.0]
      passes = 0
      game_loop do
        first = last == :middle ? east : middle
        second = last == :middle ? middle : east
        eye.look_at(passes < 3 ? first : second)
        passes += 1
      end
    end
  end

  def test_looking_at_one_of_two_spots_the_game_picks_between
    assert_in_the_middle(game_picking_spot(:middle))
    played = game_picking_spot(:east)
    assert_operator played[:mx], :<, played[:half_width] - 8, "it looks east now, so the middle is to the west"
  end

  # People write a camera spot as `[0, 6.5, -7]`. A spot picked between such Arrays is not built
  # yet, and the refusal says what to write.
  def test_a_spot_picked_with_whole_numbers_and_fractions_says_to_write_fractions
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      play_game(1) do |eye|
        turn = 0
        game_loop do
          turn += 1
          eye.look_at(turn > 1 ? [0, 6.5, -7] : [0, 6.5, 7])
        end
      end
    end

    assert_match(/write every number of each spot as a fraction: `0.0`, not `0`/, error.message)
    assert_match(/test_viewer_views\.rb:\d+/, error.message)
  end

  def test_looking_at_a_spot_the_game_keeps_in_an_array
    played = play_game(8) do |eye|
      spot = [1.0, 0.0, 0.0]
      passes = 0
      game_loop do
        spot[0] = 0.0 if passes == 3
        eye.look_at(spot)
        passes += 1
      end
    end

    assert_in_the_middle(played)
  end

  def test_circling_a_spot_the_game_keeps_in_an_array
    played = play_game(8) do |eye|
      spot = [1.0, 0.0, 0.0]
      game_loop do
        spot[0] = 0.0
        eye.orbit :left, around: spot, by: 0
      end
    end

    assert_in_the_middle(played)
  end

  def test_gliding_to_a_view_the_game_picks_and_keeps_in_arrays
    played = play_game(8) do |eye|
      near = [0.0, 6.0, -7.0]
      far = [0.0, 6.0, 7.0]
      target = [1.0, 0.0, 0.0]
      turn = 0
      game_loop do
        turn = 1
        target[0] = 0.0
        eye.glide_to(turn == 0 ? near : far, looking_at: target, frames: 1)
      end
    end

    assert_in_the_middle(played)
    assert_spot [0, 6, 7], played
  end

  # A place drawn moved to a spot kept in an Array: the viewer looks east of the board, and the
  # board's middle, moved there, lands in the middle of the screen.
  def test_asking_where_a_point_lands_of_a_place_moved_to_an_array
    played = play_game(8) do |eye|
      offset = [0.0, 0.0, 0.0]
      moved_x = 0
      game_loop do
        offset[0] = 1.0
        eye.look_at 1.0, 0.0, 0.0
        moved_x = screen_spot(:marks, MIDDLE, seen_by: eye, at: offset).x
      end
    end

    assert_in_delta played[:half_width], played[:moved_x], PIXEL
  end

  def test_an_array_that_is_not_three_numbers_is_refused_as_a_spot
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      play_game(1) do |eye|
        spot = [0.0, 0.0]
        game_loop do
          spot[0] = 1.0
          eye.look_at(spot)
        end
      end
    end

    assert_match(/three numbers/, error.message)
    assert_match(/test_viewer_views\.rb:\d+/, error.message)
  end

  def test_looking_straight_down_keeps_the_way_round_the_viewer_faced
    north = play(3) do |eye, passes|
      eye.at 0.0, 8.0, 0.0 if passes == 0
      eye.look_at [0.0, 0.0, 0.0]
    end
    east = play(3) do |eye, passes|
      eye.at 0.0, 8.0, 0.0 if passes == 0
      eye.turn :right, by: 90 if passes == 0
      eye.look_at [0.0, 0.0, 0.0]
    end

    assert_in_the_middle(north)
    assert_equal [0, -1, 0], arrow(north, :ahead).map(&:round)
    assert_equal [0, 0, 1], arrow(north, :up).map(&:round)
    assert_in_the_middle(east)
    assert_equal [0, -1, 0], arrow(east, :ahead).map(&:round)
    assert_equal [1, 0, 0], arrow(east, :up).map(&:round)
  end

  def test_looking_straight_up
    played = play(3) do |eye, passes|
      eye.at 0.0, -8.0, 0.0 if passes == 0
      eye.look_at [0.0, 0.0, 0.0]
    end

    assert_in_the_middle(played)
    assert_equal [0, 1, 0], arrow(played, :ahead).map(&:round)
    assert_equal [0, 0, -1], arrow(played, :up).map(&:round)
    assert_equal [1, 0, 0], arrow(played, :right).map(&:round)
  end

  def test_looking_at_the_spot_the_viewer_stands_on_changes_nothing
    played = play(4) do |eye, passes|
      eye.turn :right, by: 30 if passes == 0
      eye.look_at eye.spot
    end
    turned = play(4) { |eye, passes| eye.turn :right, by: 30 if passes == 0 }

    %i[right up ahead].each { |which| assert_equal arrow(turned, which), arrow(played, which), which }
  end

  def test_the_viewer_still_turns_and_moves_after_looking
    played = play(3) do |eye, passes|
      eye.look_at [0.0, 0.0, 0.0] if passes == 0
      eye.turn :left, by: 20 if passes == 1
    end

    assert_operator played[:mx], :>, played[:half_width] + 8, "turned left, the board is to the right"
  end

  # --- orbit ---

  def test_circling_left_goes_to_the_viewers_left_still_looking
    played = play(90) { |eye| eye.orbit :left, around: [0.0, 0.0, 0.0], by: 1 }

    assert_spot [-7, 6, 0], played
    assert_in_the_middle(played)
    assert_looked_at_the_middle_throughout(played)
  end

  def test_circling_right_goes_the_other_way
    played = play(90) { |eye| eye.orbit :right, around: [0.0, 0.0, 0.0], by: 1 }

    assert_spot [7, 6, 0], played
  end

  # Six times round a degree at a time: the viewer stands where it stood after the first step, to
  # the last bit, and the picture never tipped, drifted or came nearer on the way.
  def test_circling_round_and_round_never_drifts
    once = play(2) { |eye| eye.orbit :left, around: [0.0, 0.0, 0.0], by: 1 }
    often = play(2 + (6 * 360)) { |eye| eye.orbit :left, around: [0.0, 0.0, 0.0], by: 1 }

    assert_equal spot(once), spot(often)
    %i[right up ahead].each { |which| assert_equal arrow(once, which), arrow(often, which), which }
    assert_looked_at_the_middle_throughout(often)
  end

  def test_circling_by_a_fraction_the_game_keeps_holds_the_picture
    played = play(1200) do |eye, passes|
      by = 0.7
      by = 1.3 if passes > 600
      eye.orbit :right, around: [0.0, 0.0, 0.0], by: by
    end

    assert_looked_at_the_middle_throughout(played)
    across, up, ahead = spot(played)
    assert_in_delta 6, up, 0.01
    assert_in_delta 49, (across * across) + (ahead * ahead), 0.05, "as far out as it started"
  end

  def test_circling_straight_above_spins_the_view
    played = play(90) do |eye, passes|
      eye.at 0.0, 8.0, 0.0 if passes == 0
      eye.orbit :left, around: [0.0, 0.0, 0.0], by: 1
    end

    assert_spot [0, 8, 0], played
    assert_in_the_middle(played)
    assert_equal [1, 0, 0], arrow(played, :up).map(&:round)
  end

  def test_circling_after_the_game_moved_the_viewer_goes_on_from_there
    played = play(12) do |eye, passes|
      eye.at 3.0, 2.0, 0.0 if passes == 5
      eye.orbit :left, around: [0.0, 0.0, 0.0], by: 0
    end

    assert_spot [3, 2, 0], played
    assert_in_the_middle(played)
  end

  def test_circling_after_the_game_moved_only_the_height_stays_at_that_height
    played = play(12) do |eye, passes|
      eye.at 0.0, 2.0, -7.0 if passes == 5
      eye.orbit :left, around: [0.0, 0.0, 0.0], by: 0
    end

    assert_spot [0, 2, -7], played
    assert_in_the_middle(played)
  end

  # The spot goes up and down a little on every pass, so the distance out is read afresh on every
  # pass. A reading that was short or long by a hair each time would fall into the spot or away
  # from it. One viewer goes round as it watches and the other stays on its side.
  def test_circling_a_spot_that_moves_keeps_its_distance
    played = play_game(3600) do |eye|
      still = viewer :still, at: [3.0, 6.0, -4.0]
      bob = 0.0
      count = 0
      round = 0.0
      stayed = 0.0
      game_loop do
        count = (count + 1) & 63
        if count < 32
          bob += 0.01
        else
          bob -= 0.01
        end
        eye.orbit :left, around: [0.0, bob, 0.0], by: 0.1
        still.orbit :left, around: [0.0, bob, 0.0], by: 0
        round = (eye.spot[0] * eye.spot[0]) + (eye.spot[2] * eye.spot[2])
        stayed = (still.spot[0] * still.spot[0]) + (still.spot[2] * still.spot[2])
      end
    end

    assert_in_delta 7, Math.sqrt(played[:round]), 0.01
    assert_in_delta 5, Math.sqrt(played[:stayed]), 0.01
  end

  def test_circling_a_new_spot_turns_to_it_from_where_the_viewer_is
    played = play(12) do |eye, passes|
      across = 0
      across = 2 if passes >= 5
      eye.orbit :left, around: [across, 0, 0], by: 0
    end

    assert_spot [0, 6, -7], played
    assert_operator arrow(played, :ahead)[0], :>, 0.1, "turned east to the new spot"
  end

  # --- glide_to ---

  BOARD = [0.0, 0.0, 0.0].freeze
  NEAR_SIDE = [0.0, 6.0, -7.0].freeze
  FAR_SIDE = [0.0, 6.0, 7.0].freeze

  # Looks at the board, then on the first pass asks for a glide to the far side over 60 frames.
  private def swing
    play(90) do |eye, passes|
      eye.look_at [0.0, 0.0, 0.0] if passes == 0
      eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: 60 if passes == 0
    end
  end

  def test_a_glide_to_the_other_side_goes_round_the_board_and_arrives
    played = swing

    assert_equal 60, played[:glided]
    assert_spot FAR_SIDE, played, within: 0
    assert_in_the_middle(played)
    assert_looked_at_the_middle_throughout(played)
    # Half way round, out to the viewer's left, not over the middle of the board.
    assert_in_delta(-7, played[:half_x], 0.05)
    assert_in_delta 6, played[:half_y], 0.05
    assert_in_delta 0, played[:half_z], 0.05
    assert_operator played[:biggest_move], :<, 0.6, "no step of the glide is a jump"
    # A tenth of the way through it has hardly gone: a steady pace would be 2 across by then.
    assert_operator played[:early_x], :>, -1.0
  end

  def test_a_glide_asked_for_again_half_way_turns_back_from_there
    played = play_game(160) do |eye|
      passes = 0
      frame = 0
      side = 7.0
      once_a_frame { frame += 1 }
      game_loop do
        side = -7.0 if frame >= 30
        eye.look_at [0.0, 0.0, 0.0] if passes == 0
        eye.glide_to [0.0, 6.0, side], looking_at: [0.0, 0.0, 0.0], frames: 60
        passes += 1
      end
    end

    assert_spot NEAR_SIDE, played, within: 0
    assert_looked_at_the_middle_throughout(played)
    assert_operator played[:biggest_move], :<, 0.6, "it goes on from where it was"
    assert_operator played[:glided], :>, 75, "the glide back is a whole one, from where it had got to"
  end

  # Asked on every pass, the same glide arrives on time and then stays done.
  def test_the_same_glide_asked_on_every_pass_carries_on_and_stays_done
    played = play(90) { |eye| eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: 60 }

    assert_equal 60, played[:glided]
    assert_spot FAR_SIDE, played, within: 0
  end

  def test_a_glide_takes_numbers_the_game_keeps
    played = play_game(50) do |eye|
      side = 0
      length = 0
      game_loop do
        side = 7
        length = 20
        eye.glide_to [side, 6, 0], looking_at: [0, 0, 0], frames: length
      end
    end

    assert_equal 20, played[:glided]
    assert_spot [7, 6, 0], played, within: 0
    assert_in_the_middle(played)
  end

  def test_a_glide_in_seconds
    played = play(40) do |eye, passes|
      eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], duration: 0.5 if passes == 0
    end

    assert_equal 30, played[:glided]
  end

  # The whole turn falls on the last frame here, so a glide that stood the viewer in its place and
  # left it facing the way it was would show.
  def test_a_glide_of_one_frame_arrives_looking_at_the_spot
    played = play(10) do |eye, passes|
      eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: 1 if passes == 0
    end

    assert_spot([0.0, 6.0, 7.0], played)
    assert_in_the_middle(played)
  end

  # From a viewer that was not looking at the board, the facing comes round as it goes: no frame,
  # the first one among them, jumps.
  def test_a_glide_starts_from_the_way_the_viewer_faces
    played = play(90) do |eye, passes|
      eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: 60 if passes == 0
    end

    assert_in_the_middle(played)
    # Looking down at the board from the start would turn the arrow ahead by two thirds at once.
    assert_operator played[:biggest_turn], :<, 0.1
  end

  def test_a_glide_to_look_straight_down_keeps_the_way_round
    played = play(50) do |eye, passes|
      eye.look_at [0.0, 0.0, 0.0] if passes == 0
      eye.glide_to [0.0, 8.0, 0.0], looking_at: [0.0, 0.0, 0.0], frames: 30 if passes == 0
    end

    assert_spot [0, 8, 0], played, within: 0
    assert_equal [0, 0, 1], arrow(played, :up).map(&:round)
    [played[:mx_low], played[:mx_high]].each { |x| assert_in_delta played[:half_width], x, PIXEL }
    [played[:my_low], played[:my_high]].each { |y| assert_in_delta played[:half_height], y, PIXEL }
  end

  def test_moving_the_viewer_stops_a_glide_where_it_is_put
    played = play(40) do |eye, passes|
      eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: 60 if passes == 0
      eye.at 1.0, 2.0, 3.0 if passes == 2
    end

    assert_operator played[:glided], :<, 60
    assert_spot [1, 2, 3], played, within: 0
  end

  # A viewer east of the board glides to a place further out, lower and north of it. The short
  # way round is by the north east; the long way would pass south.
  def test_a_glide_takes_the_short_way_and_changes_distance_and_height_as_it_goes
    played = play(90) do |eye, passes|
      eye.at 7.0, 6.0, 0.0 if passes == 0
      eye.look_at [0.0, 0.0, 0.0] if passes == 0
      eye.glide_to [0.0, 3.0, 12.0], looking_at: [0.0, 0.0, 0.0], frames: 60 if passes == 2
    end

    assert_spot [0, 3, 12], played, within: 0
    assert_in_delta 6.72, played[:half_x], 0.1
    assert_in_delta 4.5, played[:half_y], 0.1
    assert_in_delta 6.72, played[:half_z], 0.1
    assert_operator played[:biggest_move], :<, 0.6, "no step of the glide is a jump"
  end

  # A viewer facing east, away from the board's side, turns to it over the glide.
  def test_a_glide_from_a_viewer_turned_aside_turns_a_little_each_frame
    played = play(90) do |eye, passes|
      eye.turn :right, by: 90 if passes == 0
      eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: 60 if passes == 2
    end

    assert_in_the_middle(played)
    assert_operator played[:biggest_turn], :<, 0.1
  end

  def test_a_glide_to_the_same_place_looking_somewhere_else_turns_there
    played = play(60) do |eye, passes|
      across = 0
      across = 7 if passes >= 30
      eye.glide_to [0.0, 6.0, 7.0], looking_at: [across, 0, 0], frames: 10
    end

    assert_spot FAR_SIDE, played, within: 0
    assert_operator arrow(played, :ahead)[0], :>, 0.3, "turned east to what it now looks at"
  end

  # The move and the new length come 20 and 30 frames in, counted by the frame: a slow console's
  # pass takes several.
  def test_a_move_by_the_game_too_small_to_see_in_one_frame_still_stops_a_glide
    played = play_game(90) do |eye|
      frame = 0
      moved = 0
      once_a_frame { frame += 1 }
      game_loop do
        eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: 60 if moved == 0
        if frame >= 20 && moved == 0
          eye.move :up, by: 0.05
          moved = 1
        end
      end
    end

    assert_operator played[:glided], :<, 60
    assert_operator spot(played)[2], :<, 6, "it did not arrive"
  end

  def test_the_same_view_asked_with_a_new_length_starts_again_with_it
    played = play_game(60) do |eye|
      frame = 0
      length = 300
      once_a_frame { frame += 1 }
      game_loop do
        length = 10 if frame >= 30
        eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: length
      end
    end

    assert_spot FAR_SIDE, played, within: 0
    assert_operator played[:glided], :<, 60, "the 300 frames it was first given are not gone through"
  end

  def test_a_glide_to_the_view_the_viewer_already_has_does_not_run
    played = play(20) do |eye, passes|
      eye.look_at [0.0, 0.0, 0.0] if passes == 0
      eye.glide_to [0.0, 6.0, -7.0], looking_at: [0.0, 0.0, 0.0], frames: 60
    end

    assert_equal 0, played[:glided]
    assert_spot NEAR_SIDE, played, within: 0
  end

  # --- what is refused ---

  private def refusal(&each_pass) = assert_raises(ArgumentError) { play(1, &each_pass) }.message

  def test_a_spot_that_is_not_three_numbers_is_refused
    assert_match(/across, up and ahead/, refusal { |eye| eye.look_at [1, 2] })
    assert_match(/across, up and ahead/, refusal { |eye| eye.orbit :left, around: 3, by: 1 })
    assert_match(/across, up and ahead/, refusal { |eye| eye.glide_to [0, 0, 0], looking_at: "board", frames: 3 })
    assert_match(/8191/, refusal { |eye| eye.look_at [9000, 0, 0] })
  end

  def test_a_viewer_given_as_a_spot_is_named_and_its_spot_asked_for
    message = refusal do |eye|
      other = viewer :other, at: [0.0, 0.0, 0.0]
      eye.look_at other
    end

    assert_match(/the viewer :other/, message)
    assert_match(/\.spot/, message)
  end

  def test_a_glide_longer_than_a_number_holds_is_refused
    assert_match(/2147483647/, refusal { |eye| eye.glide_to [0, 6, 7], looking_at: [0, 0, 0], frames: 2**40 })
  end

  def test_circling_up_is_refused
    assert_match(/:left, :right/, refusal { |eye| eye.orbit :up, around: [0, 0, 0], by: 1 })
  end

  def test_a_glide_of_no_length_is_refused
    assert_match(/frames:/, refusal { |eye| eye.glide_to [0, 6, 7], looking_at: [0, 0, 0] })
    assert_match(/positive/, refusal { |eye| eye.glide_to [0, 6, 7], looking_at: [0, 0, 0], frames: 0 })
    assert_match(/not both/, refusal { |eye| eye.glide_to [0, 6, 7], looking_at: [0, 0, 0], frames: 3, duration: 1 })
  end
end
