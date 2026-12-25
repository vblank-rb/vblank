# frozen_string_literal: true

require "json"
require "stringio"

# Games whose sound is, or is not, cut off at the most the console's mixer puts out, and what a
# test that includes this asks of their cartridges. The test names its console.
module ClippingGames
  # A sine of +peak+, +period+ samples a cycle.
  def self.sine(peak, period: 32) = Array.new(period * 128) { |i| (Math.sin(2 * Math::PI * i / period) * peak).round }

  # A recording standing at full scale, and ones that only touch it at the crest of each wave, the
  # second with a crest long enough to stand there for some samples.
  FULL_SCALE_SQUARE = Ractor.make_shareable((([127] * 32) + ([-128] * 32)) * 64)
  FULL_SCALE_SINE = Ractor.make_shareable(sine(127))
  STANDING_AT_FULL = Ractor.make_shareable([127] * 4096) # a sum over it is past the limit at any moment
  SLOW_FULL_SCALE_SINE = Ractor.make_shareable(sine(127, period: 100))

  # A burst of about 2 ms and a square of about 16, at the rate they play at: each starts and ends
  # inside one frame.
  BURST = Ractor.make_shareable([127] * 16)
  SHORT_SQUARE = Ractor.make_shareable((([127] * 32) + ([-128] * 32)) * 2)

  # +under+ played once and, a frame on, +bursts+ plays of BURST over it.
  private def bursts_over_game(console, under:, bursts:)
    VBlank.build("BURST", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      draw_text "U", 8, 8, :white
      long = sample :long, pcm: under, rate: 8192
      burst = sample :burst, pcm: BURST, rate: 8192
      frame = 0
      game_loop do
        long.play if frame == 2
        bursts.times { burst.play } if frame == 3
        frame += 1
      end
    end
  end

  # A recording of +loud+ (what +sample+ takes), with a second of it turned all the way down.
  private def muted_second_game(console, loud)
    VBlank.build("MUTE", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      draw_text "M", 8, 8, :white
      tone = sample :tone, **loud, rate: 8192
      frame = 0
      game_loop do
        if frame == 2
          tone.play(loop: true)
          tone.play(loop: true, volume: :mute)
        end
        frame += 1
      end
    end
  end

  def assert_sounds_shorter_than_a_frame_are_counted(console)
    alone = clipping_of(recording_game(console, pcm: SHORT_SQUARE, voices: 3))
    assert_operator alone.samples, :>, 20, "three recordings that start and end inside one frame"

    over = clipping_of(bursts_over_game(console, under: STANDING_AT_FULL, bursts: 2))
    assert_operator over.samples, :>, 0, "two bursts that start and end inside one frame, over a long recording"
  end

  # +voices+ plays of one recording started together, so their waves add crest to crest; with
  # +beep+, a square that goes on sounding over them.
  private def recording_game(console, pcm:, voices:, beep: false)
    VBlank.build("CLIP", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      draw_text "C", 8, 8, :white
      tone = sample :tone, pcm: pcm, rate: 8192
      frame = 0
      game_loop do
        beep 220, volume: 15, decay: :none if beep && frame == 1
        voices.times { tone.play } if frame == 2
        frame += 1
      end
    end
  end

  private def square_beep_game(console)
    VBlank.build("BEEP", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      draw_text "B", 8, 8, :white
      frame = 0
      game_loop do
        beep 220, volume: 15, decay: :none if frame == 2
        frame += 1
      end
    end
  end

  private def clipping_of(rom) = VBlank::Diagnostics::Clipping.measure(rom, frames: 30)

  private def profile_of(rom, format: :human)
    out = StringIO.new
    rom.profile(out: out, frames: 20, format: format)
    out.string
  end

  # An example built for +console+, played from power-on and listened to.
  def assert_example_not_cut_off(game, console, frames:, keys: [])
    rom = game.build_rom(console: console, out: StringIO.new, err: StringIO.new)
    reading = VBlank::Diagnostics::Clipping.measure(rom, frames: frames, keys: keys)

    assert_equal 0, reading.samples, "cut off on #{console}, on frames #{reading.frames.first(8).join(', ')}"
  end

  # An example whose chords are cut off today, a known fault of the level the console plays
  # recordings at: the sum of a chord's notes is past what its mix holds. The mend of that level
  # turns this into #assert_example_not_cut_off; until then it shows the measure sees the fault.
  def assert_example_reported_cut_off(game, console, frames:, keys: [])
    rom = game.build_rom(console: console, out: StringIO.new, err: StringIO.new)
    reading = VBlank::Diagnostics::Clipping.measure(rom, frames: frames, keys: keys)

    assert_operator reading.samples, :>, 0, "the chords on #{console}"
  end

  def assert_the_profile_tells_it(console, voices:)
    cut = recording_game(console, pcm: FULL_SCALE_SQUARE, voices: voices)
    assert_match(/The sound was cut off on \d+ of the \d+ frames/, profile_of(cut))
    assert_operator JSON.parse(profile_of(cut, format: :json)).dig("sound_cut_off", "samples"), :>, 20

    clean = recording_game(console, pcm: FULL_SCALE_SINE, voices: 1)
    refute_match(/cut off/, profile_of(clean))
    assert_equal 0, JSON.parse(profile_of(clean, format: :json)).dig("sound_cut_off", "samples")
  end

  # +fits+ and +cuts+ are [pcm, voices]: two games that differ only in whether their sum is past
  # the mixer's limit, so a reading that counted each sound's own crests would fail one of them.
  def assert_only_the_sum_past_the_mixer_is_reported(console, fits:, cuts:, beep: false)
    under = clipping_of(recording_game(console, pcm: fits[0], voices: fits[1], beep: beep))
    assert_equal 0, under.samples, "#{fits[1]} recordings whose sum fits, on frames #{under.frames.first(8)}"

    over = clipping_of(recording_game(console, pcm: cuts[0], voices: cuts[1], beep: beep))
    assert_operator over.samples, :>, 20, "#{cuts[1]} recordings whose sum does not fit"
    refute_empty over.frames
  end

  def assert_one_loud_sound_alone_is_not_reported(console)
    { "one recording that touches full scale" => FULL_SCALE_SINE,
      "one with a long crest" => SLOW_FULL_SCALE_SINE,
      "one standing at full scale" => FULL_SCALE_SQUARE }.each do |what, pcm|
      assert_equal 0, clipping_of(recording_game(console, pcm: pcm, voices: 1)).samples, what
    end

    beep = clipping_of(square_beep_game(console))
    assert_equal 0, beep.samples, "a loud square wave"
  end

  # A game that cannot sum past a limit is not played to find that out.
  def assert_a_silent_game_is_not_listened_to(console)
    rom = VBlank.build("HUSH", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      draw_text "H", 8, 8, :white
      game_loop {}
    end

    refute VBlank::Diagnostics::Clipping.can_cut_off?(rom)
    assert_equal 0, clipping_of(rom).samples
    assert VBlank::Diagnostics::Clipping.can_cut_off?(recording_game(console, pcm: FULL_SCALE_SINE, voices: 1))
  end
end
