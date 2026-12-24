# frozen_string_literal: true

require "test_helper"

# `fade_out`, `fade_in` and `flash_screen` with `by_channel: true`: the timed fade that counts each
# channel's 31 steps, `fade ..., by:` on the way out and `back_by:` on the way back. The rule is
# worked out here from the colours, and each run's checked player holds every frame to the
# interpreter.
class TestTimedFadeByChannel < Minitest::Test
  include SharedConstants

  TOP = 31
  BOTH_WAYS = %i[white black].freeze
  # A brick of three colours, so that every step toward white and toward black is a new picture:
  # one channel is at nought, one at 31.
  COLOURS = [[0, 17, 29], [31, 9, 3], [12, 26, 31]].freeze
  SPOTS = [[1, 1], [3, 1], [5, 1]].freeze

  WHITE_SCREEN = [0x7FFF] * 3
  OVER_6_FRAMES = [0, 6, 12, 18, 24, 31].freeze
  OVER_16_FRAMES = [0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 31].freeze
  # A console whose plain fade to black is its display's brightness runs every timed fade a frame
  # longer, full on the frame after its last step, and a fade by channel keeps its time.
  LONGER_RAMP = {
    6 => [0, 5, 10, 15, 20, 25, 31].freeze,
    16 => [0, 1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29, 31].freeze
  }.freeze

  private def picture(kind, n)
    COLOURS.map do |colour|
      r, g, b = colour.map do |c|
        case kind
        when :white_by then [c + n, TOP].min
        when :white_back then [TOP - n, c].max
        when :black_by then [c - n, 0].max
        when :black_back then [n, c].min
        else c
        end
      end
      shown(r | (g << 5) | (b << 10))
    end
  end

  # +color+ as the console shows it: cut to the bits its description says it keeps.
  private def shown(color) = VBlank::Console.described(console).shown(color)

  # A game that runs +events+ (a pass number to what is said on that pass) over the brick.
  private def game(events, built_for = console)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: built_for))
    builder.instance_eval do
      screen :tiled
      image :brick, width: 8, height: 8, data: Array.new(64) { |i| rgb(*COLOURS[[(i % 8) / 2, 2].min]) }
      tiles :ground, "#" => :brick
      background :field, tiles: :ground, map: ["#" * 32] * 32
      pass = 0
      game_loop do
        pass += 1
        events.each { |at, said| instance_exec(pass, &said) if pass == at }
      end
    end
    builder.finalize_program
    builder.program
  end

  # What the brick shows on each of the first +frames+ frames.
  private def watch(program, frames, player = game_player)
    seen = []
    player.each_vblank { |_frame| seen << SPOTS.map { |x, y| player.screen.pixel(x, y) } }
    player.run(program, frames: frames + 1)
    seen.drop(1).first(frames)
  end

  # Which look a fade has may be a test the game makes as it plays.
  def test_a_look_the_game_picks_fades_as_the_same_look_written
    written = game({ 3 => proc { fade_out :white, by_channel: true }, 30 => proc { fade_in :white, by_channel: false } })
    picked = game({ 3 => proc { |pass| fade_out :white, by_channel: pass < 10 },
                    30 => proc { |pass| fade_in :white, by_channel: pass < 10 } })
    other = game({ 3 => proc { fade_out :white, by_channel: false }, 30 => proc { fade_in :white, by_channel: false } })
    seen = watch(written, 55)

    assert_equal seen, watch(picked, 55)
    refute_equal seen, watch(other, 55), "the two looks differ in this game"
  end

  private def first_change_after(seen, at) = (at...seen.length).find { |i| seen[i] != seen[at - 1] }

  # The frames of the fade that starts to show after frame +after+, as many as +expected+ has:
  # the picture it starts from, then one a frame. A console with fewer shades shows nothing new for
  # the first steps of some fades, so the first change seen is matched to the first one expected.
  private def fade_frames(seen, after, expected)
    start = first_change_after(seen, after) - expected.index { |picture| picture != expected.first }
    seen[start, expected.length]
  end

  private def assert_out_and_back(toward, frames:, gone:)
    out_kind, back_kind = toward == :white ? %i[white_by white_back] : %i[black_by black_back]
    seen = watch(game(2 => proc { fade_out toward, frames: frames, by_channel: true },
                      (frames + 20) => proc { fade_in }), (frames * 2) + 30)

    out = gone.map { |n| picture(out_kind, n) }
    back = gone.map { |n| picture(back_kind, n) }
    assert_equal out, fade_frames(seen, 2, out), "out #{toward}"
    assert_equal back, fade_frames(seen, frames + 10, back), "back #{toward}"
  end

  def test_over_31_frames_every_step_shows_once_out_and_back
    BOTH_WAYS.each { |toward| assert_out_and_back(toward, frames: 31, gone: [*0..31]) }
  end

  # The rule for any length: after +k+ of a fade's +frames+ steps, the whole steps of the 31 that
  # share of the way holds.
  def test_over_other_lengths_each_frame_shows_the_share_of_the_31_it_has_reached
    [6, 16].each do |frames|
      BOTH_WAYS.each { |toward| assert_out_and_back(toward, frames: frames, gone: steps_over(frames)) }
    end
  end

  # Fully faded on the frame a plain fade is, where the console shows all 31 steps. A console with
  # fewer shades shows white before the last step, and #assert_white_from_first_white_step holds it
  # to that frame. Finished where `fade_level` says it is (the test of the level below). A plain
  # fade can look finished a frame or two sooner on the way back, since an amount under one step
  # shows as nothing; a fade by channel has a step left there.
  def test_it_is_all_the_way_on_the_frame_a_plain_fade_is_and_never_goes_back
    [6, 31, 60].each do |frames|
      said = lambda do |by_channel, built_for = console|
        game({ 2 => proc { fade_out :white, frames: frames, by_channel: by_channel },
               (frames + 20) => proc { fade_in } }, built_for)
      end
      plain = watch(said.call(false), (frames * 2) + 30)
      stepped = watch(said.call(true), (frames * 2) + 30)

      if VBlank::Console.described(console).color_bits == 5
        assert_equal plain.index(WHITE_SCREEN), stepped.index(WHITE_SCREEN), "#{frames} frames, all white"
      else
        assert_white_from_first_white_step(stepped, frames)
      end
      assert_equal picture(:drawn, 0), stepped.last, "#{frames} frames, back as drawn"
      channels = stepped.map { |shown| shown.sum { |c| (c & 31) + ((c >> 5) & 31) + (c >> 10) } }
      out = channels.index(channels.max)
      assert_equal channels[0..out].sort, channels[0..out], "#{frames} frames, never back on the way out"
      assert_equal channels[out..].sort.reverse, channels[out..], "#{frames} frames, never back on the way in"
    end
  end

  private def steps_over(frames)
    return LONGER_RAMP.fetch(frames) if VBlank::Console.described(console).fades_by_brightness

    { 6 => OVER_6_FRAMES, 16 => OVER_16_FRAMES }.fetch(frames)
  end

  # The fade out has made 31 * k / (frames - 1) whole steps after k of its steps, and the screen is
  # white at the first of those the console shows as white. So each frame up to that one is held,
  # which puts the first white frame where the rule does.
  private def assert_white_from_first_white_step(seen, frames)
    steps = (0...frames).map { |k| (TOP * k) / (frames - 1) }
    white_at = steps.index { |n| picture(:white_by, n) == WHITE_SCREEN }
    expected = steps.first(white_at + 1).map { |n| picture(:white_by, n) }

    assert_equal expected, fade_frames(seen, 2, expected), "#{frames} frames, out to all white"
  end

  # A length in seconds is that many frames: half a second is thirty.
  def test_a_length_in_seconds_is_the_fade_of_that_many_frames
    BOTH_WAYS.each do |toward|
      seconds = game(2 => proc { fade_out toward, duration: 0.5, by_channel: true },
                     60 => proc { fade_in duration: 0.5 })
      frames = game(2 => proc { fade_out toward, frames: 30, by_channel: true }, 60 => proc { fade_in frames: 30 })

      assert_equal watch(frames, 100), watch(seconds, 100), toward.to_s
    end
    flash = ->(length) { game(2 => proc { flash_screen :white, by_channel: true, **length }) }
    assert_equal watch(flash.call({ frames: 18 }), 30), watch(flash.call({ duration: 0.3 }), 30)
  end

  # A flash is full on its first frame and comes back from there over 6 frames.
  def test_a_flash_is_full_at_once_and_comes_back_by_steps
    BOTH_WAYS.each do |toward|
      back = toward == :white ? :white_back : :black_back
      seen = watch(game(2 => proc { flash_screen toward, by_channel: true }), 20)

      expected = [picture(:drawn, 0), *steps_over(6).map { |n| picture(back, n) }]
      assert_equal expected, fade_frames(seen, 2, expected), toward.to_s
    end
  end

  # Both looks in one game: a bare `fade_in` comes back the way the screen went out.
  def test_a_bare_fade_in_takes_the_look_of_the_fade_out_before_it
    plain = watch(game(2 => proc { fade_out :black, frames: 31 }, 52 => proc { fade_in }), 100)
    both = watch(game(2 => proc { fade_out :white, frames: 31, by_channel: true }, 50 => proc { fade_in },
                      100 => proc { fade_out :black, frames: 31 }, 150 => proc { fade_in },
                      200 => proc { fade_out :black, frames: 31, by_channel: true }, 250 => proc { fade_in }), 300)

    white = [*0..31].map { |n| picture(:white_back, n) }
    assert_equal white, fade_frames(both, 40, white)
    assert_equal plain[0, 100], both[98, 100], "a plain fade out comes back by share"
    black = [*0..31].map { |n| picture(:black_back, n) }
    assert_equal black, fade_frames(both, 240, black)
  end

  def test_a_fade_in_that_names_the_colour_can_ask_for_the_plain_look_after_a_fade_by_channel
    plain = watch(game(2 => proc { fade_out :white, frames: 31 }, 50 => proc { fade_in :white }), 100)
    asked = watch(game(2 => proc { fade_out :white, frames: 31, by_channel: true },
                       50 => proc { fade_in :white, by_channel: false }), 100)

    assert_equal plain[45..], asked[45..]
  end

  # Every frame is a picture of the rule, reached from the one before by at most +most+ of the 31
  # steps: `by:` or `back_by:` toward +toward+, changing from one to the other only at an end.
  # Where a console shows several numbers alike, each that could have been shown is followed.
  private def assert_moves_at_most(most, seen, toward)
    kinds = toward == :white ? %i[white_by white_back] : %i[black_by black_back]
    pictures = kinds.product([*0..TOP]).map do |kind, n|
      [kind, kind == kinds.first ? n : TOP - n, picture(kind, n)]
    end
    reached = [[kinds.first, 0]]
    seen.each_with_index do |shown_now, frame|
      reached = pictures.filter_map do |kind, faded, wanted|
        next unless wanted == shown_now

        near = reached.any? do |was, far|
          (faded - far).abs <= most && (was == kind || [0, TOP].include?(far))
        end
        [kind, faded] if near
      end
      refute_empty reached, "#{toward}, frame #{frame}: no step of the fade within #{most} shows this"
    end
  end

  # A fade of 30 frames moves 31 steps in 29, so at most two in a frame.
  def test_a_fade_by_channel_turned_round_part_way_goes_back_over_the_steps_it_came_by
    BOTH_WAYS.each do |toward|
      seen = watch(game(2 => proc { fade_out toward, frames: 30, by_channel: true }, 16 => proc { fade_in }), 60)

      assert_moves_at_most(2, seen, toward)
      assert_equal picture(:drawn, 0), seen.last, "#{toward} ends as drawn"
    end
  end

  def test_a_fade_in_by_channel_turned_back_out_part_way_goes_over_the_steps_it_came_by
    { white: 0x7FFF, black: 0 }.each do |toward, gone|
      seen = watch(game(2 => proc { fade_out toward, frames: 30, by_channel: true }, 40 => proc { fade_in },
                        54 => proc { fade_out toward, frames: 30, by_channel: true }), 100)

      assert_moves_at_most(2, seen, toward)
      assert_equal [gone] * 3, seen.last, "#{toward} ends all one colour"
    end
  end

  def test_a_flash_in_the_middle_of_a_fade_by_channel_falls_back_channel_by_channel
    seen = watch(game(2 => proc { fade_out :white, frames: 30, by_channel: true },
                      12 => proc { flash_screen :white, frames: 30, by_channel: true }), 60)
    flashed = seen.index(WHITE_SCREEN)
    backward = [*0..31].map { |n| picture(:white_back, n) }

    assert_empty seen[flashed..] - backward
    assert_equal picture(:drawn, 0), seen.last
  end

  # A plain fade's last amounts round to nothing, so it can be as drawn a few frames sooner than the
  # fade by channel. Neither takes longer than its length, counted from the frame the fade starts
  # on.
  def test_a_fade_in_of_either_look_is_as_drawn_within_its_length
    drawn_from = lambda do |by_channel, frames|
      seen = watch(game(2 => proc { fade_out :white, frames: 8, by_channel: by_channel },
                        20 => proc { fade_in frames: frames }), 100)
      (20...seen.length).find { |i| seen[i] == picture(:drawn, 0) }
    end

    [true, false].each do |by_channel|
      # A fade_in of two frames is as drawn one frame after the fade starts.
      first = drawn_from.call(by_channel, 2) - 1
      [6, 17, 31, 60].each do |frames|
        assert_operator drawn_from.call(by_channel, frames), :<=, first + frames,
                        "by_channel: #{by_channel}, frames: #{frames}"
      end
    end
  end

  def test_a_bare_fade_in_before_any_fade_shows_the_screen_as_drawn
    seen = watch(game(2 => proc { fade_in }, 40 => proc { fade_out :white, by_channel: true }), 30)

    assert_equal [picture(:drawn, 0)], seen.uniq
  end

  # A bare `fade_in` before any fade of the game has run lifts a `fade` line written by hand: the
  # screen's fade is at nought, so whatever the game fades by channel later, the picture shows.
  private def assert_fade_in_lifts(by_hand, gone, later)
    seen = watch(game(2 => by_hand, 10 => proc { fade_in }, 40 => later), 30)

    assert_equal [gone] * 3, seen[4], "the line by hand shows"
    assert_equal picture(:drawn, 0), seen.last, "and the fade_in lifts it"
  end

  def test_a_bare_fade_in_before_any_fade_lifts_a_fade_by_steps_in_a_game_that_fades_white_by_channel
    assert_fade_in_lifts(proc { fade :white, by: 31 }, 0x7FFF,
                         proc { fade_out :white, by_channel: true })
  end

  def test_a_bare_fade_in_before_any_fade_lifts_a_whole_fade_in_a_game_that_fades_white_by_channel
    assert_fade_in_lifts(proc { fade :white, 100 }, 0x7FFF, proc { fade_out :white, by_channel: true })
  end

  def test_a_bare_fade_in_before_any_fade_lifts_a_fade_in_a_game_that_fades_black_by_channel
    assert_fade_in_lifts(proc { fade :black, by: 31 }, 0, proc { fade_out :black, by_channel: true })
  end

  def test_a_bare_fade_in_before_any_fade_lifts_a_fade_beside_both_colours_by_channel_and_a_tint
    later = proc do
      fade_out :black, by_channel: true
      fade_out :white, by_channel: true
      fade_out :red
    end

    assert_fade_in_lifts(proc { fade :white, 100 }, 0x7FFF, later)
  end

  def test_a_bare_fade_in_before_any_fade_lifts_a_fade_beside_a_plain_fade_of_the_other_colour
    later = proc do
      fade_out :black, by_channel: true
      fade_out :white
    end

    assert_fade_in_lifts(proc { fade :white, by: 31 }, 0x7FFF, later)
  end

  def test_a_fade_in_told_by_channel_after_a_plain_fade_out_of_a_named_colour_shows_it
    seen = watch(game(2 => proc { fade_out :white, frames: 31 },
                      50 => proc { fade_in :white, by_channel: true }), 100)

    back = [*0..31].map { |n| picture(:white_back, n) }
    assert_equal back, fade_frames(seen, 40, back)
  end

  def test_the_level_counts_in_percentages_as_it_does_for_a_plain_fade
    levels = lambda do |by_channel|
      builder = Builder.new(options: VBlank::Cartridge::Options.new(console: console))
      builder.instance_eval do
        screen :tiled
        image :brick, width: 8, height: 8, data: Array.new(64, :red)
        tiles :ground, "#" => :brick
        background :field, tiles: :ground, map: ["#" * 32] * 32
        level_seen = 0
        pass = 0
        game_loop do
          pass += 1
          fade_out :white, frames: 20, by_channel: by_channel if pass == 2
          level_seen = fade_level.to_i
        end
      end
      builder.finalize_program
      [3, 8, 14, 30].map { |frames| game_player.run(builder.program, frames: frames)[:level_seen] }
    end

    assert_equal levels.call(false), levels.call(true)
  end

  private def console = VBlank::Testing.console
end
