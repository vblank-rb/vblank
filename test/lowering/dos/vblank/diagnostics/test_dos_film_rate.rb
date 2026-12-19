# frozen_string_literal: true

require "test_helper"
require "json"
require "open3"
require "tmpdir"

# A film of a DOS program starts at the program's first frame, and runs at the rate the card drew
# (Film.make's +frame_rate:+), so it lasts as long as the play did, sound and picture still in step.
# A program VBlank did not build is not held for a start gate it never closes.
class TestDOSFilmRate < Minitest::Test
  # A film plays each side in a copy of this process, and only the main Ractor may fork.
  runs_on_the_main_ractor!

  X86 = VBlank::IR::Backends::DOS::X86
  Film = VBlank::Diagnostics::Film
  DOSEXE = VBlank::Cartridge::DOSEXE

  FRAMES = 280
  PART_END_HOLD = 56 # 0.8 s at seventy frames a second

  def setup
    VBlank::Diagnostics::Emulator.load_dos!
  end

  # An EXE that sets mode 13h, which the card draws seventy pictures a second in, and sounds a tone.
  private def mode_13h_with_a_tone
    asm = X86.new
    asm.mov(:ax, 0x13)
    asm.int(0x10)
    asm.mov(:al, 0xB6)
    asm.out_byte(0x43)
    asm.mov(:ax, 1193)
    asm.out_byte(0x42)
    asm.mov(:al, :ah)
    asm.out_byte(0x42)
    asm.in_byte(0x61)
    asm.or(:al, 3)
    asm.out_byte(0x61)
    asm.label("forever")
    asm.jmp("forever")
    data_segment = (asm.here + 15) / 16
    assembled = asm.assemble(data: data_segment)
    DOSEXE.new(assembled.bytes.ljust(data_segment * 16, "\0"), title: "MODE13", entry: [0, 0],
                                 stack: [data_segment, 0xFFFE], extra_paragraphs: 0x1000,
                                 relocations: assembled.segment_words.map { |at| [0, at] })
  end

  # The same program as another linker makes it: no VBlank signature in its header.
  private def foreign_bytes(exe)
    bytes = exe.bytes.dup
    bytes[DOSEXE::SIGNATURE_AT, DOSEXE::SIGNATURE.bytesize] = "\0" * DOSEXE::SIGNATURE.bytesize
    bytes
  end

  private def in_folder_with(bytes)
    Dir.mktmpdir("dos-film-rate") do |dir|
      path = File.join(dir, "MODE13.EXE")
      File.binwrite(path, bytes)
      yield path, dir
    end
  end

  private def probed(path, key)
    json, status = Open3.capture2("ffprobe", "-v", "error", "-count_frames", "-select_streams", key, "-show_entries",
                                  "stream=r_frame_rate,nb_read_frames,duration", "-of", "json", path)
    assert status.success?, "ffprobe read #{path}"
    JSON.parse(json).fetch("streams").first
  end

  def test_a_program_vblank_did_not_build_is_not_held_so_its_first_frame_is_the_first_the_film_shows
    in_folder_with(foreign_bytes(mode_13h_with_a_tone)) do |path, _dir|
      probe = VBlank::Diagnostics::DOSProbe.new(path, built: false)

      assert_equal 0, probe.frames_played, "no frame is played before the film's first"
    ensure
      probe&.close
    end
  end

  def test_a_program_vblank_built_is_still_held_until_its_gate_closes_or_the_wait_ends
    in_folder_with(mode_13h_with_a_tone.bytes) do |path, _dir|
      probe = VBlank::Diagnostics::DOSProbe.new(path, built: true)

      assert_operator probe.frames_played, :>, 0
    ensure
      probe&.close
    end
  end

  def test_the_card_draws_seventy_pictures_a_second_in_mode_13h
    in_folder_with(foreign_bytes(mode_13h_with_a_tone)) do |path, _dir|
      probe = VBlank::Diagnostics::DOSProbe.new(path, built: false)
      probe.step(6)

      assert_equal 70, probe.frames_per_second.round
    ensure
      probe&.close
    end
  end

  def test_a_film_made_at_the_cards_rate_lasts_as_long_as_the_play_with_the_sound_as_long
    in_folder_with(foreign_bytes(mode_13h_with_a_tone)) do |path, dir|
      film = File.join(dir, "film.mp4")
      Film.make(film, sides: { "dos" => -> { VBlank::Diagnostics::FilmCartridge.open(path) } }, parts: [1..FRAMES],
                      scale: 1, sound: "dos", frame_rate: 70)
      video = probed(film, "v:0")
      audio = probed(film, "a:0")

      assert_equal "70/1", video.fetch("r_frame_rate")
      assert_equal (FRAMES - 1) + PART_END_HOLD, Integer(video.fetch("nb_read_frames")), "a frame each, the last held"
      assert_in_delta Float(video.fetch("duration")), Float(audio.fetch("duration")), 0.05, "sound as long as the picture"
      assert_in_delta ((FRAMES - 1) + PART_END_HOLD) / 70.0, Float(video.fetch("duration")), 0.02
    end
  end

  def test_a_film_with_no_rate_named_is_still_sixty_frames_a_second
    in_folder_with(mode_13h_with_a_tone.bytes) do |path, dir|
      film = File.join(dir, "film.mp4")
      Film.make(film, sides: { "dos" => -> { VBlank::Diagnostics::FilmCartridge.open(path) } }, parts: [1..20], scale: 1)

      assert_equal "60/1", probed(film, "v:0").fetch("r_frame_rate")
    end
  end

  def test_a_rate_that_is_not_a_whole_number_of_frames_is_refused
    assert_raises(ArgumentError) do
      Film.make("never.mp4", sides: { "dos" => -> {} }, parts: [1..2], frame_rate: 69.9)
    end
  end
end
