# frozen_string_literal: true

# A note's vibrato, list of duties and swell are given in frames and parts of a second, so they
# take that long whatever rate the game's sound timer wakes at. The times here come from the
# settings, never from what the player does.
#
# A console plays these once its sound program steps its shapes by time
# (Console::Description#sound_shapes_step_by_time). Each such console's test includes this and
# says which it is (+console+).
module SongShapesOnWakes
  # The wakes a second played. A console whose timer cannot make them all names its own.
  private def rates = [30, 60, 120, 250]

  # A frame, in seconds: the unit of a vibrato's speed and wait, and of each duty of a list.
  FRAME = 1.0 / 60

  private def score(effect: false, **part)
    notes = [VBlank::Audio::Score::Note.new(at: 0, key: :C5, length: 200)]
    VBlank::Audio::Score.new(tempo: 150, parts: [VBlank::Audio::Score::Part.new(notes: notes, **part)], plays_once: effect)
  end

  private def heard(rate, music_level: nil, effect: false, **part)
    tune = score(effect: effect, **part)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval do
      enable_sound
      sound_driver interrupts_per_second: rate
      list = effect ? sound_effects(:sfx, { one: tune }) : songs(:music, [tune])
      music_volume music_level if music_level
      effect ? list.play(:one) : list.play(0)
      game_loop { wait_vblank }
    end
    b.finalize_program
    logged(b.program)
  end

  # [frame shown, entry] for every entry of the sound log, read as each frame is shown.
  private def logged(program)
    player = game_player
    entries = []
    player.each_vblank do |frame|
      player.audio.drop(entries.size).each { |entry| entries << [frame, entry] }
    end
    player.run(program, frames: 150)
    entries
  end

  # How long a frame the console shows lasts, in seconds.
  private def shown_frame
    described = VBlank::Console.described(console)
    described.cycles_a_frame.to_f / described.cycles_a_second
  end

  # How far off a moment read by the frame can be: the wake that made it, and the frame it was
  # read in.
  private def read_to(rate) = (1.0 / rate) + shown_frame + 0.001

  # [seconds after the note was struck, the entry] for each entry of +kind+ after that strike.
  private def after_strike(entries, kind)
    struck = entries.find { |_, entry| %i[voice note].include?(entry[0]) }.first
    entries.select { |_, entry| entry[0] == kind }.map { |frame, entry| [(frame - struck) * shown_frame, entry] }
  end

  private def assert_turns_in_time(rate, **game)
    times = after_strike(heard(rate, vibrato: { depth: 2, speed: 6, after: 12 }, **game), :wobble).map(&:first)

    assert_operator times.size, :>=, 8, "#{rate} wakes a second"
    assert_in_delta 12 * FRAME, times.first, read_to(rate), "#{rate} wakes a second: the wait"
    times.first(8).each_with_index do |at, turn|
      assert_in_delta times.first + (turn * 6 * FRAME), at, read_to(rate), "#{rate} wakes a second: turn #{turn}"
    end
  end

  def test_a_vibrato_waits_and_turns_in_time
    rates.each { |rate| assert_turns_in_time(rate) }
  end

  def test_a_sound_effects_vibrato_turns_in_time
    rates.each { |rate| assert_turns_in_time(rate, effect: true) }
  end

  def test_a_list_of_duties_holds_each_for_a_frame
    rates.each do |rate|
      changes = after_strike(heard(rate, duty: %i[eighth half]), :duty).map(&:first)
      one_second = changes.count { |at| at >= 0.5 && at < 1.5 }

      assert_in_delta 60, one_second, 4, "#{rate} wakes a second: changes in a second"
    end
  end

  # A swell of 7 climbs a step every 7 64ths of a second. At half music volume a note written at
  # 4 is struck at 2, and the loudest it can be is 7 of 15, so it is held there five steps on.
  def test_a_swell_reaches_the_music_volume_in_time
    rates.each do |rate|
      at, entry = after_strike(heard(rate, music_level: 50, volume: 4, swell: 7), :loudness).find { |_, loud| loud[2] == 7 }

      assert entry, "#{rate} wakes a second: never held at 7"
      assert_in_delta 5 * 7 / 64.0, at, FRAME + read_to(rate), "#{rate} wakes a second"
    end
  end
end
