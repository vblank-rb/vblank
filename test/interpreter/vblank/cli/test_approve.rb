# frozen_string_literal: true

require "test_helper"
require "vblank/cli"
require "vblank/cli/approve"
require "stringio"
require "tmpdir"
require "zlib"
require "fileutils"

# `vblank approve`: a person sees each new or changed picture and says yes or no. Each test is a
# project folder of its own with pictures put into it as a test run leaves them.
class TestApprove < Minitest::Test
  RED = 0x001F
  GREEN = 0x03E0
  BLUE = 0x7C00

  # A terminal that answers the questions in turn. +before_answer+ is called with the number of
  # the question, from 1, so a test can change a file while the question is open.
  class Terminal < StringIO
    def initialize(answers, before_answer: nil)
      super(answers.map { |answer| "#{answer}\n" }.join)
      @before_answer = before_answer
      @asked = 0
    end

    def tty? = true

    def gets(...)
      @asked += 1
      @before_answer&.call(@asked)
      super
    end
  end

  class Screen < StringIO
    def tty? = true
  end

  def setup
    @root = Dir.mktmpdir
    @shown = []
    write_file("game.rb", "# a game\n", age: 600)
    write_file("test/test_game.rb", "assert_looks_like :title\nassert_looks_like :board\nassert_looks_like :end\n", age: 600)
  end

  def teardown = FileUtils.rm_rf(@root)

  private def write_file(path, text, age: 0)
    file = File.join(@root, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.binwrite(file, text)
    File.utime(Time.now - age, Time.now - age, file) if age.positive?
    file
  end

  private def png(color, width: 4, height: 2)
    VBlank::Graphics::PNG.encode(width: width, height: height, pixels: Array.new(width * height, color))
  end

  private def waiting(name, color, test: "GameTest#test_#{name}", after: "press a", console: "gba")
    VBlank::Testing::WaitingPicture.write("#{@root}/build/test/#{test.tr('#', '-')}", console: console, name: name,
                                                                                      bytes: png(color),
                                                                                      note: "#{test}\nafter: #{after}\n")
  end

  private def store = VBlank::Testing::ApprovedPictures.new("#{@root}/test/pictures")
  private def approve_by_hand(name, color) = store.approve("gba", name, png(color), date: "2026-01-01")
  private def waiting_files = Dir.glob("build/test/**/*.new.png", base: @root)

  private def run_approve(*answers, env: {}, input: nil, out: nil, before_answer: nil)
    input ||= Terminal.new(answers, before_answer: before_answer)
    out ||= Screen.new
    VBlank::CLI::Approve.new(root: @root, input: input, out: out, env: env,
                             viewer: ->(path) { @shown << File.binread(File.join(@root, path)) }).run
    out.string
  end

  private def kept(name) = store.look_up("gba", name)

  # --- yes and no ---

  def test_yes_approves_the_picture_that_was_shown
    waiting(:title, RED, after: "press start, wait until the title is up")

    said = run_approve("y")

    assert_equal :approved, kept(:title).state
    assert_equal png(RED), kept(:title).bytes
    assert_empty waiting_files
    assert_equal 1, @shown.size
    assert_includes said, "title (gba), new"
    assert_includes said, "GameTest#test_title"
    assert_includes said, "after: press start, wait until the title is up"
    assert_match(/Taken +\d{4}-\d{2}-\d{2} \d\d:\d\d/, said)
  end

  def test_no_approves_nothing
    waiting(:title, RED)

    said = run_approve("n")

    assert_equal :none, kept(:title).state
    refute File.exist?("#{@root}/test/pictures/approved.txt")
    assert_equal 1, waiting_files.size, "it waits still"
    assert_includes said, "Approved 0, not approved 1."
  end

  def test_one_of_three_can_be_approved
    waiting(:board, RED)
    waiting(:end, GREEN)
    waiting(:title, BLUE)

    said = run_approve("n", "y", "n")

    assert_equal %i[none approved none], [kept(:board).state, kept(:end).state, kept(:title).state]
    assert_includes said, "Approved 1, not approved 2."
  end

  def test_an_answer_that_is_neither_is_asked_again
    waiting(:title, RED)

    run_approve("", "maybe", "yes")

    assert_equal :approved, kept(:title).state
  end

  def test_the_end_of_the_answers_stops_and_approves_no_more
    waiting(:board, RED)
    waiting(:title, BLUE)

    said = run_approve("y")

    assert_equal :approved, kept(:board).state
    assert_equal :none, kept(:title).state
    assert_includes said, "Stopped."
  end

  # --- a changed picture ---

  def test_a_changed_picture_is_shown_as_approved_new_and_difference
    approve_by_hand(:title, RED)
    waiting(:title, GREEN)

    said = run_approve("y")

    assert_includes said, "title (gba), changed: 8 of 8 pixels differ"
    shown = VBlank::Graphics::PNG.decode(@shown.fetch(0))
    assert_operator shown.width, :>, 3 * 4, "three pictures side by side"
    assert_equal png(GREEN), kept(:title).bytes
  end

  def test_a_waiting_picture_that_is_the_approved_one_is_not_asked_about
    approve_by_hand(:title, RED)
    waiting(:title, RED)

    said = run_approve

    assert_empty @shown
    assert_empty waiting_files
    assert_includes said, "No picture waits."
  end

  def test_an_approved_file_that_no_person_approved_is_not_shown_as_the_old_one
    write_file("test/pictures/gba/title.png", png(RED))
    waiting(:title, RED)

    said = run_approve("y")

    assert_includes said, "title (gba), new"
    assert_includes said, "no person approved"
    assert_equal :approved, kept(:title).state
  end

  # --- two tests, one name ---

  def test_two_screens_for_one_name_are_both_shown_and_one_is_chosen
    waiting(:title, RED, test: "GameTest#test_first")
    File.utime(Time.now - 60, Time.now - 60, waiting(:title, GREEN, test: "GameTest#test_second"))

    said = run_approve("2")

    assert_equal 2, @shown.size, "both are shown before the question"
    assert_includes said, "their screens differ"
    assert_includes said, "[1/2/n]"
    assert_operator said.index("GameTest#test_second"), :<, said.index("[1/2/n]")
    assert_equal png(GREEN), kept(:title).bytes, "the second of the two, the older one"
  end

  def test_one_screen_from_two_tests_is_asked_about_once
    waiting(:title, RED, test: "GameTest#test_first")
    waiting(:title, RED, test: "GameTest#test_second")

    said = run_approve("y")

    assert_equal 1, @shown.size
    assert_includes said, "GameTest#test_first"
    assert_includes said, "GameTest#test_second"
    assert_empty waiting_files
  end

  # --- what changes under the question ---

  def test_a_waiting_picture_that_changes_while_the_question_is_open_is_asked_again
    path = waiting(:title, RED)
    swap = ->(question) { File.binwrite(path, png(GREEN)) if question == 1 }

    said = run_approve("y", "n", before_answer: swap)

    assert_equal :none, kept(:title).state, "the yes was for a picture that is gone"
    assert_includes said, "changed while the question was open"
    assert_equal 2, @shown.size
  end

  def test_a_game_file_newer_than_the_picture_is_said
    File.utime(Time.now - 300, Time.now - 300, waiting(:title, RED))
    write_file("game.rb", "# a changed game\n")

    said = run_approve("n")

    assert_includes said, "game.rb changed after this picture was taken"
  end

  def test_no_warning_for_a_picture_newer_than_the_game
    waiting(:title, RED)

    refute_includes run_approve("n"), "changed after"
  end

  def test_a_damaged_waiting_picture_is_said_and_left
    path = waiting(:title, RED)
    File.binwrite(path, "not a picture")

    said = run_approve

    assert_includes said, "cannot be read"
    assert_equal :none, kept(:title).state
  end

  # --- pictures nothing asks for ---

  def test_approved_pictures_no_test_file_names_are_listed_and_kept
    approve_by_hand(:title, RED)
    approve_by_hand(:old_menu, RED)

    said = run_approve

    assert_includes said, "test/pictures/gba/old_menu.png"
    refute_includes said, "test/pictures/gba/title.png"
    assert File.file?("#{@root}/test/pictures/gba/old_menu.png")
  end

  # --- another console ---

  def test_a_name_approved_for_another_console_is_said
    approve_by_hand(:title, RED)
    waiting(:title, RED, console: "gbc")

    said = run_approve("y")

    assert_includes said, "title (gbc), approved for gba, not yet for gbc"
    assert_equal :approved, store.look_up("gbc", :title).state
  end

  # --- a change of size ---

  def test_a_changed_size_is_shown_as_the_approved_one_and_the_new_one
    approve_by_hand(:title, RED)
    path = waiting(:title, GREEN)
    File.binwrite(path, png(GREEN, width: 6, height: 3))

    said = run_approve("n")

    assert_includes said, "it was 4 by 2, and is 6 by 3"
    assert_includes said, "the approved one and the new one, left to right"
    refute_includes said, "difference"
    shown = VBlank::Graphics::PNG.decode(@shown.fetch(0))
    assert_operator shown.width, :>=, (4 + 6) * 2, "both pictures, twice as large"
    assert_equal 3 * 2, shown.height
  end

  # --- the tests of a name ---

  def test_the_test_that_the_approved_picture_is_from_is_said
    write_file("test/test_game.rb", "def test_first; end\ndef test_second; end\n")
    waiting(:title, RED, test: "GameTest#test_first")
    File.utime(Time.now - 60, Time.now - 60, waiting(:title, GREEN, test: "GameTest#test_second"))
    run_approve("1")
    waiting(:title, GREEN, test: "GameTest#test_second")

    said = run_approve("n")

    assert_includes said, "GameTest#test_first uses this name too"
  end

  def test_a_picture_of_a_test_that_is_gone_is_said_to_be_old
    write_file("test/test_game.rb", "def test_new_name; end\n")
    waiting(:title, RED, test: "GameTest#test_old_name")
    waiting(:title, GREEN, test: "GameTest#test_new_name")

    said = run_approve("n")

    old = said[/Test +GameTest#test_old_name.*?(?=Look)/m]
    new = said[/Test +GameTest#test_new_name.*?(?=Look)/m]
    assert_includes old, "this test is not in the project's files"
    refute_includes new, "not in the project's files"
  end

  # --- from a folder of the project ---

  def test_it_finds_the_project_from_a_folder_inside_it
    write_file("Gemfile", "")
    waiting(:title, RED)
    out = Screen.new

    VBlank::CLI::Approve.new(root: "#{@root}/test", input: Terminal.new(["y"]), out: out, env: {},
                             viewer: ->(_) {}).run

    assert_equal :approved, kept(:title).state
  end

  # --- what goes wrong ---

  def test_ctrl_c_stops_with_no_error
    waiting(:title, RED)
    interrupt = ->(_) { raise Interrupt }

    said = run_approve("y", before_answer: interrupt)

    assert_includes said, "Stopped. Nothing more was approved."
    assert_equal :none, kept(:title).state
  end

  def test_pictures_that_are_a_file_are_a_plain_error
    waiting(:title, RED)
    write_file("test/pictures", "not a folder")

    error = assert_raises(Thor::Error) { run_approve("y") }

    assert_includes error.message, "test/pictures is a file"
  end

  def test_a_list_that_cannot_be_written_is_a_plain_error_and_nothing_changes
    approve_by_hand(:title, RED)
    File.delete("#{@root}/test/pictures/approved.txt")
    FileUtils.mkdir_p("#{@root}/test/pictures/approved.txt")
    waiting(:title, GREEN)

    error = assert_raises(Thor::Error) { run_approve("y") }

    assert_includes error.message, "could not be saved"
    assert_includes error.message, "Nothing changed"
    assert_equal png(RED), File.binread("#{@root}/test/pictures/gba/title.png")
    assert_equal 1, waiting_files.size, "it waits still"
  end

  def test_a_test_file_that_is_not_utf8_is_read
    write_file("test/test_latin.rb", "# caf\xE9\n".b)
    waiting(:title, RED)

    said = run_approve("y")

    assert_includes said, "Approved 1, not approved 0."
  end

  def test_a_waiting_file_with_a_broken_length_does_not_stop_the_others
    File.binwrite(waiting(:board, RED), "\x89PNG\r\n\x1a\n\xFF\xFF\xFF\xFFIHDR".b)
    FileUtils.mkdir_p("#{@root}/build/test/x/end.gba.new.png")
    waiting(:title, BLUE)

    said = run_approve("y")

    assert_equal 2, said.scan("cannot be read").size
    assert_equal :approved, kept(:title).state
  end

  # The same pixels packed another way, as by another Ruby's zlib.
  def test_two_files_of_one_screen_packed_differently_are_approved
    waiting(:title, RED, test: "GameTest#test_first")
    path = waiting(:title, RED, test: "GameTest#test_second")
    rows = ("\0".b + ([255, 0, 0].pack("C3") * 4)) * 2
    packed = png(RED).b.sub(/.{4}IDAT.*?(?=.{4}IEND)/mn) do
      body = "IDAT".b + Zlib::Deflate.deflate(rows, Zlib::NO_COMPRESSION)
      [body.bytesize - 4].pack("N") + body + [Zlib.crc32(body)].pack("N")
    end
    refute_equal png(RED).b, packed
    File.binwrite(path, packed)

    said = run_approve("y")

    refute_includes said, "changed while the question was open"
    assert_equal :approved, kept(:title).state
    assert_empty waiting_files
  end

  def test_control_characters_in_a_step_are_shown_and_not_obeyed
    waiting(:title, RED, after: "wait until \e[2J\u009B\u202Ehidden")

    said = run_approve("n")

    refute_match(/[\e\u009B\u202E]/, said)
    assert_includes said, "wait until \\e[2J\\u009B\\u202Ehidden"
  end

  # --- who can approve ---

  def test_it_is_refused_where_nobody_is_at_a_terminal
    waiting(:title, RED)

    [{ input: StringIO.new("y\n") }, { out: StringIO.new }].each do |ends|
      error = assert_raises(Thor::Error) { run_approve("y", **ends) }

      assert_includes error.message, "terminal"
    end
    assert_equal :none, kept(:title).state
  end

  def test_it_is_refused_in_a_shell_an_ai_tool_started
    waiting(:title, RED)

    %w[CLAUDECODE AI_AGENT CURSOR_AGENT GEMINI_CLI CODEX_SANDBOX].each do |mark|
      error = assert_raises(Thor::Error) { run_approve("y", env: { mark => "1" }) }

      assert_includes error.message, "This shell is an AI tool's. Open a terminal of your own"
      refute_includes error.message, mark, "the words do not say how to get round the refusal"
    end
    assert_equal :none, kept(:title).state
  end
end
