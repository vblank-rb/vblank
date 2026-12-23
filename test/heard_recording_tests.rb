# frozen_string_literal: true

require "tmpdir"

# A recording played at a wrong rate is heard wrong, and assert_heard_alike says so: each voice that
# plays recordings is played alone, and each of its sounds' pitch is read from its whole course.
# Played by each console whose emulator plays such a voice alone. Each including test says +console+
# and +recording_voice+.
module HeardRecordingTests
  include VBlank::Testing::HeardAlike

  RATE = 13_379

  # The pass a sound struck on is first heard in the last moments of the 80 frames heard.
  private def late_pass = 76

  # A made voice, a pulse and breath through a resonator: a sound with no one pitch to read window
  # by window.
  VOICE = Array.new((RATE * 0.35).round) do |i|
    at = i.fdiv(RATE)
    source = (((150.0 * at) % 1.0) < 0.12 ? 100.0 : -12.0) + (((i * 7919) % 257) - 128) * 0.3
    (source * Math.sin(2 * Math::PI * 730 * at) * [at / 0.02, 1.0, (0.35 - at) / 0.03].min).round.clamp(-127, 127)
  end

  # A quarter tone under RATE.
  FLAT_RATE = (RATE * (2.0**(-50 / 1200.0))).round

  private def recording_game(rate: RATE, samples: VOICE, at: 20)
    VBlank.build("HEARD", console: console, out: nil, err: nil) do
      enable_sound mix_rate: 13_379
      ha = sample :ha, pcm: samples, rate: rate
      pass = var :pass, 0
      game_loop do
        pass += 1
        ha.play if pass == at
      end
    end
  end

  private def listen = VBlank.playthrough("listen") { wait frames: 80 }

  private def compared_with(original, ours, **settings)
    Dir.mktmpdir("cartridges") do |folder|
      path = File.join(folder, "original#{VBlank::Console.for(console).description.extension}")
      original.write(path)
      return VBlank::Playthroughs::HeardComparison.play(listen, ours, path, **settings)
    end
  end

  def test_two_builds_of_one_recording_are_heard_alike_and_were_judged
    compared = compared_with(recording_game, recording_game)

    assert_predicate compared, :alike?, VBlank::Testing::HeardAlike.difference_message(compared)
    assert_operator compared.voices.fetch(recording_voice).mixed.judged, :>, 0
  end

  def test_a_recording_at_a_rate_a_quarter_tone_slow_fails_naming_the_voice_and_the_cents
    compared = compared_with(recording_game(rate: FLAT_RATE), recording_game)

    refute_predicate compared, :alike?
    assert_includes compared.voices.fetch(recording_voice).differences.map { _1.found.kind }, :transposed
    message = VBlank::Testing::HeardAlike.difference_message(compared)
    assert_match "the #{recording_voice} voice differs", message
    assert_match(/cents (under|over) the first/, message)
  end

  def test_a_recording_voice_chosen_by_hearing_is_judged_by_its_pitch
    compared = compared_with(recording_game(rate: FLAT_RATE), recording_game, hearing: [[recording_voice], [recording_voice]])

    assert_includes compared.differences.map { _1.found.kind }, :transposed
  end

  # A click of a recording is too short to read a pitch from. A voice with nothing but that was not
  # judged, and the comparison does not pass it as alike unless the test names the voice.
  def test_a_recording_voice_with_nothing_long_enough_to_judge_fails_unless_it_is_named
    click = recording_game(samples: VOICE.first(RATE / 20))
    compared = compared_with(click, click)

    refute_predicate compared, :alike?
    assert_includes compared.differences.map { _1.found.kind }, :not_judged
    assert_match "not_judged", VBlank::Testing::HeardAlike.difference_message(compared)

    named = compared.voices.keys.to_h { [_1, "a click a twentieth of a second long"] }
    accepted = compared_with(click, click, not_judged: named)

    assert_predicate accepted, :alike?, VBlank::Testing::HeardAlike.difference_message(accepted)
    assert_match "Not compared", VBlank::Playthroughs::HeardReport.not_compared_lines(accepted).join(" ")
  end

  # A sound struck as the run ends starts too late to be matched with the other's, so it is not
  # listed either; its voice was still not judged.
  def test_a_recording_voice_heard_with_no_stretch_judged_or_listed_fails
    late = recording_game(at: late_pass)
    compared = compared_with(late, late)

    assert_equal 0, compared.voices.fetch(recording_voice).mixed.judged
    assert_includes compared.differences.map { _1.found.kind }, :not_judged, VBlank::Testing::HeardAlike.difference_message(compared)
  end

  # A voice one build never plays is the other's notes missing, and nothing to judge the pitch of.
  def test_a_recording_one_build_never_plays_is_a_missing_note_alone
    silent = recording_game(at: 0)
    kinds = ->(original, ours) { compared_with(original, ours).voices.fetch(recording_voice).differences.map { _1.found.kind }.uniq }

    { extra_note: kinds.(recording_game, silent), missing_note: kinds.(silent, recording_game) }.each do |missing, found|
      assert_includes found, missing
      refute_includes found, :not_judged
    end
  end

  # A lead-in is not counted, so what is heard first after one is no click of the console's sound
  # switching on.
  def test_nothing_is_taken_for_the_power_on_click_after_a_lead_in
    lead_in = VBlank.playthrough("in") { wait frames: 1 }
    compared = compared_with(recording_game, recording_game, lead_ins: [lead_in, lead_in])

    refute_match(/switches its sound on/, VBlank::Playthroughs::HeardReport.not_compared_lines(compared).join(" "))
  end

  def test_a_voice_named_as_not_judged_with_no_reason_is_refused
    error = assert_raises(ArgumentError) { compared_with(recording_game, recording_game, not_judged: { recording_voice => " " }) }

    assert_match "not_judged", error.message
  end
end
