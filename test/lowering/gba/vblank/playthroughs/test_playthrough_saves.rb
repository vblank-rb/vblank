# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"
require "pathname"
require "zlib"
ShareableConstants.require_file(VBlank.root.join("examples/hero").to_s)

# A playthrough and the cartridge's save memory: it can start holding a save, and it hands
# back the save memory as it left it — to write to a file, or to start the next playthrough
# from.
#
# The game is the hero example, which keeps three walks in three files. START saves the walk
# into the file that was picked, and the file screen shows how many steps each file holds
# without loading it — the first slot of the game's list `shown` is the first file's.
class TestPlaythroughSaves < Minitest::Test
  private def hero = Hero.build_rom(out: StringIO.new, err: StringIO.new, profile: false)

  # FILE 1, new game, right held for +steps+ frames — a step a frame — and START to save.
  # The wait at the end is for the save to be written, which the game does a piece at a
  # time as it goes round its loop.
  private def walk_and_save(steps)
    VBlank.playthrough "hero: walk #{steps} steps and save" do
      wait frames: 10
      press :a
      wait frames: 4
      press :a
      wait frames: 4
      hold :right, frames: steps
      moment :walked
      press :start
      wait frames: 30
    end
  end

  # The file screen with nothing pressed, for long enough to have read its files.
  private def file_screen = VBlank.playthrough("hero: the file screen") { wait frames: 20 }

  # How the first file's steps are read from a running cartridge: the first slot of the list `shown`, where the build
  # put it.
  private def first_file_steps(rom)
    place = rom.built.lists.fetch(:shown)
    lambda do |game|
      case place.bytes
      when 1 then game.mem8(place.base)
      when 2 then game.mem16(place.base)
      else game.mem32(place.base)
      end
    end
  end

  private def steps_in_first_file(rom, played) = first_file_steps(rom).call(played.game)

  # A playthrough that saves hands back save memory, and the next one started from it is in
  # that save: the file screen shows the walk the first one saved.
  def test_a_save_handed_back_starts_the_next_playthrough_in_it
    cartridge = hero
    walked = walk_and_save(20).play(cartridge)

    assert_equal 20, walked.game.var(:steps), "twenty frames of RIGHT are twenty steps"
    assert_equal 0, steps_in_first_file(cartridge, file_screen.play(cartridge)), "from power-on, the first file is empty"
    assert_equal 20, steps_in_first_file(cartridge, file_screen.play(cartridge, save: walked.save)), "from the save, it holds the walk"
  end

  # The save can be written to a file, and a playthrough started from the file: by its path,
  # as text or as a Pathname.
  def test_a_save_file_on_disk_starts_a_playthrough_in_that_save
    cartridge = hero
    Dir.mktmpdir("saves") do |folder|
      path = walk_and_save(20).play(cartridge).save.write_sav(File.join(folder, "walk.sav"))

      assert_equal File.join(folder, "walk.sav"), path
      assert_equal 20, steps_in_first_file(cartridge, file_screen.play(cartridge, save: path))
      assert_equal 20, steps_in_first_file(cartridge, file_screen.play(cartridge, save: Pathname(path)))
    end
  end

  # The save a playthrough starts from is left as it was. The game goes on to save over it —
  # here it continues the walk of twenty, walks eight more and saves — and that is in the
  # save handed back, while the one handed in still holds twenty and can start another.
  def test_the_save_a_playthrough_starts_from_is_left_as_it_was
    cartridge = hero
    first = walk_and_save(20).play(cartridge).save
    second = walk_and_save(8).play(cartridge, save: first).save

    assert_equal 28, steps_in_first_file(cartridge, file_screen.play(cartridge, save: second)), "continued, and saved again"
    assert_equal 20, steps_in_first_file(cartridge, file_screen.play(cartridge, save: first)), "the save it started from is untouched"
  end

  # Two playthroughs of one cartridge at the same moment each get their own save back. Each
  # console keeps its save memory somewhere of its own, so these two, both running and both
  # saving, do not write into each other's.
  #
  # They are made to overlap: each stops when it has walked, before it saves, until the other
  # has walked too. Sharing one save memory, the second to save would write over the first
  # and both would hand back the same walk.
  def test_two_playthroughs_at_once_each_get_their_own_save_back
    cartridge = hero
    walked = Queue.new
    both_walked = Queue.new
    playing = [12, 20].map do |steps|
      Thread.new do
        walk_and_save(steps).play(cartridge) do |_moment, _game|
          walked << steps
          both_walked.pop
        end.save
      end
    end
    2.times { walked.pop }
    2.times { both_walked << :go }

    assert_equal([12, 20], playing.map(&:value).map { |save| steps_in_first_file(cartridge, file_screen.play(cartridge, save: save)) })
  end

  # No save file is left beside the cartridge, which is where an emulator left to itself
  # writes one — and the next playing would then start in the last one's save. The cartridge
  # a console plays is a file the framework writes among the machine's temporary files, so
  # beside it is there: a playthrough that saves leaves no new save file among them.
  def test_a_playthrough_that_saves_leaves_no_save_file_beside_the_cartridge
    beside_a_cartridge = -> { Dir.glob(File.join(Dir.tmpdir, "*.sav")) }
    before = beside_a_cartridge.call
    played = walk_and_save(12).play(hero)

    refute_nil played.save, "the game did save"
    assert_empty beside_a_cartridge.call - before
  end

  # A cartridge with no save memory has none to hand back.
  def test_a_cartridge_with_no_save_memory_hands_back_no_save
    counting = VBlank.build("COUNTING", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      ticks = 0
      game_loop { ticks += 1 }
    end

    assert_nil file_screen.play(counting).save
  end

  # --- a cartridge with a clock ---

  SATURDAY = { year: 2031, month: 5, day: 17, hour: 8, minute: 9, second: 10 }.freeze

  # A Color game that sets its clock to SATURDAY on pass +set_on_pass+, and keeps what it reads of
  # the clock every pass; a pass that never comes is the same game reading the time set before.
  # A playthrough gives the Color's cartridge the clock its chip has, which goes on counting from
  # the computer's own.
  private def clock_game(set_on_pass:)
    VBlank.build("PTCLOCK", console: :gbc, out: StringIO.new, err: StringIO.new, profile: false) do
      screen :tiled
      image(:wall, "#" => :red) { SOLID_TILE }
      tiles :frame, "#" => :wall
      background :box, tiles: :frame, map: ["##"]
      now = clock
      # `var`: the names are made while the game is built.
      kept = %i[year month day hour minute second is_set].to_h { |name| [name, var(name, -1)] }
      passes = 0
      game_loop do
        now.set_to(**SATURDAY) if passes == set_on_pass
        kept[:year] = now.year
        kept[:month] = now.month
        kept[:day] = now.day
        kept[:hour] = now.hour
        kept[:minute] = now.minute
        kept[:second] = now.second
        kept[:is_set] = 0
        kept[:is_set] = 1 if now.set?
        passes += 1
      end
    end
  end

  private def clock_read(played) = %i[year month day hour is_set].map { |name| played.game.var(name) }

  # The seconds the clock has counted since the hour set.
  private def seconds_past_the_hour(played) = (played.game.var(:minute) * 60) + played.game.var(:second)

  # The clock set in one playthrough goes on in the next, started from its save: the cartridge
  # carries its clock chip from one power-on to the next as it carries its save memory, and the
  # emulator keeps what the chip counted beside the save memory in its file. The chip counts the
  # computer's own seconds, so the first playthrough plays until it has counted two, and the
  # next reads at least as late: started with a fresh chip, it would read the moment the time
  # was set again. The same from the emulator's own file, by its path.
  def test_a_clock_set_in_one_playthrough_goes_on_in_the_next_from_its_save
    counted = SATURDAY[:second] + 2
    set_and_wait = VBlank.playthrough("set the clock, and wait two seconds") do
      wait frames: 10
      wait_until("the clock has counted two seconds", within: 60_000) { |game| game.var(:second) >= counted }
    end
    read = VBlank.playthrough("read the clock") { wait frames: 10 }
    set = set_and_wait.play(clock_game(set_on_pass: 2))
    reader = clock_game(set_on_pass: -1)
    expected = [*SATURDAY.values_at(:year, :month, :day, :hour), 1]

    assert_equal expected, clock_read(set), "the first playthrough sets the clock"
    from_save = read.play(reader, save: set.save)
    assert_equal expected, clock_read(from_save), "the next one, from its save, reads it set"
    assert_operator seconds_past_the_hour(from_save), :>=, seconds_past_the_hour(set), "and counted on from where it was"
    Dir.mktmpdir("saves") do |folder|
      path = File.join(folder, "clock.sav")
      File.binwrite(path, set.game.save_bytes)

      assert_operator seconds_past_the_hour(read.play(reader, save: path)), :>=, seconds_past_the_hour(set),
                      "and from the emulator's file of it"
    end
  end

  # --- what a tape says about where it started ---

  # A tape says whether it was recorded from power-on or from a save, and which save, for a
  # person to tell which tape belongs with which: a checksum of the save's bytes, as it says
  # one of the cartridge's. It keeps saying it through a file. The save itself is not in the
  # tape: a tape is the presses, and played on another cartridge it wants that one's own.
  def test_a_tape_says_whether_it_started_from_a_save_and_which
    cartridge = hero
    from_power_on = walk_and_save(20).play(cartridge)
    from_a_save = walk_and_save(8).play(cartridge, save: from_power_on.save).tape
    read_back = VBlank::Playthroughs::Tape.parse(from_a_save.to_s)

    assert_match(/^starts from: power-on$/, from_power_on.tape.to_s)
    assert_includes from_a_save.to_s.lines.map(&:chomp), format("starts from: a save 0x%08X", Zlib.crc32(from_power_on.save.to_sav))
    assert_equal from_a_save, read_back
  end

  # A tape recorded from a save is played from one. Played from power-on it would be the same
  # presses on a different game, which is never what was meant — so it is refused, before
  # anything is played, with how to hand the save over.
  def test_a_tape_recorded_from_a_save_is_refused_without_one
    cartridge = hero
    saved = walk_and_save(20).play(cartridge).save
    tape = walk_and_save(8).play(cartridge, save: saved).tape
    err = assert_raises(ArgumentError) { tape.play(nil) }

    assert_match(/from a save/, err.message)
    assert_match(/save:/, err.message)
    assert_equal 28, tape.play(cartridge, save: saved).game.var(:steps), "and with the save, it is the same walk"
  end

  # A tape recorded from a save is compared from a save too: with none given the two would
  # start from power-on, where the same presses play a different game. Given the save, the
  # cartridge compared with itself has no drift.
  def test_a_tape_recorded_from_a_save_is_compared_from_the_save
    cartridge = hero
    saved = walk_and_save(20).play(cartridge).save
    tape = walk_and_save(8).play(cartridge, save: saved).tape
    err = assert_raises(ArgumentError) { tape.compare(nil, nil) }

    assert_match(/from a save/, err.message)
    assert_match(/save:/, err.message)
    refute_predicate tape.compare(cartridge, cartridge, save: saved), :drift?
  end

  # --- two cartridges, one save ---

  # Two cartridges started from one save both begin in it. Each is asked what its file
  # screen shows of the first file, and that is compared with the twenty steps the save
  # holds: read from the first cartridge and then from the second, so it is each of the two
  # that is known to be in the save. From power-on the file is empty on both.
  def test_two_cartridges_started_from_one_save_both_begin_in_it
    cartridge = hero
    saved = walk_and_save(20).play(cartridge).save
    file_read = VBlank.playthrough "hero: the file screen" do
      wait frames: 20
      moment :read
    end
    twenty = ->(_game) { 20 }
    the_first_shows_twenty = { shown: [first_file_steps(cartridge), twenty] }
    the_second_shows_twenty = { shown: [twenty, first_file_steps(cartridge)] }

    [the_first_shows_twenty, the_second_shows_twenty].each do |readings|
      from_power_on = file_read.compare(cartridge, cartridge, same: :script, readings: readings, comparing: [:readings])
      from_the_save = file_read.compare(cartridge, cartridge, same: :script, readings: readings, comparing: [:readings], save: saved)

      assert_equal [0, 20], from_power_on.drift.readings.fetch(:shown).sort
      refute_predicate from_the_save, :drift?
    end
  end

  # The same on the same tape, where the two are compared on every frame: the frames up to
  # the moment the files are read are left out, and on the frames after it each cartridge
  # in turn is known to show the walk the save holds. The save here is a file, by its path.
  def test_two_cartridges_on_one_tape_both_begin_in_a_save_file
    cartridge = hero
    file_read = VBlank.playthrough "hero: the file screen" do
      wait frames: 20
      moment :read
      wait frames: 5
    end
    twenty = ->(_game) { 20 }

    Dir.mktmpdir("saves") do |folder|
      path = walk_and_save(20).play(cartridge).save.write_sav(File.join(folder, "walk.sav"))
      [{ shown: [first_file_steps(cartridge), twenty] }, { shown: [twenty, first_file_steps(cartridge)] }].each do |readings|
        settings = { readings: readings, comparing: [:readings], ignoring_frames: [(..:read)] }

        assert_predicate file_read.compare(cartridge, cartridge, **settings), :drift?
        refute_predicate file_read.compare(cartridge, cartridge, save: path, **settings), :drift?
      end
    end
  end

  # A save and a lead-in can be given together: the console is switched on holding the save,
  # the lead-in is played, and what is compared starts there. The lead-in here waits for
  # the file screen to have read its files, so the first frame compared already shows them.
  def test_a_save_and_a_lead_in_are_given_together
    cartridge = hero
    saved = walk_and_save(20).play(cartridge).save
    steps = first_file_steps(cartridge)
    until_the_files_are_read = VBlank.playthrough "hero: until the files are read" do
      wait_until("the first file is read") { |game| steps.call(game) == 20 }
    end
    one_frame = VBlank.playthrough "one frame" do
      wait frames: 1
      moment :first
    end

    result = one_frame.compare(cartridge, cartridge, same: :script, save: saved, lead_ins: [until_the_files_are_read] * 2,
                                                     readings: { shown: [first_file_steps(cartridge), ->(_game) { 0 }] }, comparing: [:readings])
    played = one_frame.play(cartridge, save: saved, lead_in: until_the_files_are_read)

    side_by_side = one_frame.compare(cartridge, cartridge, save: saved, lead_ins: [until_the_files_are_read] * 2,
                                                           readings: { shown: [first_file_steps(cartridge), ->(_game) { 0 }] }, comparing: [:readings])

    assert_equal({ shown: [20, 0] }, result.drift.readings, "the save was read by the end of the lead-in, on frame 1")
    assert_equal [1, { shown: [20, 0] }], [side_by_side.drift.frame, side_by_side.drift.readings], "and on the same tape too"
    assert_match(/\Astarts from: a save 0x\h{8} after a lead-in\z/, played.tape.to_s.lines[2].chomp)
  end

  # A save for each cartridge: a port and its original keep the same moment in saves that share
  # no bytes, so each starts from its own. One save holds a walk of twenty steps and the other
  # of eight, and each cartridge's file screen shows the walk its own save holds, whichever way
  # round the two are given; nil starts that one from power-on.
  def test_each_cartridge_starts_from_its_own_save
    cartridge = hero
    twenty = walk_and_save(20).play(cartridge).save
    eight = walk_and_save(8).play(cartridge).save
    file_read = VBlank.playthrough "hero: the file screen" do
      wait frames: 20
      moment :read
    end
    settings = { same: :script, readings: { shown: first_file_steps(cartridge) }, comparing: [:readings] }

    assert_equal [20, 8], file_read.compare(cartridge, cartridge, saves: [twenty, eight], **settings).drift.readings.fetch(:shown)
    assert_equal [8, 20], file_read.compare(cartridge, cartridge, saves: [eight, twenty], **settings).drift.readings.fetch(:shown)
    assert_equal [0, 8], file_read.compare(cartridge, cartridge, saves: [nil, eight], **settings).drift.readings.fetch(:shown)
  end

  # On the same tape, with a save file on disk for one side and a save handed back for the other.
  def test_each_cartridge_on_one_tape_starts_from_its_own_save
    cartridge = hero
    file_read = VBlank.playthrough "hero: the file screen" do
      wait frames: 20
      moment :read
      wait frames: 5
    end

    Dir.mktmpdir("saves") do |folder|
      path = walk_and_save(20).play(cartridge).save.write_sav(File.join(folder, "walk.sav"))
      eight = walk_and_save(8).play(cartridge).save
      settings = { readings: { shown: first_file_steps(cartridge) }, comparing: [:readings], ignoring_frames: [(..:read)] }

      assert_equal [20, 8], file_read.compare(cartridge, cartridge, saves: [path, eight], **settings).drift.readings.fetch(:shown)
    end
  end

  # One save for both and a save for each cannot both be meant, and a save for each is two.
  def test_saves_given_wrongly_are_refused
    both = assert_raises(ArgumentError) { file_screen.compare(nil, nil, save: "a.sav", saves: ["a.sav", "b.sav"]) }
    one = assert_raises(ArgumentError) { file_screen.compare(nil, nil, saves: ["a.sav"]) }
    neither = assert_raises(ArgumentError) { file_screen.compare(nil, nil, saves: [42, nil]) }

    assert_match(/`save:` or `saves:`/, both.message)
    assert_match(/list of two/, one.message)
    assert_match(/first cartridge/, neither.message)
  end

  # A save that does not fit its cartridge is refused, naming which of the two it was for.
  def test_a_save_for_one_cartridge_that_does_not_fit_names_that_cartridge
    Dir.mktmpdir("saves") do |folder|
      cartridge = hero
      tape = walk_and_save(4).play(cartridge).tape.write(File.join(folder, "walk.tape"))
      err = assert_raises(ArgumentError) { file_screen.compare(cartridge, cartridge, saves: [nil, tape]) }

      assert_match(/second cartridge/, err.message)
    end
  end

  # A save that is not one is refused before anything is played, as it is for one cartridge.
  def test_a_save_for_both_that_is_not_one_is_refused
    err = assert_raises(ArgumentError) { file_screen.compare(nil, nil, save: 42) }

    assert_match(/save:/, err.message)
  end

  # --- a save that cannot be one, each refused before anything is played ---

  # A save file is as big as the chip it is the memory of, and this cartridge's is known. A
  # file of any other size is something else given in its place — a tape, here — and is
  # refused with how big it is and how big this cartridge's save memory is.
  def test_a_file_that_is_not_the_size_of_the_cartridges_save_memory_is_refused
    Dir.mktmpdir("saves") do |folder|
      cartridge = hero
      path = walk_and_save(4).play(cartridge).tape.write(File.join(folder, "walk.tape"))
      err = assert_raises(ArgumentError) { file_screen.play(cartridge, save: path) }

      assert_match(/walk\.tape/, err.message)
      assert_match(/#{File.size(path)} bytes/, err.message)
      assert_match(/32K/, err.message)
    end
  end

  # The bytes of a save are not the path of one. Handed over by mistake they are named for
  # what they are, and not printed.
  def test_the_bytes_of_a_save_given_as_its_path_are_refused
    bytes = walk_and_save(4).play(hero).save.to_sav
    err = assert_raises(ArgumentError) { file_screen.play(nil, save: bytes) }

    assert_match(/#{bytes.bytesize} bytes/, err.message)
    assert_match(/from_sav/, err.message)
    assert_operator err.message.length, :<, 400
  end

  # A save from a cartridge with another size of save memory is refused, with both sizes,
  # before the console is switched on — and in the words of somebody who handed over a save,
  # not of somebody who made one by hand.
  def test_a_save_of_another_size_than_the_cartridges_is_refused
    too_big = VBlank::IR::SaveImage.new(kilobytes: 64)
    Dir.mktmpdir("saves") do |folder|
      [too_big, too_big.write_sav(File.join(folder, "other.sav"))].each do |wrong|
        err = assert_raises(ArgumentError) { file_screen.play(hero, save: wrong, pictures_in: File.join(folder, "pictures")) }

        assert_match(/64K/, err.message)
        assert_match(/32K/, err.message)
        refute_match(/SaveImage/, err.message)
      end
      refute File.exist?(File.join(folder, "pictures")), "refused before the folder for pictures was made"
    end
  end

  def test_a_save_file_that_is_not_there_is_refused
    err = assert_raises(ArgumentError) { file_screen.play(nil, save: "no/such/walk.sav") }

    assert_match(%r{no/such/walk\.sav}, err.message)
    assert_match(/no save file/, err.message)
  end

  def test_a_save_that_is_neither_a_save_nor_a_path_is_refused
    [42, :walk, true].each do |wrong|
      err = assert_raises(ArgumentError) { file_screen.play(nil, save: wrong) }

      assert_match(/save:/, err.message)
      assert_match(/path of a save file/, err.message)
    end
  end
end
