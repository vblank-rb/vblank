# frozen_string_literal: true

require "test_helper"

# Where a Genesis song's notes stop being kept in a few bytes and go back to a word for each part
# (SongTable.kind_entry): a byte counts 256 kinds of note, and holds how many frames after a note
# its rest comes up to 254. The table's size tells which it is, since a wide note is longer; each
# case is played as well, so the player reads both forms as the interpreter does. A song with too
# few notes to save more than the player's added code keeps its notes whole.
class TestGenesisSongNoteLimits < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score

  # A step in frames between notes, which leaves a rest after each.
  GAP = 2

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
    program = builder.program
    program.console = :genesis
    program
  end

  # +kinds+ kinds of note: the rest every note has after it, and +kinds+ - 1 different notes (a pitch and a volume
  # each), every one played twice. After them comes a note whose rest is +after+ frames on, if any.
  private def program_of(kinds, after: nil)
    combos = (36..95).to_a.product((1..15).to_a).first(kinds - 1)
    notes = (combos + combos).each_with_index.map { |(key, volume), at| Score::Note.new(at: at * GAP, key: key, volume: volume, length: 1) }
    length = notes.size * GAP
    if after
      notes << Score::Note.new(at: length, key: 60, length: after)
      length += after
    end
    program_with(Score.new(tempo: 3600, ticks_per_beat: 1, length: length + 4, parts: [Score::Part.new(notes: notes)]))
  end

  private def data_bytes(program) = Genesis.new.build(program).built.bytes.fetch(:data)

  def test_a_table_of_256_kinds_keeps_notes_in_bytes_and_one_of_257_does_not
    sizes = [255, 256, 257].map { |kinds| data_bytes(program_of(kinds)) }

    assert_operator sizes[2] - sizes[1], :>, (sizes[1] - sizes[0]) + 500
  end

  def test_a_rest_254_frames_after_its_note_fits_a_byte_and_255_does_not
    sizes = [253, 254, 255].map { |after| data_bytes(program_of(100, after: after)) }

    assert_equal sizes[1], sizes[0]
    assert_operator sizes[2] - sizes[1], :>, 300
  end

  [255, 256, 257].each do |kinds|
    define_method(:"test_#{kinds}_kinds_play_as_the_interpreter_does") do
      Genesis::CheckedRun.new.run(program_of(kinds), frames: (kinds * 2 * GAP) + 20)
    end
  end

  [254, 255].each do |after|
    define_method(:"test_a_rest_#{after}_frames_after_its_note_plays_as_the_interpreter_does") do
      Genesis::CheckedRun.new.run(program_of(100, after: after), frames: (200 * GAP) + after + 20)
    end
  end

  private def table_of(program) = Genesis.new.build(program).built.song_table

  # What the finished cartridge takes, code and data, with the notes kept the way +form+ says (nil:
  # as the build picks).
  private def cartridge_bytes(program, form)
    bytes = Genesis.new.build(program, song_notes: form).built.bytes
    bytes.fetch(:code) + bytes.fetch(:data)
  end

  def test_a_song_of_a_few_notes_keeps_them_whole
    refute table_of(program_of(3)).kinds
  end

  def test_a_song_of_a_few_notes_plays_as_the_interpreter_does
    Genesis::CheckedRun.new.run(program_of(3), frames: 60)
  end

  def test_a_song_of_hundreds_of_notes_keeps_them_as_kinds
    assert table_of(program_of(200)).kinds
  end

  # The form the build picks is never bigger, counted on the finished cartridge, than the form it
  # did not pick.
  def test_the_cartridge_chosen_is_never_bigger_than_the_one_with_notes_kept_the_other_way
    [3, 8, 20, 40, 80, 150, 300].each do |kinds|
      program = program_of(kinds)
      chosen = cartridge_bytes(program, nil)
      whole = cartridge_bytes(program, :whole)
      as_kinds = cartridge_bytes(program, :kinds)

      assert_operator chosen, :<=, [whole, as_kinds].min, "with #{kinds} kinds"
    end
  end

  def test_the_player_code_kinds_add_is_what_the_cartridge_gains
    program = program_of(3)
    table = table_of(program)
    code = lambda do |form|
      Genesis.new.build(program, song_notes: form).built.bytes.fetch(:code)
    end

    assert_in_delta table.player_bytes, code.call(:kinds) - code.call(:whole), 16
  end
end
