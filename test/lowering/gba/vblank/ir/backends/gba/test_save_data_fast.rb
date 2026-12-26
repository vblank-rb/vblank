# frozen_string_literal: true

require "test_helper"
require "stringio"

# Where a record's save routines run from, said by the game: `save_data :file, fast: true`.
#
# A build that measures its game puts in the console's quick memory the routines a real run
# spent its frames in. A run with nobody at the controls never saves, so the routines that
# save are measured at nothing and left in the cartridge — and the passes of a save then run
# at the cartridge's speed, which a game that counts its frames cannot have. Nothing measured
# can see that, so the game says it.
class TestSaveDataFast < Minitest::Test
  include EmulatorSupport

  MadeNames = VBlank::Messages::MadeNames

  def setup
    require_emulator!
  end

  # A game that saves a file when A is pressed, and loads it back on B. +fast+ is what it
  # says of the record, and nil is saying nothing.
  #
  # +asks+ is what else it asks of the record, each on a button of its own: :erase, :copy
  # and :reset. +saves+ is false for a game that only ever loads. +work+ is how many steps
  # of other work it does on every pass, for a game that uses most of each frame. +words+
  # are for the cartridge (`save_memory: 64`), and +save_vars+ is how many numbers it also
  # keeps with `save_var`. +crowd+ is the bytes of a list that crowds the quick memory (#crowd_for).
  private def saving_game(fast: nil, asks: [], saves: true, work: 0, save_vars: 0, crowd: nil, **words)
    said = fast.nil? ? {} : { fast: fast }
    VBlank.game("SAVEFAST", consoles: %i[gba], **words) do
      screen :bitmap
      hearts = 3
      spin = 0
      written = 0
      best = Array.new(save_vars) { |n| save_var :"best#{n}", 0 }
      bag = list :bag, capacity: 1000, width: :byte, fast: false
      if crowd
        hoard = list :hoard, capacity: crowd, width: :byte
        hoard.push 1
      end
      files = save_data(:file, copies: 2, **said) { keep hearts, bag }
      game_loop do
        files[0].save if saves && pressed(:a)
        files[0].load if pressed(:b)
        files[1].erase if asks.include?(:erase) && pressed(:l)
        files.copy 0, to: 1 if asks.include?(:copy) && pressed(:r)
        files.reset if asks.include?(:reset) && pressed(:select)
        written += 1 if files.finished?
        best.each { |one| one += 1 if pressed(:start) }
        repeat(work) { spin += 1 } if work.positive?
        hearts += hoard ? hoard[0] : 1
      end
    end
  end

  private def routine(piece, record: :file) = MadeNames.make(:save_record, record: record, piece: piece)
  private def routines(*pieces) = pieces.map { |piece| routine(piece) }

  # The queue's own routines, which every record's writes go through.
  QUEUE = %i[tick step_running finish await_wipe pick_slot end].map { |piece| MadeNames.make(:save_jobs, piece: piece) }.freeze

  private def kept_in_quick_memory(game, profile:)
    game.build_rom(out: StringIO.new, err: StringIO.new, profile: profile).built.placement.funcs
  end

  # A measured build fills the room its busy code leaves with code its playing did not reach. A list
  # that takes that room crowds it out, so that what a game keeps is what it asks for and what its
  # playing found busy. This is the list's size: the bytes +report+ left free, and those of each
  # routine it kept that is to go: all but the game loop's, the interrupt's and +stays+.
  private def crowd_for(report, stays: [])
    report.free_bytes + (report.funcs - %i[__frame __interrupt] - stays).sum { |name| report.sizes.fetch(name) }
  end

  private def placement(game) = game.build_rom(out: StringIO.new, err: StringIO.new, profile: true).built.placement

  # What a game of #saving_game keeps with no room to fill.
  private def kept_in_a_crowded_game(stays: [], **words)
    crowd = crowd_for(placement(saving_game(**words)), stays: stays)
    kept_in_quick_memory(saving_game(**words, crowd: crowd), profile: true)
  end

  # The premise: measured, saying nothing and with no room to spare, the routines that save stay in
  # the cartridge.
  def test_a_measured_build_with_no_room_leaves_the_routines_that_save_in_the_cartridge
    assert_empty kept_in_a_crowded_game & routines(:save, :step, :scan, :load)
  end

  def test_a_measured_build_with_room_to_spare_keeps_the_routines_that_save
    kept = kept_in_quick_memory(saving_game, profile: true)

    assert_empty routines(:save, :step, :scan, :load) - kept
  end

  # The word keeps what every pass of a save runs: the routine that writes a piece of it, the
  # one that looks the copy over when the last piece is in, and the queue's small routines a
  # write goes through on the way.
  def test_a_record_that_says_fast_keeps_the_routines_every_pass_of_a_save_runs
    kept = kept_in_quick_memory(saving_game(fast: true), profile: true)

    assert_empty routines(:step, :scan) - kept, "the record's routines every pass of a save goes through"
    assert_empty QUEUE - kept, "and the queue's, which it goes through on the way"
  end

  # ...AND nothing else. A job the game asks for — save, load, erase, copy, put back — runs once,
  # on the pass that asks for it, and is a small part of that pass, so it is left to the build
  # like any other routine. Kept, they came to more than twice what a save's passes need.
  def test_the_jobs_a_game_asks_for_are_left_to_the_build
    asked = { fast: true, asks: %i[erase copy reset] }
    crowded = kept_in_a_crowded_game(**asked, stays: routines(:step, :scan) + QUEUE)

    assert_empty crowded & routines(:save, :load, :erase, :copy, :reset), "with no room, the word keeps none"
    assert_empty routines(:step, :scan) - crowded, "and still keeps what a save's passes run"
    assert_empty routines(:save, :load, :erase, :copy, :reset) - kept_in_quick_memory(saving_game(**asked), profile: true),
                 "with room to spare, the build keeps them"
  end

  # A game that only loads writes nothing, so the word insists on nothing a write goes through:
  # not the routine that writes a piece, not the one that looks a copy over, not the queue.
  def test_a_record_that_is_only_loaded_keeps_nothing_a_write_uses
    built = placement(saving_game(fast: true, saves: false))

    assert_empty built.insisted.to_a & (routines(:save, :step, :scan, :load) + QUEUE)
    assert_includes built.funcs, routine(:load), "with room to spare, the build keeps the load"
  end

  # A game of two records, the first of which says it is wanted fast. +crowd+ is as in #saving_game.
  private def two_records(crowd: nil)
    VBlank.game("SAVETWO", consoles: %i[gba]) do
      screen :bitmap
      hearts = 3
      volume = 5
      if crowd
        hoard = list :hoard, capacity: crowd, width: :byte
        hoard.push 1
      end
      files = save_data(:file, fast: true) { keep hearts }
      settings = save_data(:settings) { keep volume }
      game_loop do
        hearts += hoard ? hoard[0] : 1 if pressed(:a) # a write, so that hearts is a number the game keeps
        volume += 1 if pressed(:a) # a write, so that volume is a number the game keeps
        files[0].save if pressed(:a)
        settings[0].save if pressed(:b)
      end
    end
  end

  # One record's word is about that record. A second record that says nothing is left to the
  # measurement, which keeps its routines only where there is room to spare.
  def test_one_records_word_does_not_keep_another_records_routines
    other = %i[save step scan].map { |piece| routine(piece, record: :settings) }
    crowd = crowd_for(placement(two_records), stays: routines(:step, :scan) + QUEUE)
    kept = kept_in_quick_memory(two_records(crowd: crowd), profile: true)

    assert_includes kept, routine(:step)
    assert_empty kept & other
    assert_empty other - kept_in_quick_memory(two_records, profile: true), "with room to spare, they are kept"
  end

  # Without measuring, the routines that save are kept by what the frame can reach. A game
  # that would sooner have that room for something else says so, and the queue goes with
  # them.
  def test_a_record_that_says_not_fast_keeps_them_out_where_the_shape_would_keep_them
    by_shape = kept_in_quick_memory(saving_game, profile: false)
    kept_out = kept_in_quick_memory(saving_game(fast: false), profile: false)

    assert_includes by_shape, routine(:step), "the shape of the program keeps the routine that writes a piece"
    assert_empty QUEUE - by_shape, "and the queue's routines"
    assert_empty kept_out & (routines(:save, :step, :scan, :load, :erase, :copy, :reset) + QUEUE)
  end

  # ...WHATEVER else the cartridge keeps. On flash the `save_var` numbers are kept in a
  # record of the framework's own, which has no word to say, and it does not speak for the
  # game's.
  def test_a_record_that_says_not_fast_keeps_the_queue_out_beside_a_save_var_on_flash
    by_shape = kept_in_quick_memory(saving_game(save_memory: 64, save_vars: 1), profile: false)
    kept_out = kept_in_quick_memory(saving_game(save_memory: 64, save_vars: 1, fast: false), profile: false)

    refute_empty QUEUE & by_shape, "saying nothing, the shape of the program keeps routines of the queue"
    assert_empty QUEUE & kept_out
  end

  # --- what it is for, measured on the console ---

  KEY_A = VBlank::Console::Hardware::KEY_A
  PRESSED_ON = 20
  WATCHED = 30

  # How much other work a pass does, for a game that uses most of each frame: enough that a
  # pass with no save in hand fits its frame with room to spare for a save at the quick
  # memory's speed, and not for one at the cartridge's. It is a number picked for the
  # cartridge the build makes today. A change to how a loop or a save is built can move it,
  # and then the two tests below say which half no longer holds.
  MOST_OF_A_FRAME = 15_000

  # A measured build of +game+, played to the frame before the press that saves.
  private def played_to_the_press(game)
    rom = game.build_rom(out: StringIO.new, err: StringIO.new, profile: true)
    pressing = ->(frame) { frame == PRESSED_ON ? KEY_A : 0 }
    VBlank::Diagnostics::Verifier.new(rom, frames: PRESSED_ON, keys: pressing, count_passes: true, vars: rom.var_addresses)
  end

  # The frames, counted from the press that saves, on which the game finished no pass: a
  # pass that did not fit its frame, so the game is a frame behind from there. And how many
  # saves were written in those frames, since a save that never happened loses no frame.
  private def frames_lost_to_a_save(game)
    reader = played_to_the_press(game)
    passed = reader.passes
    lost = (1..WATCHED).reject do
      finished = reader.step.passes - passed
      passed += finished
      finished.positive?
    end
    [lost, reader.var(:written)]
  end

  # With no room to spare the save can cost a frame from the cartridge, and it costs none from the
  # quick memory. The same game, built the measuring way both times; the one thing that differs is
  # the word.
  def test_a_save_with_no_room_can_lose_a_frame_without_the_word_and_none_with_it
    crowd = crowd_for(placement(saving_game(work: MOST_OF_A_FRAME)))
    lost_without, written_without = frames_lost_to_a_save(saving_game(work: MOST_OF_A_FRAME, crowd: crowd))
    lost_with, written_with = frames_lost_to_a_save(saving_game(work: MOST_OF_A_FRAME, crowd: crowd, fast: true))

    assert_equal [1, 1], [written_without, written_with], "both wrote the save in the frames watched"
    refute_empty lost_without, "measured and saying nothing, the save runs from the cartridge and a pass runs over"
    assert_empty lost_with
  end

  def test_a_save_with_room_to_spare_loses_no_frame_without_the_word
    lost, written = frames_lost_to_a_save(saving_game(work: MOST_OF_A_FRAME))

    assert_equal 1, written
    assert_empty lost
  end

  def test_the_game_keeps_up_when_it_is_not_saving_with_the_word_or_without
    [nil, true].each do |fast|
      rom = saving_game(work: MOST_OF_A_FRAME, fast: fast).build_rom(out: StringIO.new, err: StringIO.new, profile: true)
      reader = VBlank::Diagnostics::Verifier.new(rom, frames: PRESSED_ON, count_passes: true)
      before = reader.passes

      assert_equal WATCHED, reader.step(WATCHED).passes - before, "a pass a frame, with no save in hand (fast: #{fast.inspect})"
    end
  end

  # --- what the build says when it cannot ---

  # A list that takes nearly all of the quick memory, so no save routine fits beside it. It leaves
  # about two thirds of what the record's routines need, so the record stays too big for the room
  # as its routines grow or shrink by a few hundred bytes: at 6850 slots the room was eight bytes
  # short, and a lowering that wrote one instruction fewer made it fit.
  private def game_with_no_room
    VBlank.game("SAVEFULL", consoles: %i[gba]) do
      screen :bitmap
      hearts = 3
      hoard = list :hoard, capacity: 7000, fast: true
      files = save_data(:file, fast: true) { keep hearts }
      game_loop do
        hearts += 1 if pressed(:a) # a write, so that hearts is a number the game keeps
        hoard.push 1
        files[0].save if pressed(:a)
      end
    end
  end

  def test_a_record_whose_routines_do_not_fit_says_which_record_and_what_to_do
    game = game_with_no_room
    error = assert_raises(GBA::LoweringError) { game.build_rom(out: StringIO.new, err: StringIO.new, profile: false) }

    assert_match(/save_data :file, fast: true/, error.message)
    assert_match(/quick memory/, error.message)
    assert_match(/remove `fast: true`/, error.message)
  end

  # A game whose game loop is long and which plays a song, so the routine that plays the music
  # does enough to be worth the quick memory too. Its list leaves room there for those two or
  # for the record's save routines, and not for all of them. The lengths are picked for the
  # cartridge the build makes today: a change to how a loop or a save is built can move them,
  # and then the tests below say so by finding room for all of them.
  #
  # A measured build first builds once without a measurement, and that build cannot tell the
  # music is worth the room. CROWDING_LIST leaves too little room for the save routines and the
  # game loop together in either build. CROWDING_THE_MUSIC leaves room for the game loop beside
  # them, and not for the music too.
  CROWDING_LIST = 5900
  CROWDING_THE_MUSIC = 4350

  private def game_crowding_its_loop(fast, pile_size: CROWDING_LIST)
    said = fast.nil? ? {} : { fast: fast }
    VBlank.game("SAVELOOP", consoles: %i[gba]) do
      screen :bitmap
      hearts = 3
      spin = 0
      pile = list :pile, capacity: pile_size, fast: true
      files = save_data(:file, copies: 2, **said) { keep hearts }
      song(:tune) do
        tempo 240
        voice(:melody) { 8.times { note :C4, :eighth; note :E4, :eighth } }
        voice(:bass) { 8.times { note :C3, :quarter } }
      end
      play_song :tune
      game_loop do
        hearts += 1 if pressed(:a) # a write, so that hearts is a number the game keeps
        files[0].save if pressed(:a)
        pile.push 1
        20.times { |m| 15.times { |n| spin += 1 + ((m + n).even? ? 5 : -5) } }
      end
    end
  end

  # A record's word goes in ahead of what the build would pick, the game loop and the music
  # among them. What the author insisted on is the one thing a build can stop on, so nothing the
  # build picks for itself can take its room — and the author is told what that cost.
  def test_a_record_whose_routines_crowd_out_the_game_loop_keeps_them_and_says_so
    by_measuring = kept_in_quick_memory(game_crowding_its_loop(nil), profile: true)
    err = StringIO.new
    kept = game_crowding_its_loop(true).build_rom(out: StringIO.new, err: err, profile: true).built.placement.funcs

    assert_empty %i[__frame __interrupt] - by_measuring, "saying nothing, the game loop and the music are kept"
    assert_empty routines(:step, :scan) - kept, "saying fast, the record's routines are kept"
    refute_includes kept, :__frame
    assert_match(/game loop's body did not fit/, err.string)
  end

  # Whether the record's word fits is the same measured or not. The build without a measurement
  # cannot tell the music is worth the room; the measured one can, and the music still goes in
  # only after the save routines.
  def test_a_record_that_fits_beside_the_game_loop_builds_measured_or_not
    [false, true].each do |profile|
      kept = kept_in_quick_memory(game_crowding_its_loop(true, pile_size: CROWDING_THE_MUSIC), profile: profile)

      assert_empty routines(:step, :scan) - kept, "the record's routines are kept (measured: #{profile})"
    end
  end

  # A pile that leaves room for all three, and still has a slot for each pass the measurement plays:
  # a full pile stops the game, and a game stopped on its second pass has no game loop worth keeping.
  ROOMY_PILE = 2000

  # Where there is room for all of them, all of them are kept.
  def test_a_record_with_room_beside_the_game_loop_and_the_music_keeps_all_three
    kept = kept_in_quick_memory(game_crowding_its_loop(true, pile_size: ROOMY_PILE), profile: true)

    assert_empty %i[__frame __interrupt] - kept
    assert_empty routines(:step, :scan) - kept
  end

  def test_a_word_that_is_not_true_or_false_is_refused
    [1, "yes", :quick].each do |wrong|
      error = assert_raises(ArgumentError) { saving_game(fast: wrong).program }

      assert_match(/save_data :file/, error.message)
      assert_match(/fast:/, error.message)
      assert_includes error.message, wrong.inspect
    end
  end
end
