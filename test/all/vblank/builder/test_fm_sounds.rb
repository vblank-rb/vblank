# frozen_string_literal: true

require "test_helper"
require "digest"

# `instrument ..., fm:`: a sound of two waves, made with no recording to find. It is rendered
# once while the game is built, and played as that recording (Audio::TwoOperatorSound), except on
# a console whose FM chip makes it from the same settings.
class TestFMSounds < Minitest::Test
  Sounds = VBlank::Audio::TwoOperatorSound

  # The bytes of each built-in sound, as they were approved by ear. A change here changes what a
  # game sounds like. A new sound is also listed in the comment on `instrument`, where a game's
  # author reads the names.
  APPROVED = {
    bell: "bcdcec5ce6e552ec65e9bfb777aba8e1d228544c580c33a6a6e1c9bc8db1112a",
    bass: "2d778277953ae6d038ada85e9258e0617dfff8cc57670b290bc940976c0cf77a",
    electric_piano: "686d5f8cf503f0650715d6dfcf1d4ac78512cec93ce597e2ab21967242c5d0cf",
    ping: "951dfaedba451897a8d1eb647d944fbde9e9f517354c37a70cfe09d345959a45",
    organ: "f95d40b908c308bf409ca34c9fe208c013495ad41dfb783a721ec4d0c6f771c3",
    strings: "246ea0dae4612ab5104e113ea674edc7708ceb864e539ce61df097d271107971"
  }.freeze

  def test_the_built_in_sounds_are_the_approved_ones
    made = Sounds::BUILT_IN.keys.to_h { |name| [name, Digest::SHA256.hexdigest(sample_of(built { instrument :it, fm: name }).bytes)] }

    assert_equal APPROVED, made
  end

  def test_a_built_in_sound_is_played_as_a_note
    program = built do
      screen :bitmap
      bell = instrument :bell, fm: :bell
      bell.play(:C5)
      game_loop { wait_vblank }
    end
    i = game_player.run(program, frames: 2)

    assert_played i.audio, :bell
    assert_equal [:bell], i.active_samples
    assert_equal Sounds::BUILT_IN.fetch(:bell), sample_of(program).fm
  end

  def test_every_built_in_sound_can_be_played_across_the_keyboard
    program = built do
      screen :bitmap
      Sounds::BUILT_IN.each_key.with_index { |name, at| instrument(:"it_#{at}", fm: name).play(%i[C3 C4 C6][at % 3]) }
      game_loop { wait_vblank }
    end

    played = game_player.run(program, frames: 2).audio

    Sounds::BUILT_IN.size.times { |at| assert_played played, :"it_#{at}" }
  end

  # The longest sounds the settings allow are ones every console takes, DOS with its 60,000
  # samples included. Each has a game of its own: the two together are more than a Super
  # Nintendo's sound memory holds.
  LONGEST = { starts_in: Sounds::SETTINGS.fetch(:starts_in).max, rings: Sounds::SETTINGS.fetch(:rings).max }.freeze

  def test_the_longest_struck_sound_the_settings_allow_plays
    assert_longest_sound_plays(LONGEST)
  end

  def test_the_longest_held_sound_the_settings_allow_plays
    assert_longest_sound_plays(LONGEST.merge(holds: true, brightness_lasts: 4.0))
  end

  private def chip_console? = VBlank::Console.described(game_console).fm_voices.positive?

  # A console with an FM chip plays the sound on a voice of it, so its log holds the note of that
  # voice; every other logs the recording.
  private def assert_played(audio, name)
    return assert_includes(audio, [:sample, name]) unless chip_console?

    struck = audio.select { |kind, _, who, hz| kind == :voice && who == name && hz.positive? }
    assert_equal 1, struck.size, "#{name} struck on the chip once"
    refute_includes audio, [:sample, name]
  end

  private def assert_longest_sound_plays(settings)
    program = built do
      screen :bitmap
      instrument(:long, fm: settings).play(:C4)
      game_loop { wait_vblank }
    end

    assert_played game_player.run(program, frames: 2).audio, :long
    assert_operator sample_of(program).bytes.bytesize, :<=, 60_000
  end

  def test_brightness_lasts_from_when_the_sound_has_reached_full_loudness
    slow = sample_of(built { instrument :a, fm: { brightness: 8, starts_in: 0.5, brightness_lasts: 0.2 } })
    quick = sample_of(built { instrument :a, fm: { brightness: 8, brightness_lasts: 0.2 } })

    assert_in_delta sharpness(quick, from: 0.01), sharpness(slow, from: 0.51), sharpness(quick, from: 0.01) * 0.2
  end

  def test_each_step_of_grit_is_heard
    made = (0..7).map { |grit| sample_of(built { instrument :a, fm: { grit: grit } }).bytes }

    assert_equal 8, made.uniq.size
    assert_match(/grit: 8.*a whole number from 0 to 7/m, refused { instrument :a, fm: { grit: 8 } })
  end

  # What a build says where recordings do not fit, for a game with a built-in sound and a
  # recording of its own.
  def test_the_words_for_too_much_room_name_the_sound_and_keep_the_advice_for_other_recordings
    program = built do
      instrument :chime, fm: :bell
      instrument :pad, fm: { holds: true }
      sample :take, pcm: [1, -1]
    end
    said = Sounds.smaller_fix(program.walk.select { |node| node.kind == :sample }, "use fewer recordings")

    assert_match(/:chime a shorter `rings:`.*:pad a shorter `brightness_lasts:`/, said)
    assert_match(/built-in sound has no setting.*For the other recordings, use fewer recordings/, said)
  end

  def test_a_setting_can_be_named_by_a_string
    assert_equal 7, sample_of(built { instrument :a, fm: { "brightness" => 7 } }).fm.brightness
  end

  def test_nil_is_as_if_fm_were_not_given_and_false_is_refused
    assert_match(/fm: false.*built-in sound/m, refused { instrument :a, fm: false })
    assert_nil sample_of(built { instrument :a, pcm: [1, -1], fm: nil }).fm
  end

  def test_a_shape_on_dos_is_refused_as_not_made_yet
    part = VBlank::Console.for(:dos).answers.part_answer(:sample, :shaped_recording)

    assert_equal %i[no not_made], [part.shown, part.because]
  end

  def test_settings_are_taken_by_name_and_kept_in_the_program
    program = built { instrument :chime, fm: { overtone: 3, brightness: 7, rings: 0.3 } }

    assert_equal 3, sample_of(program).fm.overtone
    assert_in_delta 0.3 * sample_of(program).rate, sample_of(program).bytes.bytesize, 2
  end

  def test_every_built_in_sound_is_heard_and_is_not_clipped
    Sounds::BUILT_IN.each_key do |name|
      samples = sample_of(built { instrument :it, fm: name }).bytes.unpack("c*")

      assert_operator samples.map(&:abs).max, :<=, 97, "#{name} is too loud to mix"
      assert_operator samples.last(20).map(&:abs).max, :<=, 2, "#{name} is cut off" unless Sounds::BUILT_IN.fetch(name).holds
    end
  end

  # A game can swap one built-in sound for another and hear it about as loud: the loudest quarter
  # second of each, in its recording, is between 23 and 29 of the 127 a sample can be.
  def test_every_built_in_sound_is_about_as_loud_as_the_others
    Sounds::BUILT_IN.each_key do |name|
      node = sample_of(built { instrument :it, fm: name })
      assert_includes 23.0..29.0, loudest_quarter_second(node.bytes.unpack("c*"), node.rate), name.to_s
    end
  end

  def test_a_sound_that_holds_reads_back_without_a_jump
    node = sample_of(built { instrument :pad, fm: :organ })
    samples = node.bytes.unpack("c*")
    steps = samples.each_cons(2).map { |a, b| (a - b).abs }
    seam = (samples.last - samples.fetch(node.holds_from)).abs

    assert_operator node.holds_from, :>, 0
    assert_operator seam, :<=, steps.last(samples.size - node.holds_from).max + 1
  end

  def test_a_sound_is_rendered_once
    first = sample_of(built { instrument :a, fm: :ping })
    second = sample_of(built { instrument :b, fm: :ping })

    assert_same first.bytes, second.bytes
  end

  def test_the_recording_takes_a_shape_only_where_a_console_can_shape_one
    shaped = %i[gba snes].map { |console| sample_of(built(console) { instrument :a, fm: :bell }).envelope }
    flat = %i[gbc genesis dos].map { |console| sample_of(built(console) { instrument :a, fm: :bell }).envelope }

    assert shaped.all? { |envelope| envelope.release.positive? }
    assert_equal [nil, nil, nil], flat
  end

  def test_a_name_there_is_no_sound_for_lists_the_sounds
    error = refused { instrument :a, fm: :kazoo }

    assert_match(/:kazoo.*:bell.*:bass.*:electric_piano.*:ping/m, error)
  end

  def test_a_setting_there_is_not_and_one_out_of_range_are_refused
    assert_match(/:loudness.*brightness/m, refused { instrument :a, fm: { loudness: 3 } })
    assert_match(/brightness: 11.*a whole number from 0 to 10/m, refused { instrument :a, fm: { brightness: 11 } })
    assert_match(/brightness: 1.5.*a whole number/m, refused { instrument :a, fm: { brightness: 1.5 } })
    assert_match(/rings: NaN.*a number from 0.05 to 4.0/m, refused { instrument :a, fm: { rings: Float::NAN } })
    assert_match(/starts_in: 1.5.*0.0 to 1.0/m, refused { instrument :a, fm: { starts_in: 1.5 } })
    assert_match(/rings: 9.*0.05 to 4.0/m, refused { instrument :a, fm: { rings: 9 } })
    assert_match(/holds: 1.*true or false/m, refused { instrument :a, fm: { holds: 1 } })
    assert_match(/fm: 3/, refused { instrument :a, fm: 3 })
  end

  def test_a_recording_setting_beside_fm_is_refused
    { pcm: [1, -1], from: "x.wav", rate: 8000, note: :C4, holds_from: 1, length: 2, brr: "x", brr_loop: 9,
      bits: 16 }.each do |setting, value|
      assert_match(/fm: and #{setting}:/, refused { instrument :a, fm: :bell, setting => value })
    end
    assert_match(/fm: and a block/, refused { instrument(:a, fm: :bell) { [1, -1] } })
  end

  def test_a_silent_build_makes_no_fm_sound
    b = Builder.new(options: VBlank::Cartridge::Options.new(left_out: [:sound]))
    b.instance_eval { instrument(:a, fm: :bell).play(:C5) }
    b.finalize_program

    assert_nil sample_of(b.program)
  end

  # How much of the tenth of a second from +from+ is high: the change from sample to sample
  # against the samples themselves.
  private def sharpness(node, from:)
    part = node.bytes.unpack("c*")[(from * node.rate).to_i, node.rate / 10]
    Math.sqrt(part.each_cons(2).sum { |a, b| (a - b)**2 }.fdiv(part.sum { |v| v * v }))
  end

  private def loudest_quarter_second(samples, rate)
    samples.each_slice(rate / 16).map { |part| part.sum { |v| v * v } }.each_cons(4).map(&:sum).max
           .then { |energy| Math.sqrt(energy.fdiv(rate / 16 * 4)) }
  end

  private def built(console = game_console, &game)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval(&game)
    b.finalize_program
    b.program
  end

  private def refused(&game) = assert_raises(ArgumentError) { built(&game) }.message

  private def sample_of(program) = program.walk.find { |node| node.kind == :sample }
end
