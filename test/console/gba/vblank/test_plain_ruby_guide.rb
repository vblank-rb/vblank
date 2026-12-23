# frozen_string_literal: true

require "test_helper"
require "written_examples"

# The words after ```ruby on a fence, which the docs site reads and a reader does not see:
# `picture=still|once|loop`, `frames=N`, `sound=...`, and `hold=right:20-45,left:70-110` for the
# buttons held while the picture is made. Frames count from 1 and both ends are held.
GuideMarker = Data.define(:presses, :problem) do
  self::Press = Data.define(:button, :frames)
  self::FRAMES_WHERE_NONE_IS_GIVEN = 120
  self::BUTTON_NAMES = Ractor.make_shareable((VBlank::IR::Buttons::NAMES + VBlank::IR::Buttons::OTHER_NAMES.keys).map(&:to_s))

  def self.parse(marker)
    settings = {}
    marker.split.each do |part|
      name, value = part.split("=", 2)
      return new(presses: [], problem: "#{part.inspect} is not a part of a fence") unless value && %w[picture frames sound hold].include?(name)

      settings[name] = value
    end
    problem = picture_problem(settings)
    return new(presses: [], problem: problem) if problem
    return new(presses: [], problem: nil) unless settings.key?("hold")

    parse_presses(settings["hold"], (settings["frames"] || self::FRAMES_WHERE_NONE_IS_GIVEN).to_i)
  end

  def self.picture_problem(settings)
    return "picture= is still, once or loop" if settings.key?("picture") && !%w[still once loop].include?(settings["picture"])
    return "frames= is a number" if settings.key?("frames") && !settings["frames"].match?(/\A\d+\z/)
    return unless settings.key?("hold")
    return "hold= goes only with a picture=" unless settings.key?("picture")

    "hold= does not go with sound=" if settings.key?("sound")
  end

  def self.parse_presses(text, frames)
    presses = text.split(",", -1).map do |press|
      found = press.match(/\A(\w+):(\d+)-(\d+)\z/)
      return new(presses: [], problem: "#{press.inspect} is not written as button:first-last") unless found

      button, first, last = found[1], found[2].to_i, found[3].to_i
      return new(presses: [], problem: "#{button} is not a button") unless self::BUTTON_NAMES.include?(button)
      return new(presses: [], problem: "#{press}: the frames are 1 to #{frames}, first to last") unless first >= 1 && first <= last && last <= frames

      self::Press.new(button.to_sym, first..last)
    end
    return new(presses: [], problem: "hold= is not written as button:first-last") if presses.empty?

    new(presses: presses, problem: nil)
  end
end

# The guide's games are for the Game Boy Advance, as its pictures show, so this plays on the runs
# that play games as one.
#
# PLAIN_RUBY.md, the published account of plain Ruby in a game, holds to what VBlank does: each of
# its Ruby examples is the body of a game block that builds and plays, and each one shown after
# "Refused:" is refused with the words quoted after "VBlank says:". A wrong rule in the guide is
# a failing test here.
class TestPlainRubyGuide < Minitest::Test
  include WrittenExamples

  # An example that makes a Struct sets a constant of Object, which only the main Ractor may.
  runs_on_the_main_ractor!

  GUIDE = VBlank.root.join("PLAIN_RUBY.md").read

  # Examples the compiler still refuses as "not built yet", by a pattern of their code, and what has
  # to be built. Each is one piece of open work and nothing here hides it: the test fails when the
  # example builds, and when the refusal is in other words, so its entry has to go.
  NOT_BUILT_YET = {
  }.freeze

  private def not_built_yet(example)
    return unless example.lead == "Refused:"

    NOT_BUILT_YET.find { |pattern, _| example.code.match?(pattern) }&.last
  end

  def test_no_work_listed_as_not_built_is_missing_from_the_guide
    codes = game_examples(GUIDE).select { |example| example.lead == "Refused:" }.map(&:code)

    NOT_BUILT_YET.each_key do |pattern|
      assert_equal 1, codes.count { |code| code.match?(pattern) }, "#{pattern.inspect} must match one Refused example"
    end
  end

  # A constant an example sets again, as another file's Struct has the same name, has the file's
  # value back once the example is done, so a test run after it still finds its own.
  def test_a_constant_an_example_sets_again_has_its_value_back
    example = Example.new(code: "GUIDE_RESTORE_PROBE = :set_by_example\ngame_loop { }\n", line: 1, lead: nil, quoted: nil, marker: "")
    Object.const_set(:GUIDE_RESTORE_PROBE, :original)
    Dir.mktmpdir { |folder| example_problem(example, folder) }

    assert_equal :original, Object.const_get(:GUIDE_RESTORE_PROBE)
  ensure
    Object.send(:remove_const, :GUIDE_RESTORE_PROBE) if Object.const_defined?(:GUIDE_RESTORE_PROBE) # rubocop:disable VBlank/ReachAround -- the probe is this test's own
  end

  # The guide shows no part of a game: every ```ruby example is built.
  private def shown_only = []

  # The first worked example that has +words+ in it, played for +frames+ with the buttons the
  # example's `hold=` presses on each frame, or +keys+ instead where given.
  private def play_example(words, frames:, keys: nil)
    example = game_examples(GUIDE).find { |found| found.code.include?(words) }
    presses = GuideMarker.parse(example.marker).presses
    before = constants_of_object
    Dir.mktmpdir do |folder|
      path = File.join(folder, "played.rb")
      File.write(path, whole_file?(example) ? example.code : "Played = VBlank.game(\"PLAYED\", consoles: %i[gba]) do\n#{example.code}end\n")
      player = game_player.input_each_frame { |frame| keys || presses.select { |press| press.frames.cover?(frame) }.map(&:button) }
      player.run(whole_game(path).program, frames: frames)
    end
  ensure
    forget_constants_since(before)
  end

  # The top left corner of the +color+ square on +played+'s screen.
  private def square_at(played, color)
    wanted = VBlank::Graphics::Color.resolve(color)
    (0...160).each do |y|
      x = (0...240).find { |across| played.screen.pixel(across, y) == wanted }
      return [x, y] if x
    end
    nil
  end

  def test_the_basket_catches_two_apples_with_the_presses_the_picture_shows
    assert_equal 2, play_example("Catch =", frames: 150)[:score]
  end

  def test_a_basket_that_moves_away_misses_the_apple
    away = play_example("Catch =", frames: 90, keys: [:left])

    assert_equal 0, away[:score]
    assert_equal 0, away[:basket]
  end

  def test_the_wave_slides_along
    refute_equal square_at(play_example("Math.sin", frames: 4), :cyan),
                 square_at(play_example("Math.sin", frames: 10), :cyan)
  end

  def test_the_score_goes_up_and_the_lives_go_down_as_the_square_crosses
    played = play_example("lives -= 1", frames: 120)

    assert_equal 40, played[:score]
    assert_equal 2, played[:lives]
  end

  def test_the_press_starts_the_run
    assert_nil square_at(play_example("PRESS A", frames: 20), :red)
    refute_nil square_at(play_example("PRESS A", frames: 60), :red)
  end

  def test_the_bars_rise
    refute_equal square_at(play_example("tall = ", frames: 4), :cyan),
                 square_at(play_example("tall = ", frames: 14), :cyan)
  end

  def test_six_balls_move_and_stay_on_the_screen
    early = square_at(play_example("Ball = Struct", frames: 10), :red)
    later = square_at(play_example("Ball = Struct", frames: 20), :red)

    assert_equal [20, 10], [later[0] - early[0], later[1] - early[1]]

    long_after = play_example("Ball = Struct", frames: 400)
    %i[red yellow green cyan magenta white].each { |color| refute_nil square_at(long_after, color), "#{color} left" }
  end

  def test_the_tower_gains_a_block_for_each_a_and_loses_one_for_b
    tall = play_example("tower", frames: 60)

    %i[red yellow cyan].each { |color| refute_nil square_at(tall, color), "#{color} missing" }
    assert_nil square_at(play_example("tower", frames: 100), :cyan)
  end

  def test_the_objects_of_the_class_move
    refute_equal square_at(play_example("class Ball", frames: 4), :magenta),
                 square_at(play_example("class Ball", frames: 14), :magenta)
  end

  def test_every_example_builds_and_every_refusal_says_what_the_guide_quotes
    problems = example_problems(GUIDE, "PLAIN_RUBY.md")

    assert_empty problems, problems.join("\n")
  end

  # A fence that is not ```ruby or a quoted message's plain one would not be built.
  def test_every_fenced_example_is_built
    openings = GUIDE.lines.grep(/\A```/).each_slice(2).map { |opening, _| opening.strip }
    ruby = openings.count { |fence| fence == "```ruby" || fence.start_with?("```ruby ") }

    assert_empty openings.reject { |fence| fence == "```" || fence == "```ruby" || fence.start_with?("```ruby ") }
    assert_equal ruby, game_examples(GUIDE).length
    assert_operator ruby, :>, 0
  end

  def test_every_fence_marker_keeps_the_rules
    problems = ruby_examples(GUIDE).filter_map do |example|
      problem = GuideMarker.parse(example.marker).problem
      "PLAIN_RUBY.md:#{example.line} #{problem}" if problem
    end

    assert_empty problems, problems.join("\n")
  end

  # One wrong fence of each kind is seen to fail, and right ones pass.
  def test_a_wrong_fence_marker_is_found
    wrong = {
      "picture=loop hold=jump:1-2" => "not a button",
      "picture=loop hold=a:5-4" => "frames",
      "picture=loop hold=a:0-4" => "frames",
      "picture=loop frames=30 hold=a:20-31" => "frames",
      "picture=loop hold=a:100-121" => "frames",
      "picture=loop hold=a:3" => "not written",
      "picture=loop hold=" => "not written",
      "picture=loop hold=a:1-2, left:3-4" => "not a part",
      "hold=a:1-2" => "picture",
      "picture=loop sound=yes hold=a:1-2" => "sound",
      "picture=moving" => "picture",
      "picture=loop frames=many" => "frames",
    }

    wrong.each do |marker, words|
      assert_includes GuideMarker.parse(marker).problem.to_s, words, marker
    end
    ["", "picture=loop", "picture=still frames=30 hold=a:30-30,cross:1-30,a:2-9", "sound=yes"].each do |marker|
      assert_nil GuideMarker.parse(marker).problem, marker
    end
  end
end
