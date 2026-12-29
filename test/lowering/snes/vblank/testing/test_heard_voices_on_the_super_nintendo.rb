# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The Super Nintendo's sound chip mixes eight voices into the main output (fullsnes, "SNES APU DSP
# Voices"), and a reader can hear one of them alone: the others are silenced where each voice's
# sound is added to the mix, and go on running. So two cartridges are held alike voice by voice, and
# a failure names the voice that differs.
#
# The game is a tune on the first voice under an effect on the second (Runtime's music takes voice
# 0 for its first part and a beep the next voice), both cartridges written to files as an original is.
class TestHeardVoicesOnTheSuperNintendo < Minitest::Test
  include VBlank::Testing::HeardAlike

  TUNE_STARTS = 20
  BEEP_STARTS = 50
  TAPE_FRAMES = 160

  # The loudest sample a frame may have and still be silent, for the reader's own loudness by frame.
  HEARD_ABOVE = 400

  # +with_tune+ false never starts the tune, and +with_beep+ false never sounds the beep.
  private def game(beep_volume: 12, with_tune: true, with_beep: true)
    VBlank.build("VOICES", console: :snes, out: nil, err: nil) do
      song(:tune) do
        voice(:lead) do
          note :A4, :half
          8.times { rest :whole }
        end
      end
      define_sound :ping, frequency: 880, decay: :slow, volume: beep_volume
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if with_tune && pass == TUNE_STARTS
        beep :ping if with_beep && pass == BEEP_STARTS
      end
    end
  end

  private def listen = VBlank.playthrough("listen") { wait frames: TAPE_FRAMES }

  private def as_files(*cartridges)
    Dir.mktmpdir("cartridges") do |folder|
      yield(*cartridges.each_with_index.map { |cartridge, n| File.join(folder, "#{n}.sfc").tap { |path| cartridge.write(path) } })
    end
  end

  # The frame each voice is first heard on, played alone on a cartridge file.
  private def first_heard_alone(path, voice)
    reader = VBlank::Diagnostics::Verifier.new(VBlank::Diagnostics::CartridgeFile.new(path), frames: 0)
    reader.hearing(only: [voice]).step(TAPE_FRAMES)
    reader.loudest_by_frame.index { |loudest| loudest > HEARD_ABOVE }
  ensure
    reader&.close
  end

  def test_the_eight_voices_are_named_and_each_is_heard_alone
    as_files(game) do |path|
      reader = VBlank::Diagnostics::Verifier.new(VBlank::Diagnostics::CartridgeFile.new(path), frames: 0)
      assert_equal (0..7).map { |n| :"voice#{n}" }, reader.channels
      reader.close

      tune = first_heard_alone(path, :voice0)
      beep = first_heard_alone(path, :voice1)

      refute_nil tune, "the tune is heard alone on the first voice"
      # A song's first note reaches the chip a frame after a beep named in the same pass would.
      assert_in_delta BEEP_STARTS - TUNE_STARTS, beep - tune, 1, "and the beep alone on the second, not the tune before it"
      assert_nil first_heard_alone(path, :voice5), "a voice nothing plays is silent"
    end
  end

  # The first voice alone is the tune as a game with no beep sounds it, and the second alone the
  # beep as a game with no tune does: each note's start, loudness and pitch
  # (Diagnostics::SoundMatch). A voice silent on both sides fails, as nothing to compare.
  def test_the_tune_is_heard_alone_on_the_first_voice_and_the_beep_on_the_second
    as_files(game, game(with_beep: false), game(with_tune: false)) do |both, tune_only, beep_only|
      assert_heard_alike both, tune_only, listen, hearing: [[:voice0], [:voice0]]
      assert_heard_alike both, beep_only, listen, hearing: [[:voice1], [:voice1]]
    end
  end

  # Silencing a voice part way through leaves it running: heard again, it sounds as the same voice
  # never silenced, with its envelope where time has taken it.
  def test_a_voice_heard_again_sounds_as_if_never_silenced
    as_files(game) do |path|
      cartridge = VBlank::Diagnostics::CartridgeFile.new(path)
      interrupted = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
      interrupted.hearing(only: [:voice1]).step(BEEP_STARTS + 4)
      interrupted.hearing(only: [:voice5]).step(4)
      interrupted.hearing(only: [:voice1]).step(4)
      unbroken = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
      unbroken.hearing(only: [:voice1]).step(BEEP_STARTS + 12)

      # The first few samples of the frame a change is made in were made before it, as the chip runs a
      # little behind the processor: the window's first frame is not looked at.
      assert_operator interrupted.loudest_by_frame.last(8)[1, 3].max, :<=, HEARD_ABOVE,
                      "the beep is silent while a voice nothing plays is heard"
      assert_operator unbroken.loudest_by_frame.last(8)[1, 3].min, :>, HEARD_ABOVE,
                      "where it sounds unsilenced"
      assert_equal unbroken.last_frame_samples, interrupted.last_frame_samples
    ensure
      interrupted&.close
      unbroken&.close
    end
  end

  # bsnes clears which voices are silenced as it loads a state, and the reader chooses them again:
  # a voice chosen before a state is put back is still the only one heard after it.
  def test_the_voices_chosen_are_kept_across_a_state_loaded
    as_files(game) do |path|
      Dir.mktmpdir("states") do |folder|
        state = File.join(folder, "beep.state")
        cartridge = VBlank::Diagnostics::CartridgeFile.new(path)
        played = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
        played.step(BEEP_STARTS + 4).save_state(state)
        loaded = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
        loaded.hearing(only: [:voice5]).load_state(state).step(4)

        assert_operator played.step(4).loudest_by_frame.last, :>, HEARD_ABOVE, "the tune and the beep sound"
        assert_operator loaded.loudest_by_frame.last, :<=, HEARD_ABOVE, "and a voice nothing plays is all that is heard"
      ensure
        played&.close
        loaded&.close
      end
    end
  end

  def test_two_files_of_one_game_are_heard_alike
    as_files(game, game) { |ours, theirs| assert_heard_alike ours, theirs, listen }
  end

  # The effect played quieter: the mix differs, and played a voice at a time the second voice, the
  # effect's, is named, and the tune's is alike.
  def test_a_wrong_effect_is_named_by_its_voice
    as_files(game, game(beep_volume: 5)) do |ours, theirs|
      failure = assert_raises(Minitest::Assertion) { assert_heard_alike ours, theirs, listen }

      assert_match(/Played alone, the voice1 voice differs:\n  At [\d.]+ s the loudness is/, failure.message)
      assert_match(/Played alone, these voices are alike: [^\n]*voice0/, failure.message)
      refute_match "the voice0 voice differs", failure.message
    end
  end
end
