# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# `eye.heading`: the way the viewer looks round the compass, in degrees. 0 is along the place's
# own ahead, and it grows as the viewer turns to its right.
class TestViewerHeading < Minitest::Test
  include CompiledGame

  # A turn is a few dozen products of fractions, which takes a console with no multiply
  # instruction several frames, so a game that makes hundreds of small turns makes a few a pass.
  TURNS_A_PASS = 9

  # The heading after the block has run once, the viewer handed to it, standing at [0, 1, -4] and
  # facing ahead.
  private def heading_after(&body)
    program = compiled_game("HEADING") do
      eye = viewer :eye, at: [0.0, 1.0, -4.0]
      seen = -1.0
      done = 0
      game_loop do
        if done == 0
          instance_exec(eye, &body)
          done = 1
        end
        seen = eye.heading
      end
    end
    game_player.run(program, frames: 4)[:seen]
  end

  def test_a_viewer_that_has_not_turned_looks_at_nought
    assert_equal 0, heading_after { |_eye| nil }
  end

  def test_turning_right_grows_the_heading_and_turning_left_comes_round_from_360
    assert_equal 90, heading_after { |eye| eye.turn :right, by: 90 }
    assert_equal 270, heading_after { |eye| eye.turn :left, by: 90 }
    assert_equal 180, heading_after { |eye| eye.turn :right, by: 180 }
  end

  def test_looking_at_a_spot_heads_that_way
    assert_equal 90, heading_after { |eye| eye.look_at [8.0, 1.0, -4.0] }
    assert_equal 180, heading_after { |eye| eye.look_at [0.0, 1.0, -9.0] }
    assert_equal 270, heading_after { |eye| eye.look_at [-8.0, 1.0, -4.0] }
    assert_equal 45, heading_after { |eye| eye.look_at [4.0, -3.0, 0.0] }, "a spot below changes the tip alone"
  end

  # Going left round a spot, the viewer turns to its right to go on looking at it.
  def test_circling_left_round_a_spot_grows_the_heading
    assert_equal 90, heading_after { |eye| eye.orbit :left, around: [0.0, 1.0, 0.0], by: 90 }
    assert_equal 330, heading_after { |eye| eye.orbit :right, around: [0.0, 1.0, 0.0], by: 30 }
  end

  def test_tipping_and_rolling_leave_the_heading
    heading = heading_after do |eye|
      eye.turn :right, by: 45
      eye.turn :down, by: 30
      eye.roll :left, by: 20
    end

    assert_equal 45, heading
  end

  # Straight up or down there is no way round to read off where the viewer looks, so it is the
  # way it faced before it tipped, which its right arrow keeps.
  def test_looking_straight_up_or_down_keeps_the_way_faced
    assert_equal 30, heading_after { |eye| [eye.turn(:right, by: 30), eye.turn(:down, by: 90)] }
    assert_equal 300, heading_after { |eye| [eye.turn(:left, by: 60), eye.turn(:up, by: 90)] }
    assert_equal 90, heading_after { |eye| [eye.turn(:right, by: 90), eye.look_at([0.0, -5.0, -4.0])] }
  end

  def test_a_hair_left_of_ahead_reads_nought_and_not_a_hair_under_360
    assert_equal 0, heading_after { |eye| eye.turn :left, by: 0.05 }
    assert_equal Rational(2879, 8), heading_after { |eye| eye.turn :left, by: 0.1 }
  end

  # A degree at a time all the way round, the turns round off and the arrows end a little past
  # where they started. The heading is the arrows' own angle to the nearest eighth of a degree.
  def test_after_many_small_turns_the_heading_is_the_arrows_own
    program = compiled_game("ROUND") do
      eye = viewer :eye, at: [0.0, 1.0, -4.0]
      seen = -1.0
      turns = 0
      game_loop do
        if turns < 360
          eye.turn :right, by: 1
          turns += 1
        end
        seen = eye.heading
      end
    end
    played = game_player.run(program, frames: 364)
    across, ahead = %i[ahead_x ahead_z].map { |part| played[VBlank::Messages::MadeNames.make(:viewer_part, viewer: :eye, part: part)] }
    degrees = Math.atan2(across.to_f, ahead.to_f) * 180 / Math::PI

    assert_equal Rational((degrees * 8).round % (360 * 8), 8), played[:seen]
  end

  def test_a_heading_read_is_kept_while_the_viewer_turns_on
    program = compiled_game("KEPT") do
      eye = viewer :eye, at: [0.0, 1.0, -4.0]
      was = -1.0
      now = -1.0
      game_loop do
        before = eye.heading
        eye.turn :right, by: 10
        was = before
        now = eye.heading
      end
    end
    played = game_player.run(program, frames: 3)

    assert_equal 10, played[:now] - played[:was]
  end

  # The heading of a viewer turned to +way+, tipped +down+ degrees (negative is up) and rolled
  # +roll+ to the left, for each of the cases, and its right arrow's way round the compass.
  private def headings_of(cases)
    ways, downs, rolls = cases.transpose.map { |column| column.map(&:to_f) }
    count = cases.size
    program = compiled_game("ROLLED") do
      eye = viewer :eye, at: [0.0, 1.0, -4.0]
      headings = Array.new(count, -1.0)
      across = Array.new(count, 9.0)
      ahead = Array.new(count, 9.0)
      k = 0
      game_loop do
        if k < count
          eye.face right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1]
          eye.turn :right, by: ways[k]
          eye.turn :down, by: downs[k]
          eye.roll :left, by: rolls[k]
          headings[k] = eye.heading
          across[k] = eye.right_arrow[0]
          ahead[k] = eye.right_arrow[2]
          k += 1
        end
      end
    end
    played = game_player.run(program, frames: count + 3)
    right_ways = played.list(:across).zip(played.list(:ahead)).map { |x, z| Math.atan2(-z.to_f, x.to_f) * 180 / Math::PI % 360 }
    [played.list(:headings).map(&:to_f), right_ways]
  end

  # The heading is read from the ahead arrow until about a degree from straight up or down, so a
  # roll changes it no more than it does a level viewer's. Past straight up or down the viewer looks
  # back the way it came. Within an eighth of a degree: the step a heading is given to.
  def test_a_roll_does_not_change_the_heading_of_a_steeply_tipped_viewer
    cases = [[30, 80, 45], [30, 86.5, 45], [30, 88, 90], [30, 88, 45], [30, -86.5, 45], [30, -88, 90],
             [200, 88, -60], [200, -88, 135], [30, 95, 45], [30, -92, 45], [30, 92, 0], [30, 30, 180]]
    wanted = [30, 30, 30, 30, 30, 30, 200, 200, 210, 210, 210, 30]

    headings_of(cases).first.zip(wanted, cases).each do |heading, want, at|
      assert_in_delta want, heading, 0.125, "turned #{at[0]}, tipped #{at[1]}, rolled #{at[2]}"
    end
  end

  # Exactly straight up or down and rolled, there is no one way round: the right arrow gives it.
  def test_exactly_straight_up_or_down_a_roll_turns_the_heading_with_the_right_arrow
    headings, right_ways = headings_of([[30, 90, 45], [30, -90, 45], [30, 90, 0], [30, -90, 0]])

    headings.zip(right_ways, [345, 75, 30, 30]).each do |heading, right_way, want|
      assert_in_delta right_way, heading, 0.125
      assert_in_delta want, heading, 0.125
    end
  end

  # Many small turns leave a viewer tipped "straight down" a little past it, where the ahead arrow
  # points back the way the viewer came. The way it faced is what it goes on reading.
  def test_a_slow_pitch_to_straight_down_keeps_the_way_faced
    turning_passes = 360 / TURNS_A_PASS
    turns_a_pass = TURNS_A_PASS
    program = compiled_game("PITCH") do
      eye = viewer :eye, at: [0.0, 1.0, -4.0]
      seen = -1.0
      passes = 0
      game_loop do
        eye.turn :right, by: 30 if passes == 0
        repeat(turns_a_pass) { eye.turn :down, by: 0.25 } if passes < turning_passes
        seen = eye.heading
        passes += 1
      end
    end

    assert_in_delta 30, game_player.run(program, frames: turning_passes + 4)[:seen], 0.125
  end

  # look_at, orbit and glide_to hold a slower pitch still: a spot right below leaves the right
  # arrow where it was, and the picture does not spin half round.
  def test_looking_right_below_after_a_slow_pitch_does_not_turn_the_right_arrow
    [[360, 0.25], [1125, 0.08]].each do |steps, degrees|
      turning_passes = steps / TURNS_A_PASS
      turns_a_pass = TURNS_A_PASS
      program = compiled_game("BELOW") do
        eye = viewer :eye, at: [0.0, 1.0, -4.0]
        across = ahead = 9.0
        passes = 0
        game_loop do
          eye.turn :right, by: 30 if passes == 0
          repeat(turns_a_pass) { eye.turn :down, by: degrees } if passes < turning_passes
          eye.look_at [0.0, -5.0, -4.0] if passes == turning_passes
          passes += 1
          across = eye.right_arrow[0]
          ahead = eye.right_arrow[2]
        end
      end
      played = game_player.run(program, frames: turning_passes + 4)

      assert_in_delta Math.cos(Math::PI / 6), played[:across], 0.005, "#{steps} turns"
      assert_in_delta(-0.5, played[:ahead], 0.005, "#{steps} turns")
    end
  end

  # A game that does not ask for the heading holds nothing for it.
  def test_a_viewer_that_is_not_asked_holds_no_heading
    program = compiled_game("UNASKED") do
      eye = viewer :eye, at: [0.0, 1.0, -4.0]
      game_loop { eye.turn :right, by: 1 }
    end

    refute_match(/heading/, program.walk.select { |node| node.kind == :func }.map(&:name).join(" "))
  end
end
