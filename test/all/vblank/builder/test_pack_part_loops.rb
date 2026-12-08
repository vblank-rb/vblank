# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A part's own loop (`length:` and `loop_from:` on a Score part) given as numbers of the data pack, as a
# Score's are: the build reads them from the player's copy and the song comes round where the copy says.
class TestPackPartLoops < Minitest::Test
  Score = VBlank::Audio::Score

  private def song_built_with(folder, length:)
    path = File.join(folder, "made_up_loops.bin")
    copy = [length, 2].pack("v*")
    File.binwrite(path, copy)
    from = VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :snes,
                                      settings_file: File.join(folder, "made_up.yml"),
                                      releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      pack = data_pack(from: from, version: "1") { |slots| slots.numbers :loops, at: 0, count: 2, width: :half, signed: false }
      part = Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 2)], length: pack[:loops].number(0), loop_from: pack[:loops].number(1))
      music = songs :music, [Score.new(tempo: 150, ticks_per_beat: 24, parts: [part])]
      game_loop do
        wait_vblank
        music.play 0 if pressed(:a)
      end
    end
    b.finalize_program
    VBlank::IR::Tunes.declared_songs(b.program).first
  end

  def test_a_part_comes_round_where_the_copy_says
    Dir.mktmpdir do |folder|
      voice = song_built_with(folder, length: 12).voices.first

      assert_equal [12, 2], [voice.own_loop.end_frame, voice.own_loop.from_frame]
    end
  end
end
