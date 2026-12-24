# frozen_string_literal: true

require "test_helper"
require "guide_pages"
require "written_examples"
require "guide_marker"

# The games on the guides' pages are for the Game Boy Advance, as their pictures show, so this
# plays on the runs that play games as one.
#
# Every page under guides/ is read, so a new page is held to this with no new test: each game on it
# builds and plays, and each picture it asks the website for shows something. The commands the
# pages quote are run by test/lowering/gba/vblank/test_guide_commands.rb.
class TestGuides < Minitest::Test
  include WrittenExamples

  # A game on a page sets a constant of Object, which only the main Ractor may.
  runs_on_the_main_ractor!

  # The games of a page: each whole game file, and each body of a game block. A file the page
  # shows that is no game (a test, a film, a script) is run by the page's commands.
  private def game_examples(text)
    GuidePages.fences(text).filter_map do |fence|
      next unless fence.language == "ruby" && !fence.partial?
      next if fence.path && !fence.body.include?("VBlank.game ")

      Example.new(code: fence.body, line: fence.line, lead: nil, quoted: nil, marker: fence.marker)
    end
  end

  # The game of +example+ played for the frames its picture shows, with the buttons the fence
  # holds on each.
  private def picture_of(example, folder)
    before = constants_of_object
    path = File.join(folder, "picture_#{example.line}.rb")
    File.write(path, whole_file?(example) ? example.code : "Shown = VBlank.game(\"SHOWN\", consoles: %i[gba]) do\n#{example.code}end\n")
    marker = GuideMarker.parse(example.marker)
    presses = marker.presses
    frames = example.marker[/frames=(\d+)/, 1]&.to_i || GuideMarker::FRAMES_WHERE_NONE_IS_GIVEN
    player = game_player.input_each_frame { |frame| presses.select { |press| press.frames.cover?(frame) }.map(&:button) }
    player.run(whole_game(path).program, frames: frames)
  ensure
    forget_constants_since(before)
  end

  private def colors_on(played) = (0...160).flat_map { |y| (0...240).map { |x| played.screen.pixel(x, y) } }.uniq

  def test_there_are_pages
    assert_operator GuidePages.pages.length, :>=, 3
  end

  def test_every_game_on_every_page_builds_and_plays
    problems = GuidePages.pages.flat_map do |page|
      example_problems(File.read(page), "guides/#{File.basename(page)}")
    end

    assert_empty problems, problems.join("\n")
  end

  def test_every_picture_a_page_asks_for_shows_something
    Dir.mktmpdir do |folder|
      GuidePages.pages.each do |page|
        game_examples(File.read(page)).select { |example| example.marker.include?("picture=") }.each do |example|
          assert_operator colors_on(picture_of(example, folder)).length, :>, 1, "#{File.basename(page)}:#{example.line}"
        end
      end
    end
  end

  # The picture of the three rooms walks to the last one, as the words above it say.
  def test_the_walk_in_the_picture_of_the_cave_reaches_the_bat
    example = game_examples(GuidePages::FOLDER.join("working-on-one-part.md").read).fetch(0)

    Dir.mktmpdir { |folder| assert_equal 3, picture_of(example, folder)[:room] }
  end

  def test_every_block_is_one_a_test_reads_and_every_picture_marker_keeps_the_rules
    problems = GuidePages.pages.flat_map do |page|
      GuidePages.fences(File.read(page)).filter_map do |fence|
        problem = if !%w[ruby sh text].include?(fence.language)
                    "#{fence.language.inspect} is not ruby, sh or text"
                  elsif fence.language == "ruby"
                    GuideMarker.parse(fence.marker).problem
                  elsif !fence.marker.empty?
                    "only a ruby block takes a picture"
                  end
        "guides/#{File.basename(page)}:#{fence.line} #{problem}" if problem
      end
    end

    assert_empty problems, problems.join("\n")
  end

  def test_every_link_from_a_page_to_a_page_leads_to_one
    broken = GuidePages.pages.flat_map do |page|
      File.read(page).scan(/\]\(([^)\s:]+\.md)\)/).flatten.reject { |name| GuidePages::FOLDER.join(name).file? }
                     .map { |name| "#{File.basename(page)} links to #{name}" }
    end

    assert_empty broken
  end
end
