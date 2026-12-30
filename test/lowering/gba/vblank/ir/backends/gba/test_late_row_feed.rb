# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# Rows fed to the display on a pass that runs past the gap between pictures. A light's window
# edges and a bent background's scroll are a number a row, moved into their register by an engine
# that copies one number at the end of each line. The engine walks on through memory until it is
# stopped and started again, which reloads where it reads from (GBATEK, "GBA DMA Transfers": the
# source address is not reloaded on a repeat). So it is started again at the start of every gap,
# from the screen's interrupt, whether or not the game has got as far as its wait. A picture drawn
# while a pass runs late shows the rows last worked out. Where another interrupt runs long and the
# screen's is answered after a picture has begun, the lines already drawn keep what they showed
# (test_late_row_feed_held_up.rb has the lines after them).
#
# A light's rows are worked out into a table the display never reads, and copied across whole. A
# bend's are worked out in the table the display is fed from, so the picture drawn while that work
# is still running joins the rows written to the rows not yet written.

# A scene that is one background, bent its own way.
class LateRowFeedScene < VBlank::Scene
  def initialize(name, tiles, by, offsets)
    background(name, tiles: tiles, map: Array.new(20) { "#" * 30 }).scroll_each_row { |row| (row / by) % offsets }
  end

  def update = nil
end

module LateRowFeedGames
  Reference = VBlank::IR::Backends::Reference

  # One frame the console showed, with the pass the game was in as the frame ended, and how many
  # gaps had caught a bend's rows half written.
  Shown = Data.define(:picture, :pass, :caught)

  # A frame that joins two pictures: down its rows it changes between +first+ and +second+ as many
  # times as +joins+ says, starting with +first+.
  Joined = Data.define(:first, :second, :joins)

  # The lines a late pass waits for, one after the other, to run past the start of one gap between
  # pictures: a line of the picture, then a line of the gap after it.
  PICTURE_LINE = 100
  GAP_LINE = 170
  LINE_BEFORE_GAP = 159 # a pass that ends here works the light's rows out across the gap's start
  SHOWN_AT_LINE = 80    # a pass that ends here shows its light at once, part way down a picture
  CAUGHT_ROW = 80       # the row a bend's block waits at, half its table written
  RADIUS = 60
  BEND_PHASES = 8
  LIGHT_PLACES = 16
  SCENE_TURN = 6        # passes each of the two scenes stays up
  IRIS_FROM = 120
  IRIS_STEP = 2

  # A game that waits +late+ pictures' worth at the end of every fourth pass, read off the console's
  # line counter so it takes the same time however the game is lowered; none where +late+ is nought,
  # which the interpreter plays as the answer key. Each wait ends on +end_line+. With +catching+,
  # the first bend's block waits part way through its rows on every fourth pass, across the start of
  # a gap, and counts in :caught that it has. It goes on in the next picture (:picture) or in the
  # gap after that one (:gap). +kind+ says what is fed a row at a time:
  #
  # - :light, a white room under a light, moving sideways a step a pass with +moving+.
  # - :shown_now, the same, shown at once by each pass (Spotlight#show_now), after its wait.
  # - :iris, a circle that shows nothing outside it, closing a step a frame.
  # - :bend, stripes under a bend whose offsets step down the screen, moving a step a pass with
  #   +moving+.
  # - :light_and_bend, both at once.
  # - :scenes, two scene objects that take turns, each with a background of its own that bends its
  #   own way, both on the console's same layer.
  # - :four_feeds, a light over three bending layers, one more than there are engines, so the
  #   interrupt on every line carries the rows. With +moving+, only the first of its bends moves.
  private def fed_game(kind, late:, moving: false, catching: nil, end_line: GAP_LINE)
    radius = RADIUS
    places = LIGHT_PLACES
    phases = BEND_PHASES
    turn = SCENE_TURN
    picture_line = PICTURE_LINE
    gap_line = GAP_LINE
    caught_row = CAUGHT_ROW
    iris_from = IRIS_FROM
    iris_step = IRIS_STEP
    compiled_program do
      extend(VBlank::Builder::Debug) # read_scanline
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      image(:band, "." => :transparent, "#" => :green) { (["###....."] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      tiles :stripes, "#" => :bar
      tiles :bands, "#" => :band
      pass = 0
      state = 0
      shift = 0
      x = 120
      holding = 0
      caught = 0
      if kind == :scenes
        first = scene LateRowFeedScene, :water, :stripes, 8, 8
        second = scene LateRowFeedScene, :sand, :bands, 4, 6
      end
      background :room, tiles: :set, map: ["#" * 32] * 32 if %i[light iris shown_now].include?(kind)
      layers = { bend: 1, light_and_bend: 1, four_feeds: 3 }.fetch(kind, 0)
      layers.times do |number|
        water = background :"layer#{number}", tiles: :stripes, map: Array.new(20) { "#" * 30 }
        water.scroll_each_row do |row|
          if holding == 1 && row == caught_row && number == 0
            line = read_scanline
            while line != picture_line
              line = read_scanline
            end
            while line != gap_line
              line = read_scanline
            end
            caught += 1
            while line != picture_line
              line = read_scanline
            end
            if catching == :gap
              while line != gap_line
                line = read_scanline
              end
            end
          end
          ((row / 8) + number + (number == 0 ? shift : 0)) % 8
        end
      end
      lit = %i[light light_and_bend four_feeds shown_now].include?(kind)
      spotlight at: [x, 80], radius: radius, dark: 100 if lit
      spotlight outside: :nothing if kind == :iris
      game_loop do
        pass += 1
        holding = (pass % 4 == 0 ? 1 : 0) if catching
        x = 80 + ((pass % places) * 4) if moving
        spotlight.move_to(x, 80) if moving && %i[light shown_now].include?(kind)
        shift = pass % phases if moving
        state = 1 - state if kind == :scenes && pass % turn == 0
        iris_out at: [120, 80], from: iris_from, by: iris_step if kind == :iris && pass == 1
        if late.positive? && pass % 4 == 0
          late.times do
            line = read_scanline
            while line != picture_line
              line = read_scanline
            end
            while line != end_line
              line = read_scanline
            end
          end
        end
        spotlight.show_now if kind == :shown_now
        if kind == :scenes
          case state
          when 0 then first.update
          when 1 then second.update
          end
        end
      end
    end
  end

  # The interpreter's picture after +count+ passes of +program+.
  private def interpreted_picture(program, count)
    screen = Reference.new.run(program, frames: count).screen
    Array.new(160 * 240) { |at| screen.pixel(at % 240, at / 240) }
  end

  # The interpreter's picture for each of +counts+ passes, for a game whose picture comes round
  # every +period+ passes after its first.
  private def interpreted_pictures(program, counts, period: 1)
    made = {}
    counts.map do |count|
      same = count < 2 ? count : ((count - 2) % period) + 2
      made[same] ||= interpreted_picture(program, same)
    end
  end

  # The +frames+ frames the console shows from pass 4, the first late one.
  private def shown_frames(program, frames:, name:)
    rom = assemble_rom(program, name: name)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0, vars: rom.var_addresses)
    reader.step while reader.var(:pass) < 3
    Array.new(frames) do
      reader.step
      Shown.new(picture: reader.frame_gba, pass: reader.var(:pass),
                caught: rom.var_addresses.key?(:caught) ? reader.var(:caught) : 0)
    end
  end

  # The pass the game is in on each of +frames+ frames from pass 4, where every fourth pass takes
  # +late+ frames more than one.
  private def passes_on_frames(frames, late:)
    (4..).lazy.flat_map { |pass| [pass] * ((pass % 4).zero? ? 1 + late : 1) }.first(frames)
  end

  # Each frame shows its entry of +expected+: a picture whole, or a Joined one.
  private def assert_frames_show(expected, shown, what)
    wrong = shown.each_index.reject { |at| shows?(shown[at].picture, expected[at]) }

    assert wrong.empty?,
           "#{what}: frames #{wrong.first(8).inspect} of #{wrong.size} are not what they must show " \
           "(rows differing: #{wrong.first(4).map { |at| rows_differing(expected[at], shown[at].picture) }.inspect})"
  end

  private def shows?(picture, expected)
    return picture == expected unless expected.is_a?(Joined)

    picture != expected.first && picture != expected.second &&
      joins(picture, expected.first, expected.second) == expected.joins
  end

  # How many times +picture+, read down its rows, changes between the rows of +first+ and of
  # +second+, starting with +first+; nil where a row is from neither.
  private def joins(picture, first, second)
    sources = [first, second]
    from = 0
    changes = 0
    160.times do |row|
      next if row_of(picture, row) == row_of(sources[from], row)

      from = 1 - from
      return nil unless row_of(picture, row) == row_of(sources[from], row)

      changes += 1
    end
    changes
  end

  private def row_of(picture, row) = picture[row * 240, 240]

  private def rows_differing(expected, shown)
    whole = expected.is_a?(Joined) ? expected.second : expected
    (0...160).count { |row| row_of(whole, row) != row_of(shown, row) }
  end
end

class TestLateRowFeed < Minitest::Test
  include CompiledProgram
  include LateRowFeedGames

  FRAMES = 40
  BLACK = Array.new(160 * 240, 0).freeze

  def setup
    require_emulator!
  end

  def test_a_still_light_stays_whole_when_a_pass_runs_a_frame_late = assert_stays_still(:light, late: 1)

  def test_a_still_light_stays_whole_when_a_pass_runs_several_frames_late = assert_stays_still(:light, late: 3)

  def test_a_bent_background_stays_whole_when_a_pass_runs_a_frame_late = assert_stays_still(:bend, late: 1)

  def test_a_bent_background_stays_whole_when_a_pass_runs_several_frames_late = assert_stays_still(:bend, late: 3)

  def test_a_light_and_a_bend_at_once_stay_whole_when_passes_run_late
    assert_stays_still(:light_and_bend, late: 1)
  end

  def test_rows_fed_by_the_interrupt_on_every_line_stay_whole_when_passes_run_late
    assert_stays_still(:four_feeds, late: 2)
  end

  def test_a_moving_light_shows_each_passes_circle_in_turn_when_passes_run_late
    assert_moves_in_turn(:light, period: LateRowFeedGames::LIGHT_PLACES)
  end

  def test_a_moving_bend_shows_each_passes_rows_in_turn_when_passes_run_late
    assert_moves_in_turn(:bend, period: LateRowFeedGames::BEND_PHASES)
  end

  # The pass ends just before a gap, so the light's rows are being worked out as the gap starts.
  def test_a_light_still_being_worked_out_as_a_gap_starts_shows_a_whole_circle
    program = fed_game(:light, late: 1, moving: true, end_line: LateRowFeedGames::LINE_BEFORE_GAP)
    shown = shown_frames(program, frames: FRAMES, name: "MIDLIGHT")

    assert_equal passes_on_frames(FRAMES, late: 1), shown.map(&:pass)
    answers = interpreted_pictures(fed_game(:light, late: 0, moving: true), shown.map(&:pass),
                                   period: LateRowFeedGames::LIGHT_PLACES)
    assert_frames_show(answers, shown, "a moving light caught")
  end

  # The first frame of a late pass is the last pass's circle. On the second the pass shows its own,
  # part way down the picture: the old circle above that line, the new one below it.
  def test_a_light_shown_at_once_by_a_late_pass_joins_the_old_circle_to_the_new_once
    program = fed_game(:shown_now, late: 1, moving: true, end_line: LateRowFeedGames::SHOWN_AT_LINE)
    shown = shown_frames(program, frames: FRAMES, name: "NOWLATE")

    assert_equal passes_on_frames(FRAMES, late: 1), shown.map(&:pass)
    key = fed_game(:shown_now, late: 0, moving: true)
    own = interpreted_pictures(key, shown.map(&:pass), period: LateRowFeedGames::LIGHT_PLACES)
    before = interpreted_pictures(key, shown.map { |frame| frame.pass - 1 }, period: LateRowFeedGames::LIGHT_PLACES)
    expected = shown.each_index.map do |at|
      next own[at] unless (shown[at].pass % 4).zero?
      next before[at] unless at.positive? && shown[at - 1].pass == shown[at].pass

      LateRowFeedGames::Joined.new(first: before[at], second: own[at], joins: 1)
    end
    assert_equal 8, expected.grep(LateRowFeedGames::Joined).size
    assert_frames_show(expected, shown, "a light shown at once")
  end

  # A circle closing, on a light that shows nothing outside it. It closes a step for each frame that
  # has gone by, so each late pass leaves it a step further on.
  def test_an_iris_closes_by_the_frames_gone_by_and_stays_a_whole_circle_when_passes_run_late
    shown = shown_frames(fed_game(:iris, late: 1), frames: FRAMES, name: "IRIS")

    assert_equal passes_on_frames(FRAMES, late: 1), shown.map(&:pass)
    steps = shown.map { |frame| frame.pass + ((frame.pass - 2) / 4) }
    assert_frames_show(interpreted_pictures(fed_game(:iris, late: 0), steps, period: 1_000), shown, "an iris")
  end

  # One pass in every twelve both runs late and changes scene. It changes after its wait, so the
  # frames of the wait show the last scene still. The arriving scene's pictures go up with its
  # layers held off, and there is too little of the gap left to finish, so the layers come on at
  # the gap after and the pass's last frame is black.
  def test_two_scenes_each_keep_their_own_bend_when_passes_run_late
    key = fed_game(:scenes, late: 0)
    [1, 3].each do |late|
      shown = shown_frames(fed_game(:scenes, late: late), frames: FRAMES * 2, name: "TWOS#{late}")

      assert_equal passes_on_frames(FRAMES * 2, late: late), shown.map(&:pass)
      period = LateRowFeedGames::SCENE_TURN * 2
      answers = interpreted_pictures(key, shown.map(&:pass), period: period)
      before = interpreted_pictures(key, shown.map { |frame| frame.pass - 1 }, period: period)
      switching = shown.each_index.select { |at| (shown[at].pass % 12).zero? }
      after = passes_on_frames(shown.size + 1, late: late).drop(1)
      black, waiting = switching.partition { |at| after[at] != shown[at].pass }
      waiting.each { |at| answers[at] = before[at] }
      black.each { |at| answers[at] = BLACK }
      assert_equal late == 1 ? 5 : 3, black.size, "one black frame for each late change of scene"
      assert_frames_show(answers, shown, "two scenes, #{late} late")
      assert_operator answers.uniq.size, :>, 2, "both scenes came up"
    end
  end

  # The bend's work waits half way down its rows, across the start of a gap, and goes on in the gap
  # after. The frame drawn while it waits and the one drawn after the gap it waits across show the
  # rows written so far above the rows not yet written.
  def test_a_bend_still_being_worked_out_as_a_gap_starts_joins_the_new_rows_to_the_old_once
    assert_caught_joins(:bend, catching: :gap, after_the_gap: 1, extra: 2, catches: 7)
  end

  def test_the_interrupt_on_every_line_joins_a_bend_still_being_worked_out_the_same_way
    assert_caught_joins(:four_feeds, catching: :gap, after_the_gap: 1, extra: 2, catches: 7)
  end

  # Where the work goes on during the picture after the gap instead, it passes the display, and the
  # rows below that line are new again.
  def test_a_bend_worked_out_on_into_the_next_picture_shows_no_row_but_the_old_and_the_new
    assert_caught_joins(:bend, catching: :picture, after_the_gap: 2, extra: 1, catches: 8)
  end

  private def assert_stays_still(kind, late:)
    shown = shown_frames(fed_game(kind, late: late), frames: FRAMES, name: "STILL#{late}")

    assert_equal passes_on_frames(FRAMES, late: late), shown.map(&:pass)
    assert_frames_show(interpreted_pictures(fed_game(kind, late: 0), shown.map(&:pass)), shown, "#{kind}, #{late} late")
  end

  private def assert_moves_in_turn(kind, period:)
    key = fed_game(kind, late: 0, moving: true)
    [1, 2].each do |late|
      shown = shown_frames(fed_game(kind, late: late, moving: true), frames: FRAMES, name: "MOVE#{late}")

      assert_equal passes_on_frames(FRAMES, late: late), shown.map(&:pass)
      answers = interpreted_pictures(key, shown.map(&:pass), period: period)
      assert_frames_show(answers, shown, "a moving #{kind}, #{late} late")
      assert_operator answers.uniq.size, :>, 3, "the #{kind} moved"
    end
  end

  # Of +catches+ gaps that start while a bend's rows are half written, the frame drawn while the
  # work waits joins the rows written, which are the next pass's, to the rows not yet written once;
  # the one drawn after the gap changes between them +after_the_gap+ times. Every fourth pass
  # takes +extra+ frames more than one.
  private def assert_caught_joins(kind, catching:, after_the_gap:, extra:, catches:)
    shown = shown_frames(fed_game(kind, late: 0, moving: true, catching: catching), frames: FRAMES, name: "CAUGHT")
    key = fed_game(kind, late: 0, moving: true)
    passes = passes_on_frames(FRAMES, late: extra)

    assert_equal passes, shown.map(&:pass)
    expected = interpreted_pictures(key, passes, period: LateRowFeedGames::BEND_PHASES)
    written = interpreted_pictures(key, passes.map { |pass| pass + 1 }, period: LateRowFeedGames::BEND_PHASES)
    caught = shown.each_index.select { |at| at.positive? && shown[at].caught > shown[at - 1].caught }

    assert_equal catches, caught.size, "gaps that caught the rows half written"
    caught.each do |at|
      new_rows = written[at - 1]
      old_rows = expected[at - 1]
      expected[at - 1] = LateRowFeedGames::Joined.new(first: new_rows, second: old_rows, joins: 1)
      expected[at] = LateRowFeedGames::Joined.new(first: new_rows, second: old_rows, joins: after_the_gap)
    end
    assert_frames_show(expected, shown, "#{kind} caught")
  end
end
