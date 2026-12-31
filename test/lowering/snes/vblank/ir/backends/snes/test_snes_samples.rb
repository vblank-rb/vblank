# frozen_string_literal: true

require "test_helper"
require "stringio"

# Recordings on a Super Nintendo. The Advance's processor mixes every recording a game plays into
# one stream; the S-DSP plays each on a voice of its own, reading it from the sound unit's memory
# in BRR, its own packing of four bits a sample (fullsnes, "SNES APU DSP BRR Samples"). The
# cartridge keeps the interpreter's count of where each recording has got to, so it logs a loop
# coming round, and a recording ending, on the same frame; the voices sound the first four.
class TestSNESSamples < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Build = VBlank::IR::Build
  VOICE = 4 << 4 # the first voice recordings play on, past the four the Advance's voices take
  ENVX = 0x8
  TABLE = SNES::Runtime::Sound::TABLE_AT

  # 64 samples recorded at 32000 a second: a ramp of steps of sixteen, -112 up to 112 and back,
  # which BRR keeps exactly (each a whole number of its four-bit steps at the largest shift).
  RAMP = ((-7..7).to_a + (-7..7).to_a.reverse + (-7..7).to_a + (-7..7).to_a.reverse + [0, 0, 0, 0]).map { |n| n * 16 }
  CLIP = RAMP.pack("c*")

  private def game(*body, frames:)
    program = Build.program(Build.enable_sound, Build.sample(:clip, CLIP, 32_000), *body, Build.loop_(Build.wait_vblank))
    program.console = :snes # the interpreter mixes at the Super Nintendo's rate
    SNES::CheckedRun.new.run(program, frames: frames)
  end

  # Played at the note it was recorded at, a recording made at 32000 a second reads one sample of
  # itself for each of the DSP's: pitch $1000. At :full it is 127 on both sides, held at a fixed gain.
  def test_a_recording_plays_on_a_voice_of_its_own
    run = game(Build.play_sample(:clip, loop: true), frames: 2)
    dsp = run.dsp_registers

    assert_equal [0x00, 0x10], [dsp.getbyte(VOICE + 2), dsp.getbyte(VOICE + 3)], "the pitch"
    assert_equal [0x7F, 0x7F], [dsp.getbyte(VOICE), dsp.getbyte(VOICE + 1)], "the volume"
    assert_equal 0x7F, dsp.getbyte(VOICE + ENVX), "sounding"
    assert_equal [:clip], run.active_samples
  end

  # The first +blocks+ blocks of the recording on the first recording voice, decoded as fullsnes
  # decodes BRR with filter nought: each four-bit sample shifted left by the block's range and
  # right by one.
  private def decoded_blocks(run, blocks)
    ram = run.apu_ram
    source = run.dsp_registers.getbyte(VOICE + 4)
    start = ram.getbyte(TABLE + (source * 4)) | (ram.getbyte(TABLE + (source * 4) + 1) << 8)
    ram.byteslice(start, 9 * blocks).bytes.each_slice(9).flat_map do |header, *bytes|
      range = header >> 4
      bytes.flat_map { |byte| [byte >> 4, byte & 0xF] }.map { |n| ((n >= 8 ? n - 16 : n) << range) >> 1 }
    end
  end

  # A byte comes back as 64 of itself: the recording is kept at half (SNES::Samples::BYTE_TO_SAMPLE),
  # and the decoder keeps fifteen bits of the sixteen.
  def test_the_recording_is_kept_in_brr
    run = game(Build.play_sample(:clip, loop: true), frames: 2)

    assert_equal RAMP.map { |sample| sample * 64 }, decoded_blocks(run, 4)
  end

  # Steps of one are the smallest a recording has, and each comes back as half too.
  def test_a_quiet_recording_is_kept_at_half
    quiet = [-3, -2, -1, 0, 1, 2, 3, 0] * 8
    program = Build.program(Build.enable_sound, Build.sample(:quiet, quiet.pack("c*"), 32_000),
                            Build.play_sample(:quiet, loop: true), Build.loop_(Build.wait_vblank))
    program.console = :snes
    run = SNES::CheckedRun.new.run(program, frames: 2)

    assert_equal quiet.map { |sample| sample * 64 }, decoded_blocks(run, 4)
  end

  # Held from the fourth of 40 samples, the recording is laid out as one block up to the loop and
  # 37 blocks round it (Samples.recording), the held part going on across the seam.
  def test_the_seam_of_a_loop_is_kept_at_half
    samples = CLIP.byteslice(0, 40).unpack("c*")
    program = Build.program(Build.enable_sound, Build.sample(:held, CLIP.byteslice(0, 40), 32_000, holds_from: 3),
                            Build.play_sample(:held, loop: true), Build.loop_(Build.wait_vblank))
    program.console = :snes
    run = SNES::CheckedRun.new.run(program, frames: 2)
    laid = samples.first(3) + samples.drop(3).cycle.take((38 * 16) - 3)

    assert_equal laid.map { |sample| sample * 64 }, decoded_blocks(run, 38)
  end

  # A recording played once ends: 64 samples at 32000 a second last two milliseconds, gone by the next
  # frame; its voice falls silent (ENVX nought), and nothing sounds.
  def test_a_recording_played_once_ends
    run = game(Build.play_sample(:clip), frames: 4)

    assert_equal 0, run.dsp_registers.getbyte(VOICE + ENVX)
    assert_empty run.active_samples
  end

  # A recording asked to loop comes round from its start, 532 samples of the DSP's a frame against
  # 64 of it, and the log says so each time round, as the interpreter's does.
  def test_a_looping_recording_logs_each_time_round
    run = game(Build.play_sample(:clip, loop: true), frames: 3)

    assert_operator run.audio.count([:sample, :clip]), :>, 10
  end

  # A recording that holds from a point not on a block, round a held part of 37 samples, a length no
  # block divides: the cartridge's count logs it coming round as the interpreter's mix does, frame by
  # frame (the checked run holds both), and the voice sounds on, the held part laid out on whole
  # blocks (Samples.recording).
  def test_a_recording_held_from_a_point_off_a_block_comes_round_with_the_interpreter
    program = Build.program(Build.enable_sound, Build.sample(:held, CLIP.byteslice(0, 40), 32_000, holds_from: 3),
                            Build.play_sample(:held, loop: true), Build.loop_(Build.wait_vblank))
    program.console = :snes
    run = SNES::CheckedRun.new.run(program, frames: 6)

    assert_equal 0x7F, run.dsp_registers.getbyte(VOICE + ENVX)
    assert_equal [:held], run.active_samples
  end

  # At :half the mix takes 256 of 512, which is 127 * 256 / 512 = 63.5 of the DSP's volume, 64 ($40);
  # an octave up, C5 against the C4 it was recorded at, reads 523 / 262 of a sample each of the
  # DSP's: 65536 * 523 / 262 = 130824 (IR::Mixing.step, rounded), over 16, $1FF0.
  def test_volume_and_pitch_reach_the_voice
    dsp = game(Build.play_sample(:clip, loop: true, volume: :half, pitch: :C5), frames: 2).dsp_registers

    assert_equal 0x40, dsp.getbyte(VOICE), "the volume"
    assert_equal [0xF0, 0x1F], [dsp.getbyte(VOICE + 2), dsp.getbyte(VOICE + 3)], "the pitch"
  end

  # Five recordings at once: the first four on voices 4 to 7, and the fifth on the first voice this
  # game leaves free, the one a song's first square part would have had.
  def test_a_fifth_recording_sounds_on_a_voice_the_game_left_free
    run = game(*Array.new(5) { Build.play_sample(:clip, loop: true) }, frames: 2)
    sounding = [4, 5, 6, 7, 0].map { |voice| run.dsp_registers.getbyte((voice << 4) + ENVX) }

    assert_equal [:clip] * 5, run.active_samples
    assert_equal [0x7F] * 5, sounding
  end

  # stop_sample with no name stops every recording.
  def test_stop_sample_with_no_name_stops_them_all
    n = Build.var_ref(:n)
    program = Build.program(Build.enable_sound, Build.sample(:clip, CLIP, 32_000), Build.play_sample(:clip, loop: true),
                            Build.play_sample(:clip, loop: true),
                            Build.loop_(Build.add(:n, 1), Build.if_(Build.binop(:==, n, Build.int(2)), Build.stop_sample),
                                        Build.wait_vblank))
    program.console = :snes
    run = SNES::CheckedRun.new.run(program, frames: 5)

    assert_equal [0, 0], [run.dsp_registers.getbyte(VOICE + ENVX), run.dsp_registers.getbyte((5 << 4) + ENVX)]
    assert_empty run.active_samples
  end

  # How many of the chip's output samples sound at more than a hundredth of full, over half a
  # second, for a recording of +pcm+ made at 8192 a second and played once.
  private def samples_heard(pcm)
    rom = VBlank.build("END", console: :snes, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      draw_text "E", 8, 8, :white
      tone = sample :tone, pcm: pcm, rate: 8192
      frame = 0
      game_loop do
        tone.play if frame == 2
        frame += 1
      end
    end
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0)
    reader.step(30)
    heard = reader.audio_samples.each_slice(2).count { |left, _right| left.abs > 300 }
    reader.close
    heard
  end

  # The chip mutes a voice at the block that ends a recording without looping, so silence follows
  # the sound of such a recording (Samples::MUTED_TAIL_SAMPLES). All that is heard of +pcm+ is
  # what is heard with far more silence after it, where nothing of the sound can be lost.
  private def assert_heard_to_the_end(pcm, what)
    whole = samples_heard(pcm + ([0] * 64))

    assert_operator whole, :>, 0, "#{what}: heard at all, with silence after it"
    assert_equal whole, samples_heard(pcm), what
  end

  # Sixteen samples are one block, about 2 ms.
  def test_a_recording_of_one_block_is_heard
    assert_heard_to_the_end([127] * 16, "one block")
  end

  def test_the_last_block_of_a_longer_recording_is_heard
    assert_heard_to_the_end(([0] * 64) + ([127] * 16), "a loud last block after silence")
    assert_heard_to_the_end([127] * 320, "twenty loud blocks")
    assert_heard_to_the_end(([0] * 64) + ([127] * 20), "a last block part full")
  end

  # A recording beside a song: each frame moves the recordings on before the music plays, as the
  # interpreter's does, and the checked run holds the log's order to it.
  def test_a_recording_beside_a_song_logs_in_the_interpreters_order
    program = Build.program(Build.enable_sound, Build.sample(:clip, CLIP, 32_000),
                            Build.song(:tune, events: [[0, 440], [2, 494]], total_frames: 4),
                            Build.play_sample(:clip, loop: true), Build.play_song(:tune), Build.loop_(Build.wait_vblank))
    program.console = :snes
    run = SNES::CheckedRun.new.run(program, frames: 5)

    assert_includes run.audio, [:note, :tune, 494]
  end

  # stop_sample lets its voice go.
  # Nothing to stop, and the log still holds the stop, as the interpreter's does.
  def test_a_game_that_stops_a_recording_and_never_plays_one_builds_and_stops_nothing
    by_name = game(Build.stop_sample(:clip), frames: 3)
    every = game(Build.stop_sample, frames: 3)

    [by_name, every].each do |run|
      assert_includes run.audio, [:stop_sample]
      assert_empty run.active_samples
    end
  end

  def test_stop_sample_silences_it
    n = Build.var_ref(:n)
    program = Build.program(Build.enable_sound, Build.sample(:clip, CLIP, 32_000), Build.play_sample(:clip, loop: true),
                            Build.loop_(Build.add(:n, 1), Build.if_(Build.binop(:==, n, Build.int(2)), Build.stop_sample(:clip)),
                                        Build.wait_vblank))
    program.console = :snes
    run = SNES::CheckedRun.new.run(program, frames: 5)

    assert_equal 0, run.dsp_registers.getbyte(VOICE + ENVX)
    assert_empty run.active_samples
  end
end
