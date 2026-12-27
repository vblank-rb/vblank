# frozen_string_literal: true

require "test_helper"
require "vblank/live"
require "tmpdir"

# The recordings in a game's folder, as the recordings screen lists them.
class TestRecordingList < Minitest::Test
  RecordingList = VBlank::Live::RecordingList

  private def write_recording(folder, name, digest: "aaaa", frames: 120, ended: true)
    path = File.join(folder, "#{name}.recording")
    File.write(path, "vblank-recording 1\ntitle Test\nmade #{name[0, 10]} #{name[11, 8].tr("-", ":")}\nrate 60 1\n" \
                     "state 2\nvblank-state 1\nbuild gba #{digest}\n#{frames} 0\n#{"end\n" if ended}")
    path
  end

  private def list_in(folder, recording_now: nil) = RecordingList.new(folder, digest: "aaaa") { recording_now }

  private def status(list, path) = list.read(path).status

  def test_the_newest_is_first_and_a_folder_not_there_is_empty
    Dir.mktmpdir do |folder|
      old = write_recording(folder, "2026-12-26 10-00-00")
      first = write_recording(folder, "2026-12-27 09-00-00")
      again = write_recording(folder, "2026-12-27 09-00-00 2")
      later = write_recording(folder, "2026-12-27 09-00-00 10")
      File.write(File.join(folder, "note.txt"), "no recording")

      assert_equal [later, again, first, old], list_in(folder).paths
      assert_empty list_in(File.join(folder, "none")).paths
    end
  end

  def test_a_row_tells_when_how_long_and_where_the_recording_stands
    Dir.mktmpdir do |folder|
      ready = write_recording(folder, "2026-12-27 09-00-00", frames: 150)
      made = write_recording(folder, "2026-12-27 09-00-01")
      File.write(RecordingList.video_path(made), "a video")
      other = write_recording(folder, "2026-12-27 09-00-02", digest: "bbbb")
      damaged = File.join(folder, "2026-12-27 09-00-03.recording")
      File.write(damaged, "not a recording\n")
      list = list_in(folder)

      row = list.read(ready)

      assert_equal ["2026-12-27 09:00:00", 2.5, :ready], [row.made, row.seconds, row.status]
      assert_equal :made, status(list, made)
      assert_equal :other_version, status(list, other)
      assert_equal :damaged, status(list, damaged)
    end
  end

  def test_a_file_is_read_only_when_its_row_is_asked_for
    Dir.mktmpdir do |folder|
      path = write_recording(folder, "2026-12-27 09-00-00")
      list = list_in(folder)

      assert_nil list.row(path)
      list.read(path)

      assert_equal :ready, list.row(path).status
    end
  end

  def test_the_one_being_recorded_is_marked_and_a_video_made_since_is_seen
    Dir.mktmpdir do |folder|
      now = write_recording(folder, "2026-12-27 09-00-00", ended: false)
      done = write_recording(folder, "2026-12-27 08-00-00")
      list = list_in(folder, recording_now: now)
      assert_equal :recording, status(list, now)
      assert_equal :ready, status(list, done)

      File.write(RecordingList.video_path(done), "a video")

      assert_equal :made, list.row(done).status
    end
  end

  # No file of this computer's can have such a name on a Mac, so the folder's names are given.
  def test_a_name_that_is_not_utf_8_is_listed_with_what_can_be_shown_of_it
    Dir.mktmpdir do |folder|
      names = ["bad \xFF name.recording".b.force_encoding(Encoding::UTF_8), "2026-12-27 09-00-00.recording"]
      list = RecordingList.new(folder, digest: "aaaa", names: ->(_) { names })

      assert_equal 2, list.paths.size
      bad = list.paths.find { |path| path.b.include?("\xFF".b) }
      assert_equal "bad ? name", RecordingList.shown_name(bad)
      assert_equal :damaged, status(list, bad)
      screen = VBlank::Live::RecordingsScreen.new(list: list, record_key: nil, start_video: nil, open_folder: nil)
      screen.open
      nil while screen.tick
      shown = screen.drawing(width: 720, height: 480, density: 1.0).grep(VBlank::Live::WindowMenu::Words).map(&:text)

      assert_includes shown.join(" "), "bad ? name"
    end
  end

  def test_a_video_there_already_counts_for_another_versions_recording
    Dir.mktmpdir do |folder|
      path = write_recording(folder, "2026-12-27 09-00-00", digest: "bbbb")
      File.write(RecordingList.video_path(path), "a video")

      assert_equal :made, status(list_in(folder), path)
    end
  end

  def test_reading_the_names_again_keeps_a_new_one_and_reads_a_changed_file_again
    Dir.mktmpdir do |folder|
      first = write_recording(folder, "2026-12-27 09-00-00", frames: 60)
      list = list_in(folder)
      assert_in_delta 1.0, list.read(first).seconds
      newer = write_recording(folder, "2026-12-27 10-00-00")
      write_recording(folder, "2026-12-27 09-00-00", frames: 600)

      list.refresh

      assert_equal [newer, first], list.paths
      assert_nil list.row(first)
      assert_in_delta 10.0, list.read(first).seconds
    end
  end
end
