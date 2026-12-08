# frozen_string_literal: true

require "test_helper"

# A Score whose parts each loop on their own (`length:` and `loop_from:` on a part): what the Score hands
# every build, and what the interpreter plays. The cartridge's and the computer builds' players are held to
# the interpreter by test/console/genesis/vblank/audio/test_part_loops_on_the_genesis.rb.
class TestPartLoops < Minitest::Test
  Score = VBlank::Audio::Score

  # At 150 beats a minute and 24 ticks a beat, a tick is exactly a frame.
  private def part(key, length:, loop_from: nil, at: 0)
    Score::Part.new(notes: [Score::Note.new(at: at, key: key, length: 2)], length: length, loop_from: loop_from)
  end

  private def score(*parts, **said) = Score.new(tempo: 150, ticks_per_beat: 24, parts: parts, **said)

  def test_each_part_carries_the_frames_it_comes_round_at_and_to
    song = score(part(:C4, length: 10), part(:E4, length: 16, loop_from: 4, at: 4)).to_song

    assert_equal [[10, 0], [16, 4]], song[:voices].map { |voice| [voice.own_loop.end_frame, voice.own_loop.from_frame] }
    assert_equal 16, song[:total_frames]
    assert_nil song[:loop_frame]
  end

  def test_a_part_with_no_length_has_no_loop_of_its_own
    assert_nil score(Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4)]), length: 8).to_song[:voices].first.own_loop
  end

  def test_a_part_keeps_no_note_past_its_own_end
    far = Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4), Score::Note.new(at: 12, key: :E4)], length: 10)

    assert_equal [[0, 262]], score(far).to_song[:voices].first.events.map { |event| event.first(2) }
  end

  def test_every_part_loops_on_its_own_or_none_does
    error = assert_raises(ArgumentError) { score(part(:C4, length: 10), Score::Part.new(notes: [])).to_song }

    assert_match(/every part/i, error.message)
  end

  def test_the_score_has_no_loop_of_its_own_beside_its_parts
    assert_raises(ArgumentError) { score(part(:C4, length: 10), length: 20).to_song }
    assert_raises(ArgumentError) { score(part(:C4, length: 10), loop_from: 2).to_song }
    assert_raises(ArgumentError) { score(part(:C4, length: 10), plays_once: true).to_song }
  end

  def test_a_loop_from_with_no_length_is_refused
    assert_raises(ArgumentError) { score(Score::Part.new(notes: [], loop_from: 3)).to_song }
  end

  def test_a_loop_must_start_before_the_part_ends
    assert_raises(ArgumentError) { score(part(:C4, length: 10, loop_from: 10)).to_song }
  end

  # The frame each time a part strikes a note, from the interpreter's log: the key's frequency says which part.
  private def game(score)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count.store! count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  private def strikes_by_key(score, frames)
    player = VBlank::IR::Backends::Reference.new
    strikes = Hash.new { |hash, key| hash[key] = [] }
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| strikes[entry[2].round] << frame if entry.first == :note && entry[2].positive? }
      logged = player.audio.size
    end
    player.run(game(score), frames: frames)
    strikes
  end

  def test_the_interpreter_plays_each_part_round_at_its_own_length
    strikes = strikes_by_key(score(part(:C4, length: 10), part(:E4, length: 16)), 50)
    first = strikes[262].first

    assert_equal [0, 10, 20, 30, 40], strikes[262].map { |frame| frame - first }
    assert_equal [0, 16, 32, 48], strikes[330].map { |frame| frame - first }
  end

  def test_a_part_with_an_introduction_comes_round_to_where_it_loops_from
    notes = [Score::Note.new(at: 0, key: :C4, length: 2), Score::Note.new(at: 6, key: :E4, length: 2)]
    strikes = strikes_by_key(score(Score::Part.new(notes: notes, length: 10, loop_from: 6)), 40)
    first = strikes[262].first

    assert_equal [0], strikes[262].map { |frame| frame - first }
    assert_equal [6, 10, 14, 18], strikes[330].first(4).map { |frame| frame - first }
  end

  # At 140 beats a minute a tick is 15/14 of a frame, so a loop of 7 ticks is 7.5 frames.
  def test_a_part_keeps_the_fraction_of_a_frame_its_loop_has_where_the_score_asks
    slow = Score::Part.new(notes: [Score::Note.new(at: 3, key: :C4, length: 1)], length: 7)
    song = Score.new(tempo: 140, ticks_per_beat: 24, exact_loop: true, parts: [slow]).to_song
    voice = song[:voices].first

    exact = voice.own_loop.exact

    assert_equal [7, 32768, 0], [exact.whole, exact.fraction, exact.first_fraction]
    assert_nil song[:loop_length]
    assert_equal 55, voice.places.fetch(3)
  end
end
