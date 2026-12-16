# frozen_string_literal: true

require "test_helper"
require "stringio"
require "title_tune_games"

# What a Genesis game's songs take in the cartridge, and what its player spends a frame on them. The
# tune has the shape of a long title tune: two square parts, a noise part and five FM parts, each
# looping on its own, with more than a thousand notes in all (TitleTuneGames).
#
# A note is a few bytes: its frame, and which kind of note it is (the chip writes and volume that
# notes of one pitch and instrument share, kept once). Each bound below is what the table measured
# when it was set, with room over it for a change that adds nothing to the size; the commit that set
# it has the figures.
class TestGenesisSongSize < Minitest::Test
  include TitleTuneGames

  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score

  RESTLESS_BOUND = 5_000
  RECORDED_BOUND = 18_500

  # What the whole cartridge's data sections come to for the tune, the song table being nearly all
  # of it.
  private def data_bytes(score = title_score) = Genesis.new.build(title_tune_game(score)).built.bytes.fetch(:data)

  def test_a_title_tune_of_more_than_a_thousand_notes_keeps_each_note_in_a_few_bytes
    assert_operator data_bytes, :<, 15_500
  end

  def test_the_tune_plays_as_the_interpreter_does
    program = title_tune_game
    program.console = :genesis
    Genesis::CheckedRun.new.run(program, frames: 400)
  end

  def test_the_tune_plays_as_the_interpreter_does_while_the_music_volume_moves
    program = title_tune_game(volume: 50)
    program.console = :genesis
    Genesis::CheckedRun.new.run(program, frames: 400)
  end

  def test_the_tune_plays_as_the_interpreter_does_keeping_the_fraction_of_a_frame_its_loops_have
    program = title_tune_game(title_score(exact: true))
    program.console = :genesis
    Genesis::CheckedRun.new.run(program, frames: 400)
  end

  # A song that comes round on a fraction of a frame, and one whose parts do each on their own, keep
  # each note's place past its frame too. Tempo 140 at 24 ticks a beat makes a tick a frame and a
  # fraction. Every note has a rest after it.
  private def exact_game(own_loops:)
    notes = Array.new(120) { |n| Score::Note.new(at: n * 3, key: 48 + (n % 7), length: 1) }
    parts = [Score::Part.new(notes: notes, length: own_loops ? 365 : nil), Score::Part.new(notes: notes.first(60), plays: :noise, length: own_loops ? 361 : nil)]
    parts[1] = Score::Part.new(notes: notes.first(60).map { |note| Score::Note.new(at: note.at, hz: 3000, length: 1) }, plays: :noise, length: own_loops ? 361 : nil)
    score = Score.new(tempo: 140, ticks_per_beat: 24, length: own_loops ? nil : 365, exact_loop: true, parts: parts)
    program_with(score)
  end

  private def program_with(score)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count.write_value count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  def test_a_song_that_keeps_the_fraction_of_a_frame_its_loop_has_plays_as_the_interpreter_does
    program = exact_game(own_loops: false)
    assert Genesis::Music.exact_loops?(program)
    Genesis::CheckedRun.new.run(program, frames: 900)
  end

  def test_parts_that_loop_on_their_own_and_keep_the_fraction_of_a_frame_play_as_the_interpreter_does
    program = exact_game(own_loops: true)
    assert Genesis::Music.part_exact_loops?(program)
    Genesis::CheckedRun.new.run(program, frames: 900)
  end

  # A thousand notes on one part, each starting as the one before ends, so the part has no rest to
  # drop.
  private def restless_game
    notes = Array.new(1000) { |n| Score::Note.new(at: n, key: 40 + ((n * 5) % 12), length: 1) }
    program_with(Score.new(tempo: 3600, ticks_per_beat: 1, length: 1004, parts: [Score::Part.new(notes: notes)]))
  end

  def test_a_tune_without_rests_is_kept_as_small_as_one_with_them
    assert_operator Genesis.new.build(restless_game).built.bytes.fetch(:data), :<, RESTLESS_BOUND
  end

  def test_a_tune_without_rests_plays_as_the_interpreter_does
    program = restless_game
    program.console = :genesis
    Genesis::CheckedRun.new.run(program, frames: 300)
  end

  # The title tune with a drum that plays a recording, and a sound of the game's own that is one
  # too: the notes are kept the same way, the drum's beside the others.
  private def recorded_game(volume: nil)
    score = title_score
    drum_notes = title_notes(300, 1920, 0, 9, [48, 52, 55])
    drum = Score::Part.new(notes: drum_notes, plays: :drum, length: 1920, loop_from: 0)
    score = score.with(parts: score.parts + [drum])
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      screen :bitmap
      enable_sound
      instrument :drum, pcm: [60, -60] * 400, rate: 8000, note: :C4
      clap = sample :clap, pcm: [30, -30] * 300, rate: 8000
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        clap.play if count == 100
        music_volume volume if volume && count == 20
        count.write_value count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  def test_a_tune_with_a_part_that_plays_a_recording_is_as_small_as_one_without
    assert_operator Genesis.new.build(recorded_game).built.bytes.fetch(:data), :<, RECORDED_BOUND
  end

  def test_a_tune_with_a_part_that_plays_a_recording_plays_as_the_interpreter_does
    program = recorded_game
    program.console = :genesis
    Genesis::CheckedRun.new.run(program, frames: 400)
  end

  def test_a_tune_with_a_part_that_plays_a_recording_plays_as_the_interpreter_does_while_the_music_volume_moves
    program = recorded_game(volume: 50)
    program.console = :genesis
    Genesis::CheckedRun.new.run(program, frames: 400)
  end

  # The player's work for the tune, read from where Genesis Plus GX says the time went: it copies
  # the kind of a note that is due into the note it reads, which a few moves do, so the tightest
  # frame must keep as many lines spare as before kinds and the player must be idle as often.
  def test_the_player_leaves_as_much_of_the_frame_spare_as_it_did
    score = title_score
    game = VBlank.game "TITLE", consoles: %i[gba genesis] do
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count.write_value count + 1
        wait_vblank
      end
    end
    result = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false).profile(out: StringIO.new, settle: 2, frames: 600)

    assert_operator result.fewest_lines_spare_unrounded, :>, 205
    assert_operator result.idle_share, :>, 0.9
  end
end
