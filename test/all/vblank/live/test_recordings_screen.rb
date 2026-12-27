# frozen_string_literal: true

require "test_helper"
require "vblank/live"
require "tmpdir"

# The screen of recordings with no window: what it draws, and what its keys, clicks and wheel do.
class TestRecordingsScreen < Minitest::Test
  RecordingList = VBlank::Live::RecordingList
  RecordingsScreen = VBlank::Live::RecordingsScreen
  WindowMenu = VBlank::Live::WindowMenu

  # A video being made, as a test moves it on.
  class StandInJob
    attr_accessor :frames_done, :frames, :outcome
    attr_reader :cancelled

    def cancel = @cancelled = true

    def initialize
      @frames_done = 0
      @frames = nil
      @outcome = nil
    end

    def finished? = !outcome.nil?
    def wait = outcome
  end

  Outcome = VBlank::Live::VideoJob::Outcome

  private def write_recording(folder, name, digest: "aaaa")
    path = File.join(folder, "#{name}.recording")
    File.write(path, "vblank-recording 1\ntitle Test\nmade #{name[0, 10]} #{name[11, 8].tr("-", ":")}\nrate 60 1\n" \
                     "state 2\nvblank-state 1\nbuild gba #{digest}\n3900 0\nend\n")
    path
  end

  # A screen over +folder+; yields it, and what it was asked to do.
  private def screen_over(folder, record_key: "F8", fails: nil, videos: VBlank::Live::VideoMaker.new)
    asked = []
    job = StandInJob.new
    start = lambda do |path|
      raise VBlank::Live::RecordingVideo::Failed, fails if fails

      asked << path
      job
    end
    screen = RecordingsScreen.new(list: RecordingList.new(folder, digest: "aaaa"), record_key: record_key,
                                  videos: videos, start_video: start, open_folder: -> { asked << :folder })
    screen.open
    settle(screen)
    yield screen, asked, job
  end

  private def settle(screen)
    nil while screen.tick
  end

  # What the screen draws at this size once its rows in view have been read.
  private def words(screen, width: 720, height: 480)
    screen.drawing(width: width, height: height, density: 1.0)
    settle(screen)
    screen.drawing(width: width, height: height, density: 1.0).grep(WindowMenu::Words).map(&:text)
  end

  private def shows?(screen, text, **size) = words(screen, **size).any? { |each| each.include?(text) }

  private def with_three
    Dir.mktmpdir do |folder|
      old = write_recording(folder, "2026-12-27 08-00-00", digest: "bbbb")
      made = write_recording(folder, "2026-12-27 09-00-00")
      File.write(RecordingList.video_path(made), "a video")
      ready = write_recording(folder, "2026-12-27 10-00-00")
      yield folder, ready, made, old
    end
  end

  def test_it_lists_each_recording_with_when_how_long_and_where_it_stands
    with_three do |folder|
      screen_over(folder) do |screen|
        shown = words(screen)

        assert_includes shown, "Recordings"
        assert_includes shown, "2026-12-27 10:00"
        assert_includes shown, "1:05"
        assert_includes shown, "Make video"
        assert_includes shown, "Video made"
        assert_includes shown, "Made on another version of the game"
        assert_operator shown.index("2026-12-27 10:00"), :<, shown.index("2026-12-27 08:00")
      end
    end
  end

  def test_enter_makes_the_video_and_shows_how_far_it_has_come
    with_three do |folder, ready|
      screen_over(folder) do |screen, asked, job|
        screen.press(:enter)
        job.frames = 200
        job.frames_done = 80

        assert_equal [ready], asked
        assert shows?(screen, "Making the video 40%")
        assert_predicate screen, :busy?
      end
    end
  end

  def test_enter_on_a_made_video_opens_the_folder_and_on_another_versions_says_why_not
    with_three do |folder|
      screen_over(folder) do |screen, asked|
        screen.press(:down)
        screen.press(:enter)
        screen.press(:down)
        screen.press(:enter)

        assert_equal [:folder], asked
        assert shows?(screen, "another version of the game, so its video cannot be")
      end
    end
  end

  def test_no_ffmpeg_is_told_on_the_screen_and_a_key_goes_back_to_the_list
    with_three do |folder|
      screen_over(folder, fails: "This computer does not have ffmpeg, which makes the video.") do |screen|
        screen.press(:enter)

        assert shows?(screen, "does not have ffmpeg")
        screen.press(:close)

        assert_predicate screen, :open?
        assert shows?(screen, "Make video")
      end
    end
  end

  private def fail_job(screen, job, words = "The video was not made. There is no room left on the disk.")
    job.outcome = Outcome.new(state: :failed, words: words)
    settle(screen)
  end

  def test_a_video_that_fails_while_the_screen_is_up_shows_why_and_offers_to_try_again
    with_three do |folder, ready|
      screen_over(folder) do |screen, asked, job|
        screen.press(:enter)
        fail_job(screen, job)

        assert shows?(screen, "no room left")
        assert shows?(screen, "try again")
        job.outcome = nil
        screen.press(:enter)

        assert_equal [ready, ready], asked
        assert shows?(screen, "Making the video")
      end
    end
  end

  def test_a_video_that_fails_while_the_screen_is_shut_marks_its_row_and_keeps_why
    with_three do |folder|
      videos = VBlank::Live::VideoMaker.new
      screen_over(folder, videos: videos) do |screen, asked, job|
        screen.press(:enter)
        screen.press(:close)
        fail_job(screen, job)

        assert_equal "The video was not made. See Recordings.", videos.take_news
        assert_nil videos.take_news
        screen.open
        assert_includes words(screen), "Video not made"
        screen.press(:enter)

        assert shows?(screen, "no room left")
        assert_equal 1, asked.size
        screen.press(:close)

        assert_nil screen.dialog_text
        assert_predicate screen, :open?
        assert_includes words(screen), "Video not made"
      end
    end
  end

  def test_a_video_made_is_told_as_news
    with_three do |folder|
      videos = VBlank::Live::VideoMaker.new
      screen_over(folder, videos: videos) do |screen, _, job|
        screen.press(:enter)
        job.outcome = Outcome.new(state: :done, words: nil)
        settle(screen)

        assert_equal "The video is made", videos.take_news
      end
    end
  end

  # A screen made again, as when a game is replaced, finds the video being made and its progress.
  def test_another_screen_finds_the_video_being_made
    with_three do |folder|
      videos = VBlank::Live::VideoMaker.new
      screen_over(folder, videos: videos) do |screen, _, job|
        screen.press(:enter)
        job.frames = 10
        job.frames_done = 5
      end
      screen_over(folder, videos: videos) do |screen, asked|
        assert shows?(screen, "Making the video 50%")
        screen.press(:down)
        screen.press(:down)
        screen.press(:enter)

        assert_empty asked
      end
    end
  end

  def test_enter_on_the_video_being_made_asks_whether_to_stop_it
    with_three do |folder|
      screen_over(folder) do |screen, _, job|
        screen.press(:enter)
        screen.press(:enter)

        assert_equal "Stop making this video?", screen.dialog_text
        screen.press(:close)
        refute job.cancelled
        assert_nil screen.dialog_text
        screen.press(:enter)
        screen.press(:enter)

        assert job.cancelled
        assert_nil screen.dialog_text
      end
    end
  end

  def test_the_question_about_stopping_goes_when_the_video_is_made
    with_three do |folder|
      screen_over(folder) do |screen, _, job|
        screen.press(:enter)
        screen.press(:enter)
        job.outcome = Outcome.new(state: :done, words: nil)
        settle(screen)

        assert_nil screen.dialog_text
      end
    end
  end

  def test_a_recording_from_another_version_with_its_video_there_opens_the_folder
    Dir.mktmpdir do |folder|
      path = write_recording(folder, "2026-12-27 08-00-00", digest: "bbbb")
      File.write(RecordingList.video_path(path), "a video")
      screen_over(folder) do |screen, asked|
        assert_includes words(screen), "Video made"
        screen.press(:enter)

        assert_equal [:folder], asked
      end
    end
  end

  # A long reason in a small screen: the words that say how to go on stay in view, and up and down
  # move through the reason.
  def test_a_long_message_keeps_its_hint_in_view_and_scrolls
    with_three do |folder|
      reason = (1..60).map { |at| "word#{at}" }.join(" ")
      screen_over(folder) do |screen, _, job|
        screen.press(:enter)
        fail_job(screen, job, reason)
        small = { width: 320, height: 240 }
        first = words(screen, **small)
        parts = screen.drawing(width: 320, height: 240, density: 1.0).grep(WindowMenu::Words)

        assert first.join(" ").include?("word1 ")
        refute first.join(" ").include?("word60")
        assert first.join(" ").include?("try again")
        assert first.join(" ").include?("Up and down")
        parts.each { |part| assert_operator part.letters.last.to[1] + part.letters.last.to[3], :<=, 241, part.text }
        50.times { screen.press(:down) }
        last = words(screen, **small).join(" ")

        assert last.include?("word60")
        assert last.include?("try again")
        screen.wheel(-100)

        assert words(screen, **small).join(" ").include?("word1 ")
      end
    end
  end

  # A file a person named is read like any other; one that cannot be read is shown by its name.
  def test_a_long_name_is_cut_before_the_length_column
    Dir.mktmpdir do |folder|
      name = "a very long name a person gave this recording of theirs, and then some more of it"
      File.write(File.join(folder, "#{name}.recording"), "not a recording\n")
      screen_over(folder) do |screen|
        shown = screen.drawing(width: 720, height: 480, density: 1.0).grep(WindowMenu::Words)
                      .find { |part| part.text.start_with?("a very") }

        assert shown.text.end_with?("..."), shown.text
        assert_operator shown.letters.last.to[0] + shown.letters.last.to[2], :<, 200 # where the length begins
      end
    end
  end

  def test_with_none_it_tells_how_to_make_one_with_the_players_own_key
    Dir.mktmpdir do |folder|
      screen_over(folder, record_key: "F11") do |screen|
        assert shows?(screen, "No recordings yet.")
        assert shows?(screen, "Press F11")
      end
      screen_over(folder, record_key: nil) do |screen|
        assert shows?(screen, "Start recording in the menu")
      end
    end
  end

  def test_many_recordings_scroll_with_the_keys_and_the_wheel
    Dir.mktmpdir do |folder|
      40.times { |at| write_recording(folder, format("2026-12-27 10-00-%02d", at)) }
      screen_over(folder) do |screen|
        refute shows?(screen, "1 of 1")
        first_shown = words(screen).count { |text| text.start_with?("2026-") }
        39.times { screen.press(:down) }
        settle(screen)

        assert_operator first_shown, :<, 40
        assert shows?(screen, "40 of 40")
        screen.wheel(-100)
        settle(screen)

        assert_equal first_shown, words(screen).count { |text| text.start_with?("2026-") }
        assert shows?(screen, "#{first_shown} of 40")
      end
    end
  end

  def test_only_the_rows_in_view_are_read
    Dir.mktmpdir do |folder|
      paths = Array.new(40) { |at| write_recording(folder, format("2026-12-27 10-00-%02d", at)) }
      list = RecordingList.new(folder, digest: "aaaa")
      screen = RecordingsScreen.new(list: list, record_key: nil, start_video: nil, open_folder: nil)
      screen.open
      screen.drawing(width: 720, height: 480, density: 1.0)
      settle(screen)

      assert_nil list.row(paths.first) # the oldest, far below
      refute_nil list.row(paths.last)
    end
  end

  def test_a_click_on_a_row_chooses_it_and_on_back_shuts_the_screen
    with_three do |folder, ready|
      screen_over(folder) do |screen, asked|
        parts = screen.drawing(width: 720, height: 480, density: 1.0)
        first = parts.grep(WindowMenu::Words).find { |part| part.text == "2026-12-27 10:00" }.letters.first.to
        screen.click(first[0], first[1] + 2)

        assert_equal [ready], asked # the newest is chosen already, so a click does what Enter does
        back = parts.grep(WindowMenu::Words).find { |part| part.text == "Back" }.letters.first.to
        screen.click(back[0], back[1] + 2)

        refute_predicate screen, :open?
      end
    end
  end

  def test_a_click_on_another_row_chooses_it_and_a_second_click_acts
    with_three do |folder, _, made|
      screen_over(folder) do |screen, asked|
        second = screen.drawing(width: 720, height: 480, density: 1.0).grep(WindowMenu::Words)
                       .find { |part| part.text == "2026-12-27 09:00" }.letters.first.to
        screen.click(second[0], second[1] + 2)

        assert_equal made, screen.chosen_path
        assert_empty asked
        screen.click(second[0], second[1] + 2)

        assert_equal [:folder], asked
      end
    end
  end

  # Every word of a narrow screen is inside it.
  def test_the_smallest_screen_keeps_every_word_inside_it
    with_three do |folder|
      screen_over(folder) do |screen|
        words(screen, width: 320, height: 240)
        parts = screen.drawing(width: 320, height: 240, density: 1.0).grep(WindowMenu::Words)

        parts.each do |part|
          part.letters.each do |letter|
            assert_operator letter.to[0] + letter.to[2], :<=, 321, part.text
            assert_operator letter.to[1] + letter.to[3], :<=, 241, part.text
          end
        end
        assert_includes parts.map(&:text), "Made on another version of the game"
      end
    end
  end
end
