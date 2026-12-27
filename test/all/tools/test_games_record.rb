# frozen_string_literal: true

require "test_helper"

require VBlank.root.join("tools/games_record").to_s

# What `rake games:check` says of a build against its record (tools/games_record.rb): a count may
# not grow at all, and a cost that moves with the machine may grow only to its ceiling. Building
# the games takes minutes, so the check of the games themselves is the rake task.
class TestGamesRecord < Minitest::Test
  runs_on_the_main_ractor! # the probe is started with Bundler's settings taken out of ENV

  TINY = <<~RUBY
    VBlank.game("TINY", consoles: %i[gba]) do
      screen :bitmap
      x = 0
      game_loop { x += 1 }
    end
  RUBY

  # A game the compiler reads more than once: it finds only at the end of the first reading that a
  # place holds nil.
  READ_TWICE = TINY.sub("x = 0\n", "x = 0\n  held = nil\n").sub("x += 1", "x += held || 1; held = 2")

  RECORDED = VBlank::Testing::InRactors.shareable(
    "gba" => { "code" => 1000, "data" => 500, "readings" => 3, "bodies" => 400, "allocations" => 100_000,
               "instructions" => 1_000_000, "peak_bytes" => 10_000, "seconds" => 10.0 },
  )

  def test_a_build_as_recorded_has_nothing_grown_or_fallen
    assert_empty grown(RECORDED)
    assert_empty fallen(RECORDED)
  end

  def test_a_count_that_grew_by_one_has_grown
    %w[code data readings bodies].each do |measure|
      assert_equal [measure], grown(with(measure, RECORDED.dig("gba", measure) + 1)), measure
    end
  end

  def test_a_cost_that_moves_with_the_machine_may_grow_up_to_its_ceiling
    assert_empty grown(with("allocations", 101_000))
    assert_equal ["allocations"], grown(with("allocations", 101_100))
    assert_empty grown(with("instructions", 1_100_000))
    assert_equal ["instructions"], grown(with("instructions", 1_200_000))
    assert_empty grown(with("peak_bytes", 12_500))
    assert_equal ["peak_bytes"], grown(with("peak_bytes", 12_600))
    assert_empty grown(with("seconds", 20.0))
    assert_equal ["seconds"], grown(with("seconds", 20.5))
  end

  def test_a_count_that_fell_is_told_so_that_it_is_recorded
    assert_equal ["bodies"], fallen(with("bodies", 399))
    assert_equal ["instructions"], fallen(with("instructions", 900_000))
    assert_empty fallen(with("instructions", 990_000))
    assert_empty fallen(with("seconds", 1.0)), "a quicker machine is no news"
  end

  # A machine with no count of instructions compares the rest.
  def test_a_measure_the_machine_cannot_take_is_left_out
    now = { "gba" => RECORDED.fetch("gba").except("instructions") }

    assert_empty grown(now)
  end

  def test_the_digest_of_a_game_takes_its_code_and_not_its_tests
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "test"))
      File.write(File.join(dir, "game.rb"), "1")
      File.write(File.join(dir, "test", "test_game.rb"), "1")
      first = GamesRecord.digest(dir)
      File.write(File.join(dir, "test", "test_game.rb"), "2")

      assert_equal first, GamesRecord.digest(dir)
      File.write(File.join(dir, "game.rb"), "2")
      refute_equal first, GamesRecord.digest(dir)
    end
  end

  def test_what_a_mac_says_a_process_cost_is_read
    said = "        1.00 real\n           123456  maximum resident set size\n           98765  instructions retired\n"

    assert_equal({ "instructions" => 98_765, "peak_bytes" => 123_456 }, GamesRecord.timed(said))
    assert_equal({ "peak_bytes" => 2048 }, GamesRecord.timed("\tMaximum resident set size (kbytes): 2\n"))
  end

  # Each console says what its build holds in its own way: the Advance by where its data starts,
  # the Super Nintendo by name, the PlayStation as a record.
  def test_the_probe_reads_what_each_shape_of_build_holds
    Dir.mktmpdir do |dir|
      game = File.join(dir, "game.rb")
      File.write(game, <<~RUBY)
        VBlank.game("PROBE", consoles: %i[gba snes ps1]) do
          screen :bitmap
          x = 0
          game_loop { x += 1 }
        end
      RUBY

      %w[gba snes ps1].each do |console|
        report = GamesRecord.probe(game, console)

        assert_operator report.fetch("code"), :>, 0, console
        assert_operator report.fetch("data"), :>=, 0, console
        assert_operator report.fetch("readings"), :>, 0, console
        assert_operator report.fetch("bodies"), :>, 0, console
      end
    end
  end

  # An Advance cartridge is padded to a size of its own, which is no data of the game's: code that
  # got smaller must not count as more data.
  def test_the_advances_data_is_the_games_data_whatever_its_code_takes
    Dir.mktmpdir do |dir|
      small, large = ["", "x += 1; x += 3 if x > 5; x *= x; x -= 7 if x > 90"].map.with_index do |lines, i|
        file = File.join(dir, "game#{i}.rb")
        File.write(file, <<~RUBY)
          VBlank.game("DATA", consoles: %i[gba]) do
            screen :bitmap
            steps = table(:steps, [1, 2, 3, 4])
            x = 0
            game_loop { x += steps[x % 4]; #{lines} }
          end
        RUBY
        GamesRecord.probe(file, "gba")
      end

      assert_operator large.fetch("code"), :>, small.fetch("code")
      assert_equal small.fetch("data"), large.fetch("data")
    end
  end

  def test_a_game_as_recorded_passes_and_the_check_says_the_advance_was_not_played
    with_games("tiny" => TINY) do |games, record|
      take_record(games, record)
      passed, told = checked(games, record)

      assert passed, told
      assert_match(/tiny: the Game Boy Advance cartridge was built and measured, but not played/, told)
      assert_match(/tiny: as recorded/, told)
    end
  end

  def test_a_game_the_record_holds_and_games_does_not_fails_the_check
    with_games("tiny" => TINY, "gone" => TINY) do |games, record|
      take_record(games, record)
      FileUtils.rm_rf(File.join(games, "gone"))
      passed, told = checked(games, record)

      refute passed, told
      assert_match(/gone is in the record and not in games\//, told)
      assert_match(/rake games:record/, told)
    end
  end

  def test_a_game_or_a_console_the_record_lacks_fails_the_check
    with_games("tiny" => TINY) do |games, record|
      take_record(games, record)
      write_game(games, "added", TINY)
      write_game(games, "tiny", TINY.sub("%i[gba]", "%i[gba snes]"))
      File.write(record, File.read(record).sub(GamesRecord.digest(File.join(games, "added")), "x"))
      File.write(record, JSON.generate(JSON.parse(File.read(record)).tap { |held| held["tiny"]["game"] = GamesRecord.digest(File.join(games, "tiny")) }))
      passed, told = checked(games, record)

      refute passed, told
      assert_match(/added has no record\. Run rake games:record/, told)
      assert_match(/tiny: the record has no build for snes/, told)
    end
  end

  def test_games_holding_no_game_fails_the_check
    with_games({}) do |games, record|
      File.write(record, "{}")
      passed, told = checked(games, record)

      refute passed, told
      assert_match(/holds no game/, told)
    end
  end

  def test_a_build_that_stops_is_told_in_its_own_words_and_the_rest_go_on
    with_games("broken" => TINY, "tiny" => TINY) do |games, record|
      take_record(games, record)
      write_game(games, "broken", TINY.sub("x += 1", "x += 1 if pressed(:nose)"))
      played = []
      passed, told = checked(games, record, played: played)

      refute passed, told
      assert_match(/broken: the build for gba stopped/, told)
      assert_match(/nose/, told)
      assert_match(/tiny: as recorded/, told)
      assert_equal %w[broken tiny], played
    end
  end

  def test_a_record_is_not_taken_where_a_build_stops
    with_games("broken" => TINY.sub("x += 1", "x += 1 if pressed(:nose)")) do |games, record|
      taken, told = capture_answer { GamesRecord.record(games_dir: games, record_file: record) }

      refute taken, told
      assert_match(/nose/, told)
      refute_path_exists record
    end
  end

  def test_a_record_taken_again_says_what_grew
    with_games("tiny" => TINY) do |games, record|
      take_record(games, record)
      write_game(games, "tiny", TINY.sub("x += 1", "x += 1; x += 3 if x > 5"))
      _taken, told = capture_answer { GamesRecord.record(games_dir: games, record_file: record) }

      assert_match(/tiny: more than the record before/, told)
      assert_match(/bodies/, told)
    end
  end

  # A build that found what an earlier one kept would read the game once.
  def test_each_build_the_probe_measures_starts_from_nothing
    Dir.mktmpdir do |dir|
      file = File.join(dir, "game.rb")
      File.write(file, READ_TWICE)
      first, second = Array.new(2) { GamesRecord.probe(file, "gba").fetch("readings") }

      assert_operator first, :>, 1
      assert_equal first, second
    end
  end

  private def with_games(sources)
    Dir.mktmpdir do |dir|
      games = File.join(dir, "games")
      FileUtils.mkdir_p(games)
      sources.each { |name, source| write_game(games, name, source) }
      yield games, File.join(dir, "record.json")
    end
  end

  private def write_game(games, name, source)
    FileUtils.mkdir_p(File.join(games, name))
    File.write(File.join(games, name, "#{name}.rb"), source)
  end

  private def take_record(games, record)
    taken, told = capture_answer { GamesRecord.record(games_dir: games, record_file: record) }

    assert taken, told
  end

  # The check's answer and what it printed, each game's tests taken to pass.
  private def checked(games, record, played: [])
    capture_answer do
      GamesRecord.check(games_dir: games, record_file: record) { |dir| played << File.basename(dir) }
    end
  end

  private def capture_answer
    answer = nil
    told, = capture_io { answer = yield }
    [answer, told]
  end

  private def with(measure, number) = { "gba" => RECORDED.fetch("gba").merge(measure => number) }

  private def grown(now) = GamesRecord.changes(RECORDED, now).select(&:grown?).map(&:measure)

  private def fallen(now) = GamesRecord.changes(RECORDED, now).select(&:fell?).map(&:measure)
end
